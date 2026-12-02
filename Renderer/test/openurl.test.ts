import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { type URLHost } from "../src/openurl.ts";
import { Renderer } from "../src/renderer.ts";
import { FrameBuilder } from "./encode.ts";
import { setup } from "./fake-dom.ts";

/** The pieces of a browser window the page's URL opening uses, which the fake window doesn't have. */
interface BrowserWindow {
  navigator?: { userActivation?: { isActive: boolean } };
  open?: (url: string, target: string, features: string) => unknown;
}

/** A page with a renderer; `opened` records what `window.open` is asked for. */
function page(options: { activation?: boolean | "unsupported"; host?: URLHost; throws?: boolean } = {}) {
  const context = setup();
  const window = context.document.defaultView as unknown as BrowserWindow;
  const opened: { url: string; target: string; features: string }[] = [];
  const activation = options.activation ?? true;
  window.navigator = activation === "unsupported" ? {} : { userActivation: { isActive: activation } };
  window.open = (url, target, features) => {
    if (options.throws === true) {
      throw new Error("blocked");
    }
    opened.push({ url, target, features });
    return null;
  };
  const renderer = new Renderer({
    root: context.root as unknown as Element,
    send: context.send,
    ...(options.host === undefined ? {} : { urls: { host: options.host } }),
  });
  const builder = new FrameBuilder();
  const answers: { id: number; opened: boolean }[] = [];
  context.root.addEventListener("sparopen", (event) => {
    answers.push(JSON.parse((event as unknown as { detail: string }).detail) as { id: number; opened: boolean });
  });
  /** Swift's `openURL` call on the root. */
  const call = (id: number, url: string) =>
    renderer.receive(
      builder.push({ op: "call", node: 1, method: builder.sid("openURL"), args: [{ type: "int", value: id }, builder.str(url)] }).frame(),
    );
  /** Lets the answers, which follow the frame that asked, arrive. */
  const settle = () => new Promise<void>((resolve) => queueMicrotask(resolve));
  return { ...context, renderer, builder, opened, answers, call, settle };
}

