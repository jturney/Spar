import assert from "node:assert/strict";
import { afterEach, describe, mock, test } from "node:test";

import { HeldReports } from "../src/held-reports.ts";
import { Renderer } from "../src/renderer.ts";
import { type SearchClock, SearchFields } from "../src/searchfields.ts";
import { FakeElement, FakeEvent, setup } from "./fake-dom.ts";
import { FrameBuilder } from "./encode.ts";

/** Timers that only run when a test moves time on. */
class ScriptedClock implements SearchClock {
  time = 1000;
  private next = 1;
  readonly timers = new Map<number, { at: number; callback: () => void }>();

  now(): number {
    return this.time;
  }
  setTimer(callback: () => void, milliseconds: number): number {
    this.timers.set(this.next, { at: this.time + milliseconds, callback });
    return this.next++;
  }
  clearTimer(handle: number): void {
    this.timers.delete(handle);
  }
  /** Moves time on and runs the timers that came due, earliest first. */
  advance(milliseconds: number): void {
    this.time += milliseconds;
    const due = [...this.timers.entries()].filter(([, timer]) => timer.at <= this.time).sort((a, b) => a[1].at - b[1].at);
    for (const [handle, timer] of due) {
      this.timers.delete(handle);
      timer.callback();
    }
  }
}

/** A search field inside a `div.spar-search`, with its clear button, under the root. */
function field(context: ReturnType<typeof setup>, debounce?: string) {
  const group = context.document.createElement("div");
  group.setAttribute("class", "spar-search");
  const input = context.document.createElement("input");
  input.setAttribute("type", "search");
  input.setAttribute("class", "spar-textfield spar-search-input");
  if (debounce !== undefined) {
    input.setAttribute("data-spar-debounce", debounce);
  }
  const clear = context.document.createElement("button");
  clear.setAttribute("class", "spar-search-clear");
  const glyph = context.document.createElement("svg");
  clear.append(glyph);
  group.append(input);
  group.append(clear);
  context.root.append(group);
  return { group, input, clear, glyph };
}

function harness(debounce = "250") {
  const context = setup();
  const clock = new ScriptedClock();
  const held = new HeldReports();
  const fields = new SearchFields(context.root as unknown as Element, held, clock);
  const parts = field(context, debounce);
  /** What the page and the module did, in order. */
  const log: string[] = [];
  parts.input.addEventListener("input", (() => log.push(`input event ${parts.input.value}`)) as never);
  parts.input.addEventListener("spar-submit", ((event: CustomEvent) => log.push(`submit ${event.detail}`)) as never);
  /** The user types: the value changes and the `input` event reaches the module. */
  const type = (value: string) => {
    parts.input.value = value;
    fields.report(parts.input as unknown as Element, () => log.push(`report ${parts.input.value}`));
  };
  const fire = (type: string, target: unknown, init: Record<string, unknown> = {}) => {
    const event = new FakeEvent(type, { target, ...init });
    context.root.dispatchEvent(event);
    return event;
  };
  return { ...context, clock, held, fields, ...parts, log, type, fire };
}

