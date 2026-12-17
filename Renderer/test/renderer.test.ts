import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { platformOf, Renderer } from "../src/renderer.ts";
import type { Op } from "../src/protocol.ts";
import { encodeFrame, FrameBuilder } from "./encode.ts";
import { FakeElement, FakeEvent, serialize, setup } from "./fake-dom.ts";
import { fixtures } from "./fixtures.ts";

function makeRenderer() {
  const context = setup();
  const renderer = new Renderer({ root: context.root as unknown as Element, send: context.send });
  return { ...context, renderer };
}

test("the container gets the root class and keeps its own classes", () => {
  const context = setup();
  context.root.setAttribute("class", "page-main");
  new Renderer({ root: context.root as unknown as Element, send: context.send });
  assert.equal(context.root.getAttribute("class"), "page-main spar-root");
});

/** A renderer with a small tree mounted: root > div#2 > [span#3 > "hi"#4, input#5, button#6]. */
function mounted() {
  const context = makeRenderer();
  const builder = new FrameBuilder();
  builder.create(2, "div").create(3, "span").text(4, "hi").insert(3, 4).insert(2, 3)
    .create(5, "input").insert(2, 5).create(6, "button").insert(2, 6).insert(1, 2);
  assert.deepEqual(context.renderer.receive(builder.frame()), []);
  return { ...context, builder, node: (id: number) => nodeAt(context.root, id) };
}

/** Finds a mounted node by its position in the `mounted()` tree. */
function nodeAt(root: FakeElement, id: number): FakeElement {
  const div = root.childNodes[0] as FakeElement;
  const map: Record<number, () => unknown> = {
    2: () => div,
    3: () => div.childNodes[0],
    5: () => div.childNodes[1],
    6: () => div.childNodes[2],
  };
  const node = map[id]?.();
  assert.ok(node instanceof FakeElement, `node ${id}`);
  return node;
}

/** Sends a frame expected to fail and checks it reports `code` and changes nothing. */
function rejects(context: ReturnType<typeof mounted>, ops: Op[], code: string) {
  const before = serialize(context.root);
  const listeners = context.root.listenerCount();
  context.messages.length = 0;
  const errors = context.renderer.receive(encodeFrame(ops));
  assert.deepEqual(errors.map((error) => error.code), [code]);
  assert.equal(context.messages.length, 1);
  assert.deepEqual(Object.keys(context.messages[0] as object), ["t", "code", "offset", "detail"]);
  assert.equal((context.messages[0] as { code: string }).code, code);
  assert.equal(serialize(context.root), before, "the DOM is unchanged");
  assert.equal(context.root.listenerCount(), listeners);
}

/** A renderer whose page's zone a test sets, with the page it listens on. */
function zoned(initial: string | undefined) {
  const context = setup();
  const page = { zone: initial };
  const renderer = new Renderer({ root: context.root as unknown as Element, send: context.send, timeZone: () => page.zone });
  renderer.start();
  context.messages.length = 0;
  return { ...context, page, renderer };
}

describe("the page's time zone", () => {
  test("a change is sent when the window gets the focus", () => {
    const { document, messages, page } = zoned("Europe/Paris");
    document.defaultView.dispatch("focus");
    assert.deepEqual(messages, [], "nothing changed, nothing sent");
    page.zone = "Asia/Tokyo";
    document.defaultView.dispatch("focus");
    assert.deepEqual(messages, [{ t: "timeZone", timeZone: "Asia/Tokyo" }]);
    document.defaultView.dispatch("focus");
    assert.equal(messages.length, 1, "the same zone is not sent again");
  });

  test("a change is sent when the tab becomes visible, and not when it is hidden", () => {
    const { document, messages, page } = zoned("Europe/Paris");
    page.zone = "America/New_York";
    document.visibilityState = "hidden";
    document.dispatchEvent(new FakeEvent("visibilitychange"));
    assert.deepEqual(messages, []);
    document.visibilityState = "visible";
    document.dispatchEvent(new FakeEvent("visibilitychange"));
    assert.deepEqual(messages, [{ t: "timeZone", timeZone: "America/New_York" }]);
  });

  test("a reconnect's hello carries the zone it has now, and the page doesn't repeat it", () => {
    const { document, messages, page, renderer } = zoned("Europe/Paris");
    const listeners = document.defaultView.listenerCount();
    page.zone = "Asia/Tokyo";
    renderer.start();
    assert.equal((messages[0] as { timeZone: string }).timeZone, "Asia/Tokyo");
    messages.length = 0;
    document.defaultView.dispatch("focus");
    assert.deepEqual(messages, []);
    assert.equal(document.defaultView.listenerCount(), listeners, "no more listeners, however often it says hello");
  });

  test("a page with no zone sends none, until it has one", () => {
    const { document, messages, page, renderer } = zoned(undefined);
    renderer.start();
    assert.equal("timeZone" in (messages[0] as object), false);
    document.defaultView.dispatch("focus");
    assert.equal(messages.length, 1);
    page.zone = "Asia/Tokyo";
    document.defaultView.dispatch("focus");
    assert.deepEqual(messages[1], { t: "timeZone", timeZone: "Asia/Tokyo" });
  });
});