describe("opening a URL (protocol v5)", () => {
  test("a web or mail address opens in a new tab with no opener or referrer, and the page answers opened", async () => {
    const { opened, answers, call, settle } = page();
    for (const [id, url] of [
      [1, "https://docs.example/help?q=1#top"],
      [2, "http://docs.example/"],
      [3, "mailto:help@docs.example"],
    ] as const) {
      assert.deepEqual(call(id, url), []);
    }
    await settle();
    assert.deepEqual(
      opened.map((entry) => entry.url),
      ["https://docs.example/help?q=1#top", "http://docs.example/", "mailto:help@docs.example"],
    );
    assert.ok(opened.every((entry) => entry.target === "_blank" && entry.features === "noopener,noreferrer"));
    assert.deepEqual(answers, [
      { id: 1, opened: true },
      { id: 2, opened: true },
      { id: 3, opened: true },
    ]);
  });

  test("any other scheme, a file, and an address that isn't one is answered not opened, and never reaches window.open", async () => {
    const { opened, answers, call, settle } = page();
    const refused = [
      "file:///etc/hosts",
      "javascript:alert(1)",
      "data:text/html,hi",
      "slack://open",
      "ftp://files.example/a",
      "tel:+15555550100",
      "/just/a/path",
      "not a url",
      "",
    ];
    refused.forEach((url, index) => call(index + 1, url));
    await settle();
    assert.deepEqual(opened, []);
    assert.deepEqual(
      answers,
      refused.map((_, index) => ({ id: index + 1, opened: false })),
    );
  });

  test("without a live user activation the page answers not opened, so the blocker never shows", async () => {
    const { opened, answers, call, settle } = page({ activation: false });
    call(1, "https://docs.example/help");
    await settle();
    assert.deepEqual(opened, []);
    assert.deepEqual(answers, [{ id: 1, opened: false }]);
  });

  test("a browser that can't say whether the activation is live is tried anyway", async () => {
    const { opened, answers, call, settle } = page({ activation: "unsupported" });
    call(1, "https://docs.example/help");
    await settle();
    assert.equal(opened.length, 1);
    assert.deepEqual(answers, [{ id: 1, opened: true }]);
  });

  test("a window.open that throws is answered not opened", async () => {
    const { answers, call, settle } = page({ throws: true });
    call(1, "https://docs.example/help");
    await settle();
    assert.deepEqual(answers, [{ id: 1, opened: false }]);
  });

  test("the answer comes after the frame that asked has been applied", async () => {
    const { answers, call, settle } = page();
    call(1, "https://docs.example/help");
    assert.deepEqual(answers, [], "not during the frame");
    await settle();
    assert.equal(answers.length, 1);
  });

  test("a page in a desktop app hands a web address to the app, and relays its answer", async () => {
    const asked: { id: number; url: string }[] = [];
    const host: URLHost = { open: (id, url) => asked.push({ id, url }) };
    const { opened, answers, call, settle } = page({ host, activation: false });
    call(1, "https://docs.example/help");
    await settle();
    // No activation is needed: the system opens it, and no popup blocker is involved.
    assert.deepEqual(asked, [{ id: 1, url: "https://docs.example/help" }]);
    assert.deepEqual(opened, []);
    assert.deepEqual(answers, []);
    host.answer?.({ id: 1, opened: true });
    await settle();
    assert.deepEqual(answers, [{ id: 1, opened: true }]);
  });

  test("a request the app hasn't answered is answered not opened when the page closes, once", async () => {
    const asked: number[] = [];
    const host: URLHost = { open: (id) => asked.push(id) };
    const { answers, call, settle, renderer } = page({ host });
    call(1, "https://docs.example/a");
    call(2, "https://docs.example/b");
    host.answer?.({ id: 2, opened: true });
    await settle();
    assert.deepEqual(answers, [{ id: 2, opened: true }]);
    renderer.closeURLs();
    await settle();
    assert.deepEqual(answers, [
      { id: 2, opened: true },
      { id: 1, opened: false },
    ]);
    // A late answer, or a second close, answers nothing again.
    host.answer?.({ id: 1, opened: true });
    renderer.closeURLs();
    await settle();
    assert.equal(answers.length, 2);
  });

  test("a page in a desktop app never asks the app for a file or any other scheme", async () => {
    const asked: unknown[] = [];
    const { answers, call, settle } = page({ host: { open: (id, url) => asked.push({ id, url }) } });
    call(1, "file:///etc/hosts");
    call(2, "slack://open");
    await settle();
    assert.deepEqual(asked, []);
    assert.deepEqual(answers, [
      { id: 1, opened: false },
      { id: 2, opened: false },
    ]);
  });

  test("the call takes an id and a URL, on the root only", () => {
    const { renderer, builder, messages } = page();
    for (const text of ["openURL", "https://docs.example/"]) {
      builder.sid(text);
    }
    renderer.receive(builder.create(2, "div").insert(1, 2).frame());
    const onElement = builder
      .push({ op: "call", node: 2, method: builder.sid("openURL"), args: [{ type: "int", value: 1 }, builder.str("https://docs.example/")] })
      .frame();
    assert.equal(renderer.receive(onElement)[0]?.code, "wrongNodeType");
    const missingURL = builder.push({ op: "call", node: 1, method: builder.sid("openURL"), args: [{ type: "int", value: 1 }] }).frame();
    assert.equal(renderer.receive(missingURL)[0]?.code, "invalidValue");
    const idAsText = builder
      .push({ op: "call", node: 1, method: builder.sid("openURL"), args: [builder.str("1"), builder.str("https://docs.example/")] })
      .frame();
    assert.equal(renderer.receive(idAsText)[0]?.code, "invalidValue");
    assert.equal(messages.filter((message) => (message as { t: string }).t === "error").length, 3);
  });

  test("an extension instance can't open URLs", () => {
    const context = setup();
    const renderer = new Renderer({
      root: context.root as unknown as Element,
      send: context.send,
      instance: { id: "x1", element: "reports/summary", emit: () => {} },
    });
    const builder = new FrameBuilder();
    const frame = builder
      .push({ op: "call", node: 1, method: builder.sid("openURL"), args: [{ type: "int", value: 1 }, builder.str("https://docs.example/")] })
      .frame();
    assert.equal(renderer.receive(frame)[0]?.code, "unknownMethod");
  });
});