describe("debounce", () => {
  test("the attribute is read as milliseconds, and anything else is no debounce", () => {
    const { fields, input } = harness();
    const element = input as unknown as Element;
    assert.equal(fields.debounce(element), 250);
    for (const text of ["0", "-5", "", "soon", "NaN"]) {
      input.setAttribute("data-spar-debounce", text);
      assert.equal(fields.debounce(element), 0, text);
    }
    input.removeAttribute("data-spar-debounce");
    assert.equal(fields.debounce(element), 0);
  });

  test("a report waits for the quiet time and then goes out once, with the last text", () => {
    const { clock, type, log } = harness();
    type("c");
    clock.advance(100);
    type("ca");
    clock.advance(100);
    type("cat");
    clock.advance(249);
    assert.deepEqual(log, [], "each keystroke starts the wait again");
    clock.advance(1);
    assert.deepEqual(log, ["report cat"]);
    clock.advance(1000);
    assert.deepEqual(log, ["report cat"], "and nothing more for what was already sent");
  });

  test("a held report is held, so Swift's answers for it are dropped", () => {
    const { clock, type, held, input } = harness();
    assert.equal(held.holds(input as unknown as Element), false);
    type("c");
    assert.equal(held.holds(input as unknown as Element), true);
    clock.advance(250);
    assert.equal(held.holds(input as unknown as Element), false);
  });

  test("a held report goes out on losing focus and when the page is hidden", () => {
    const { clock, type, fire, input, log, document, fields } = harness();
    type("a");
    fire("blur", input);
    assert.deepEqual(log, ["report a"]);
    assert.equal(clock.timers.size, 0, "the timer is cancelled with the flush");
    type("ab");
    document.visibilityState = "hidden";
    document.dispatchEvent(new FakeEvent("visibilitychange"));
    assert.deepEqual(log, ["report a", "report ab"]);
    fields.flushAll();
  });

  test("a report for a field that left the page is dropped", () => {
    const { clock, type, input, log } = harness();
    type("a");
    (input as unknown as { isConnected: boolean }).isConnected = false;
    clock.advance(250);
    assert.deepEqual(log, []);
  });

  test("closing drops held reports and stops listening", () => {
    const { clock, type, fields, log, root, document, input, held } = harness();
    type("a");
    fields.close();
    clock.advance(1000);
    assert.deepEqual(log, []);
    assert.equal(held.holds(input as unknown as Element), false);
    assert.equal(root.listenerCount(), 0);
    assert.equal(document.listenerCount(), 0);
  });
});

describe("Enter", () => {
  test("sends the held report, then spar-submit with the text", () => {
    const { type, fire, input, log } = harness();
    type("cat");
    const event = fire("keydown", input, { key: "Enter" });
    assert.deepEqual(log, ["report cat", "submit cat"]);
    assert.equal(event.defaultPrevented, true);
  });

  test("submits with nothing held, and with an empty field", () => {
    const { fire, input, log } = harness();
    fire("keydown", input, { key: "Enter" });
    assert.deepEqual(log, ["submit "]);
  });

  test("is left alone while composing text", () => {
    const { fire, input, log } = harness();
    input.value = "ni";
    fire("keydown", input, { key: "Enter", isComposing: true });
    assert.deepEqual(log, []);
  });

  test("is left alone in a field that is not a search field", () => {
    const { fire, document, root, log } = harness();
    const other = document.createElement("input");
    other.setAttribute("type", "text");
    root.append(other);
    other.addEventListener("spar-submit", (() => log.push("submit")) as never);
    fire("keydown", other, { key: "Enter" });
    assert.deepEqual(log, []);
  });
});

describe("clearing", () => {
  test("a click on the clear button empties the field with an ordinary input event, and focuses it", () => {
    const { fire, clear, input, log } = harness();
    input.value = "cat";
    fire("click", clear);
    assert.equal(input.value, "");
    assert.deepEqual(log, ["input event "]);
    assert.deepEqual(input.calls, ["focus"]);
  });

  test("a click on the button's icon counts as a click on the button", () => {
    const { fire, glyph, input, log } = harness();
    input.value = "cat";
    fire("click", glyph);
    assert.equal(input.value, "");
    assert.deepEqual(log, ["input event "]);
  });

  test("a click elsewhere does nothing", () => {
    const { fire, group, input, log } = harness();
    input.value = "cat";
    fire("click", group);
    fire("click", input);
    assert.equal(input.value, "cat");
    assert.deepEqual(log, []);
  });

  test("Escape in a field with text clears it and stops there", () => {
    const { fire, input, log } = harness();
    input.value = "cat";
    const event = fire("keydown", input, { key: "Escape", stopPropagation() { log.push("stopped"); } });
    assert.equal(input.value, "");
    assert.equal(event.defaultPrevented, true);
    assert.deepEqual(log, ["stopped", "input event "]);
  });

  test("Escape in an empty field does nothing, and the key goes on", () => {
    const { fire, input, log } = harness();
    const event = fire("keydown", input, { key: "Escape", stopPropagation() { log.push("stopped"); } });
    assert.equal(event.defaultPrevented, false);
    assert.deepEqual(log, []);
    assert.deepEqual(input.calls, []);
  });
});