describe("hello", () => {
  test("start sends hello with the protocol range, no plugins, the location and the time zone", () => {
    const context = setup();
    const renderer = new Renderer({ root: context.root as unknown as Element, send: context.send, timeZone: () => "Europe/Paris" });
    renderer.start();
    assert.deepEqual(context.messages, [
      { t: "hello", protocol: [2, 9], plugins: [], platform: "apple", location: "", timeZone: "Europe/Paris" },
    ]);
  });

  test("hello takes the time zone from Intl when the page has no override", () => {
    const { renderer, messages } = makeRenderer();
    renderer.start();
    const zone = Intl.DateTimeFormat().resolvedOptions().timeZone;
    assert.deepEqual(messages, [{ t: "hello", protocol: [2, 9], plugins: [], platform: "apple", location: "", timeZone: zone }]);
  });

  test("hello names the platform, which decides what a shortcut's .command means", () => {
    const window = (platform: string, userAgentData?: { platform: string }) =>
      ({ navigator: { platform, userAgentData } }) as unknown as Window;
    assert.equal(platformOf(window("MacIntel")), "apple");
    assert.equal(platformOf(window("iPhone")), "apple");
    assert.equal(platformOf(window("Linux x86_64")), "other");
    assert.equal(platformOf(window("Win32")), "other");
    assert.equal(platformOf(window("", { platform: "macOS" })), "apple");
    assert.equal(platformOf(window("MacIntel", { platform: "Windows" })), "other", "userAgentData comes first");
    assert.equal(platformOf(undefined), "apple", "a page that can't tell is taken to be Apple's");
  });
});

describe("decoding errors", () => {
  for (const fixture of fixtures.filter((fixture) => fixture.expected.error)) {
    test(`${fixture.name} sends an error and leaves the DOM unchanged`, () => {
      const context = mounted();
      const before = serialize(context.root);
      context.messages.length = 0;
      context.renderer.receive(fixture.bytes);
      const { code, offset } = fixture.expected.error ?? { code: "", offset: 0 };
      assert.equal(context.messages.length, 1);
      const message = context.messages[0] as Record<string, unknown>;
      assert.deepEqual({ t: message.t, code: message.code, offset: message.offset }, { t: "error", code, offset });
      assert.match(String(message.detail), new RegExp(`at offset ${offset}$`));
      assert.equal(serialize(context.root), before);
    });
  }

  test("an unknown op after valid ops applies none of them", () => {
    const context = mounted();
    const frame = encodeFrame([{ op: "defineString", sid: 6, value: "p" }, { op: "create", node: 7, kind: 6 }, { op: "insert", parent: 1, child: 7, before: 0 }]);
    const corrupted = new Uint8Array([...frame.subarray(0, 4), frame.length - 8 + 1, 0, 0, 0, ...frame.subarray(8), 0x1f]);
    const before = serialize(context.root);
    assert.deepEqual(context.renderer.receive(corrupted).map((error) => error.code), ["unknownOp"]);
    assert.equal(serialize(context.root), before);
    // The string from the rejected frame was not kept either.
    assert.deepEqual(context.renderer.receive(encodeFrame([{ op: "create", node: 7, kind: 6 }])).map((error) => error.code), ["unknownString"]);
  });
});

describe("applying ops", () => {
  test("the counter-mount fixture builds the expected tree", () => {
    const { renderer, root } = makeRenderer();
    const bytes = fixtures.find((fixture) => fixture.name === "counter-mount")?.bytes;
    assert.ok(bytes);
    assert.deepEqual(renderer.receive(bytes), []);
    assert.equal(serialize(root), '<main class="spar-root"><div class="counter"><span>"Count: 0"</><button type="button">"Increment"</></></>');
  });

  test("setText replaces a text node's content", () => {
    const context = mounted();
    const b = context.builder;
    b.push({ op: "setText", node: 4, text: b.sid("bye") });
    assert.deepEqual(context.renderer.receive(b.frame()), []);
    assert.match(serialize(context.root), /<span>"bye"<\/>/);
  });

  test("insert appends, inserts before a sibling, and moves", () => {
    const context = mounted();
    const b = context.builder;
    b.create(7, "p").insert(2, 7, 3).insert(2, 6, 7);
    assert.deepEqual(context.renderer.receive(b.frame()), []);
    assert.equal(serialize(context.root), '<main class="spar-root"><div><button></><p></><span>"hi"</><input></></></>');
  });

  test("remove forgets the subtree, and its ids are never valid again", () => {
    const context = mounted();
    assert.deepEqual(context.renderer.receive(encodeFrame([{ op: "remove", node: 3 }])), []);
    assert.equal(serialize(context.root), '<main class="spar-root"><div><input></><button></></></>');
    rejects(context, [{ op: "insert", parent: 2, child: 4, before: 0 }], "unknownNode");
    rejects(context, [{ op: "createText", node: 4, text: 1 }], "duplicateNode");
  });

  test("setProp: attributes by default, properties with a dot", () => {
    const context = mounted();
    const b = context.builder;
    b.prop(5, "aria-label", b.str("Amount"))
      .prop(5, "disabled", { type: "bool", value: true })
      .prop(5, "maxlength", { type: "int", value: 12 })
      .prop(5, "data-gone", b.str("x"))
      .prop(5, "data-gone", { type: "null" })
      .prop(6, "hidden", { type: "bool", value: true })
      .prop(6, "hidden", { type: "bool", value: false })
      .prop(5, ".indeterminate", { type: "bool", value: true })
      .prop(5, ".tabIndex", { type: "int", value: 3 });
    assert.deepEqual(context.renderer.receive(b.frame()), []);
    const input = context.node(5);
    assert.deepEqual(Object.fromEntries(input.attributes), { "aria-label": "Amount", disabled: "", maxlength: "12" });
    assert.equal((input as unknown as Record<string, unknown>).indeterminate, true);
    assert.equal((input as unknown as Record<string, unknown>).tabIndex, 3);
    assert.equal(context.node(6).attributes.size, 0);
  });

  test("setStyle sets numbers and strings and removes with null", () => {
    const context = mounted();
    const b = context.builder;
    b.push({ op: "setStyle", node: 2, key: b.sid("opacity"), value: { type: "float", value: 0.5, bits: "3fe0000000000000" } })
      .push({ op: "setStyle", node: 2, key: b.sid("--gap"), value: b.str("8px") })
      .push({ op: "setStyle", node: 2, key: b.sid("color"), value: b.str("red") })
      .push({ op: "setStyle", node: 2, key: b.sid("color"), value: { type: "null" } });
    assert.deepEqual(context.renderer.receive(b.frame()), []);
    assert.deepEqual(Object.fromEntries(context.node(2).style.properties), { opacity: "0.5", "--gap": "8px" });
  });

  test("setClass replaces the class list", () => {
    const context = mounted();
    const b = context.builder;
    b.push({ op: "setClass", node: 2, classes: b.sid("a b") }).push({ op: "setClass", node: 2, classes: b.sid("c") });
    assert.deepEqual(context.renderer.receive(b.frame()), []);
    assert.equal(context.node(2).getAttribute("class"), "c");
  });

  test("svg kinds are created in the SVG namespace", () => {
    const context = mounted();
    const b = context.builder;
    b.create(7, "svg").create(8, "svg:linearGradient").insert(7, 8).insert(2, 7);
    assert.deepEqual(context.renderer.receive(b.frame()), []);
    const svg = context.node(2).childNodes[3] as FakeElement;
    assert.equal(svg.namespaceURI, "http://www.w3.org/2000/svg");
    assert.equal((svg.childNodes[0] as FakeElement).localName, "linearGradient");
    assert.equal((svg.childNodes[0] as FakeElement).namespaceURI, "http://www.w3.org/2000/svg");
  });

  test("call runs the allowed methods with their arguments", () => {
    const context = mounted();
    const b = context.builder;
    for (const method of ["focus", "blur", "select"]) {
      b.push({ op: "call", node: 5, method: b.sid(method), args: [] });
    }
    // With no scrolling ancestor, a scroll call changes nothing and the page is never scrolled.
    b.push({ op: "call", node: 5, method: b.sid("scrollIntoView"), args: [] });
    b.push({ op: "call", node: 5, method: b.sid("scrollIntoView"), args: [b.str("center")] });
    assert.deepEqual(context.renderer.receive(b.frame()), []);
    assert.deepEqual(context.node(5).calls, ["focus", "blur", "select"]);
  });

  test("a property assignment that throws is reported and skipped; the rest applies", () => {
    const context = mounted();
    const b = context.builder;
    b.prop(5, ".tagName", b.str("x")).prop(5, "title", b.str("after"));
    const errors = context.renderer.receive(b.frame());
    assert.deepEqual(errors.map((error) => error.code), ["invalidValue"]);
    assert.equal(context.node(5).getAttribute("title"), "after");
    assert.equal((context.messages.at(-1) as { code: string }).code, "invalidValue");
  });
});