describe("through the renderer", () => {
  afterEach(() => mock.reset());

  /** A debounced search field, node 2 with handlers 7 (input) and 8 (spar-submit), and a button, node 3, handler 9. */
  function mounted(debounce = "250") {
    mock.timers.enable({ apis: ["setTimeout"] });
    const context = setup();
    const renderer = new Renderer({ root: context.root as unknown as Element, send: context.send });
    const b = new FrameBuilder();
    b.create(2, "input")
      .prop(2, "type", b.str("search"))
      .prop(2, "class", b.str("spar-textfield spar-search-input"))
      .prop(2, "data-spar-debounce", b.str(debounce))
      .insert(1, 2)
      .listen(2, "input", 7)
      .listen(2, "spar-submit", 8)
      .create(3, "button")
      .insert(1, 3)
      .listen(3, "click", 9);
    assert.deepEqual(renderer.receive(b.frame()), []);
    const input = context.root.childNodes[0] as FakeElement;
    const button = context.root.childNodes[1] as FakeElement;
    context.messages.length = 0;
    const answer = (value: string, seq: number) => {
      assert.deepEqual(renderer.receive(b.push({ op: "setInputValue", node: 2, value: b.sid(value), seq }).frame()), []);
    };
    const type = (value: string) => {
      input.value = value;
      input.dispatchEvent(new FakeEvent("input"));
    };
    return { ...context, renderer, input, button, answer, type, b };
  }

  test("typing is held until the quiet time, then reported once with the text and seq of then", () => {
    const { type, messages } = mounted();
    type("c");
    type("ca");
    assert.deepEqual(messages, []);
    mock.timers.tick(250);
    assert.deepEqual(messages, [{ t: "event", h: 7, kind: "input", value: "ca", seq: 1 }]);
  });

  test("a field with no debounce reports every keystroke at once", () => {
    const { type, messages } = mounted("0");
    type("c");
    type("ca");
    assert.deepEqual((messages as Record<string, unknown>[]).map((message) => message["value"]), ["c", "ca"]);
  });

  test("setInputValue is dropped while a report is held, and applied once it is sent", () => {
    const { type, input, answer, messages } = mounted();
    type("c");
    answer("", 0);
    assert.equal(input.value, "c", "the typing Swift has not heard of stays");
    mock.timers.tick(250);
    assert.equal(messages.length, 1);
    type("c!");
    answer("c", 1);
    assert.equal(input.value, "c!", "dropped again while the next one is held");
    mock.timers.tick(250);
    answer("c!", 2);
    assert.equal(input.value, "c!");
    answer("done", 2);
    assert.equal(input.value, "done", "an answer to what was reported applies as usual");
  });

  test("any other message sends the held report first", () => {
    const { type, button, messages } = mounted();
    type("cat");
    button.dispatchEvent(new FakeEvent("click"));
    assert.deepEqual(messages, [
      { t: "event", h: 7, kind: "input", value: "cat", seq: 1 },
      { t: "event", h: 9, kind: "click" },
    ]);
    mock.timers.tick(1000);
    assert.equal(messages.length, 2, "and the wait that was left sends nothing more");
  });

  test("Enter sends the text, then the submit", () => {
    const { type, input, root, messages } = mounted();
    type("cat");
    root.dispatchEvent(new FakeEvent("keydown", { target: input, key: "Enter" }));
    assert.deepEqual(messages, [
      { t: "event", h: 7, kind: "input", value: "cat", seq: 1 },
      { t: "event", h: 8, kind: "spar-submit", value: "cat" },
    ]);
  });

  test("two held reports go out in the order they were held", () => {
    const { type, button, messages, renderer, root, b } = mounted();
    b.create(4, "input")
      .prop(4, "type", b.str("search"))
      .prop(4, "class", b.str("spar-textfield spar-search-input"))
      .prop(4, "data-spar-debounce", b.str("250"))
      .insert(1, 4)
      .listen(4, "input", 10);
    assert.deepEqual(renderer.receive(b.frame()), []);
    const second = root.childNodes[2] as FakeElement;
    second.value = "b";
    second.dispatchEvent(new FakeEvent("input"));
    type("a");
    button.dispatchEvent(new FakeEvent("click"));
    assert.deepEqual(
      (messages as Record<string, unknown>[]).map((message) => `${message["h"]}`),
      ["10", "7", "9"],
    );
  });
});