describe("events", () => {
  test("a click is forwarded with its handler id", () => {
    const context = mounted();
    context.renderer.receive(context.builder.listen(6, "click", 42).frame());
    context.messages.length = 0;
    context.node(6).dispatchEvent(new FakeEvent("click"));
    assert.deepEqual(context.messages, [{ t: "event", h: 42, kind: "click" }]);
  });

  test("listen again replaces the handler; unlisten stops forwarding", () => {
    const context = mounted();
    const b = context.builder;
    context.renderer.receive(b.listen(6, "click", 1).listen(6, "click", 2).frame());
    assert.equal(context.node(6).listenerCount(), 1);
    context.messages.length = 0;
    context.node(6).dispatchEvent(new FakeEvent("click"));
    assert.deepEqual(context.messages, [{ t: "event", h: 2, kind: "click" }]);
    context.renderer.receive(b.push({ op: "unlisten", node: 6, event: b.sid("click") }).push({ op: "unlisten", node: 6, event: b.sid("click") }).frame());
    context.messages.length = 0;
    context.node(6).dispatchEvent(new FakeEvent("click"));
    assert.deepEqual(context.messages, []);
  });

  test("keydown carries the key and the modifiers in a fixed order", () => {
    const context = mounted();
    context.renderer.receive(context.builder.listen(5, "keydown", 44).frame());
    context.messages.length = 0;
    context.node(5).dispatchEvent(new FakeEvent("keydown", { key: "Enter", shiftKey: true, metaKey: true, altKey: false, ctrlKey: false }));
    assert.deepEqual(context.messages, [{ t: "event", h: 44, kind: "keydown", key: "Enter", mods: ["meta", "shift"] }]);
  });

  test("input events count edits; setInputValue applies only once Swift has seen the latest", () => {
    const context = mounted();
    const b = context.builder;
    context.renderer.receive(b.listen(5, "input", 43).listen(5, "change", 45).frame());
    const input = context.node(5);
    context.messages.length = 0;
    input.value = "1";
    input.dispatchEvent(new FakeEvent("input"));
    input.value = "12";
    input.dispatchEvent(new FakeEvent("input"));
    input.dispatchEvent(new FakeEvent("change"));
    assert.deepEqual(context.messages, [
      { t: "event", h: 43, kind: "input", value: "1", seq: 1 },
      { t: "event", h: 43, kind: "input", value: "12", seq: 2 },
      { t: "event", h: 45, kind: "change", value: "12", seq: 2 },
    ]);
    // A late echo of the first edit must not overwrite the second.
    context.renderer.receive(b.push({ op: "setInputValue", node: 5, value: b.sid("1"), seq: 1 }).frame());
    assert.equal(input.value, "12");
    // Swift reformatting the latest edit applies.
    context.renderer.receive(b.push({ op: "setInputValue", node: 5, value: b.sid("12.00"), seq: 2 }).frame());
    assert.equal(input.value, "12.00");
  });
});

describe("rejected ops leave everything unchanged", () => {
  const cases: [string, string, (b: FrameBuilder) => void][] = [
    ["unknownNode", "a node that never existed", (b) => b.insert(2, 99)],
    ["unknownNode", "a node removed earlier in the frame", (b) => b.push({ op: "remove", node: 3 }).insert(2, 4)],
    ["duplicateNode", "an existing id", (b) => b.create(3, "p")],
    ["duplicateNode", "the root id", (b) => b.create(1, "p")],
    ["duplicateNode", "id 0", (b) => b.create(0, "p")],
    ["duplicateNode", "an id created earlier in the frame", (b) => b.create(7, "p").create(7, "p")],
    ["unknownString", "an undefined sid", (b) => b.push({ op: "create", node: 7, kind: 999 })],
    ["unknownString", "sid 0", (b) => b.push({ op: "setProp", node: 2, key: 0, value: { type: "null" } })],
    ["unknownString", "an undefined sid in a value", (b) => b.prop(2, "title", { type: "string", sid: 999 })],
    ["stringOutOfOrder", "a skipped sid", (b) => b.push({ op: "defineString", sid: 99, value: "x" })],
    ["stringOutOfOrder", "a redefined sid", (b) => b.push({ op: "defineString", sid: 1, value: "x" })],
    ["wrongNodeType", "setText on an element", (b) => b.push({ op: "setText", node: 2, text: 1 })],
    ["wrongNodeType", "setProp on a text node", (b) => b.prop(4, "title", { type: "null" })],
    ["wrongNodeType", "insert into a text node", (b) => b.create(7, "p").insert(4, 7)],
    ["wrongNodeType", "select on a div", (b) => b.push({ op: "call", node: 2, method: b.sid("select"), args: [] })],
    ["wrongNodeType", "showPopover on an element with no popover attribute", (b) => b.push({ op: "call", node: 2, method: b.sid("showPopover"), args: [] })],
    ["wrongNodeType", "hidePopover on an element with no popover attribute", (b) => b.push({ op: "call", node: 2, method: b.sid("hidePopover"), args: [] })],
    ["wrongNodeType", "setInputValue on a button", (b) => b.push({ op: "setInputValue", node: 6, value: b.sid("x"), seq: 0 })],
    ["invalidInsert", "inserting the root", (b) => b.insert(2, 1)],
    ["invalidInsert", "removing the root", (b) => b.push({ op: "remove", node: 1 })],
    ["invalidInsert", "a cycle", (b) => b.insert(3, 2)],
    ["invalidInsert", "a node into itself", (b) => b.insert(3, 3)],
    ["invalidInsert", "before that is not a child of parent", (b) => b.insert(1, 5, 3)],
    ["invalidInsert", "before equal to child", (b) => b.insert(2, 5, 5)],
    ["forbiddenKind", "script", (b) => b.create(7, "script")],
    ["forbiddenKind", "svg:script", (b) => b.create(7, "svg:script")],
    ["forbiddenKind", "an uppercase HTML kind", (b) => b.create(7, "DIV")],
    ["forbiddenKind", "a kind with markup", (b) => b.create(7, "div onclick=x")],
    ["forbiddenProp", "an on attribute", (b) => b.prop(6, "onclick", b.str("alert(1)"))],
    ["forbiddenProp", "an on property, any case", (b) => b.prop(6, ".OnClick", { type: "null" })],
    ["forbiddenProp", "innerHTML", (b) => b.prop(2, ".innerHTML", b.str("<b>x</b>"))],
    ["forbiddenProp", "srcdoc", (b) => b.prop(2, "srcdoc", b.str("<b>x</b>"))],
    ["forbiddenProp", "a javascript: href", (b) => b.prop(2, "href", b.str("javascript:alert(1)"))],
    ["forbiddenProp", "an obfuscated javascript: href", (b) => b.prop(2, "xlink:href", b.str(" \tJaVa\nScRiPt:alert(1)"))],
    ["forbiddenProp", "a javascript: src property", (b) => b.prop(2, ".src", b.str("javascript:alert(1)"))],
    ["unknownMethod", "a method off the allowlist", (b) => b.push({ op: "call", node: 2, method: b.sid("click"), args: [] })],
    ["invalidValue", "scrollIntoView with an unknown alignment", (b) => b.push({ op: "call", node: 2, method: b.sid("scrollIntoView"), args: [b.str("middle")] })],
    ["invalidValue", "scrollIntoView with a bool", (b) => b.push({ op: "call", node: 2, method: b.sid("scrollIntoView"), args: [{ type: "bool", value: true }] })],
    ["invalidValue", "scrollIntoView with two arguments", (b) => b.push({ op: "call", node: 2, method: b.sid("scrollIntoView"), args: [b.str("start"), b.str("end")] })],
    ["invalidValue", "a bool style", (b) => b.push({ op: "setStyle", node: 2, key: b.sid("color"), value: { type: "bool", value: true } })],
    ["invalidValue", "an invalid attribute name", (b) => b.prop(2, "a b", { type: "null" })],
    ["invalidValue", "an empty event name", (b) => b.listen(2, "", 1)],
    ["unknownPlugin", "a namespaced kind with no plugin", (b) => b.create(7, "charts/line")],
  ];

  for (const [code, label, build] of cases) {
    test(`${code}: ${label}`, () => {
      const context = mounted();
      // Valid ops first, so the test also shows a partly valid frame applies nothing.
      context.builder.create(50, "p").insert(2, 50).listen(2, "click", 9);
      build(context.builder);
      const frame = context.builder.frame();
      const before = serialize(context.root);
      context.messages.length = 0;
      const errors = context.renderer.receive(frame);
      assert.deepEqual(errors.map((error) => error.code), [code]);
      assert.equal((context.messages[0] as { code: string }).code, code);
      assert.equal(serialize(context.root), before);
      assert.equal(context.node(2).listenerCount(), 0);
    });
  }

  test("href values that are not javascript: are allowed", () => {
    const context = mounted();
    const b = context.builder;
    b.prop(2, "href", b.str("https://example.com/javascript:")).prop(2, "src", b.str("/img.png"));
    assert.deepEqual(context.renderer.receive(b.frame()), []);
  });

  test("a link is an anchor that opens its address in a new tab without handing the page to it", () => {
    const context = makeRenderer();
    const b = new FrameBuilder();
    b.create(2, "a").text(3, "Docs").insert(2, 3).insert(1, 2);
    b.prop(2, "href", b.str("https://docs.example/help"))
      .prop(2, "target", b.str("_blank"))
      .prop(2, "rel", b.str("noopener noreferrer"));
    assert.deepEqual(context.renderer.receive(b.frame()), []);
    const anchor = context.root.childNodes[0] as FakeElement;
    assert.equal(anchor.localName, "a");
    assert.equal(anchor.getAttribute("href"), "https://docs.example/help");
    assert.equal(anchor.getAttribute("target"), "_blank");
    assert.equal(anchor.getAttribute("rel"), "noopener noreferrer");
    // The page sends nothing for the click: the browser follows an anchor by itself.
    assert.equal(context.messages.length, 0);
  });

  test("a link whose address is a script is refused, so it can't run one", () => {
    const context = makeRenderer();
    const b = new FrameBuilder();
    b.create(2, "a").insert(1, 2);
    assert.deepEqual(context.renderer.receive(b.frame()), []);
    b.prop(2, "href", b.str("javascript:alert(1)"));
    assert.deepEqual(context.renderer.receive(b.frame()).map((error) => error.code), ["forbiddenProp"]);
    assert.equal((context.root.childNodes[0] as FakeElement).getAttribute("href"), null);
  });

  test("the rejects helper checks the message shape", () => {
    rejects(mounted(), [{ op: "remove", node: 99 }], "unknownNode");
  });
});
