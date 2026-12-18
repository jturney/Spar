import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { pdfFrameURL, pdfPage } from "../src/pdf.ts";
import { Renderer } from "../src/renderer.ts";
import { FrameBuilder } from "./encode.ts";
import { FakeBlob, FakeElement, setup } from "./fake-dom.ts";

/** A renderer with a PDF viewer, node 2, in the root, marked with the page its attribute names. */
function mounted(page = "") {
  const context = setup();
  const renderer = new Renderer({ root: context.root as unknown as Element, send: context.send });
  const builder = new FrameBuilder();
  builder.create(2, "div").prop(2, "data-spar-pdf", builder.str(page)).insert(1, 2);
  assert.deepEqual(renderer.receive(builder.frame()), []);
  const urls = context.document.defaultView.URL;
  const viewer = context.root.childNodes[0] as FakeElement;
  /** Sends a chunk of the document, as Swift does: where it starts, how long the document is, the bytes. */
  const chunk = (offset: number, total: number, bytes: number[], node = 2) =>
    renderer.receive(
      builder
        .push({
          op: "call",
          node,
          method: builder.sid("loadPDF"),
          args: [{ type: "int", value: offset }, { type: "int", value: total }, { type: "bytes", bytes: Uint8Array.from(bytes) }],
        })
        .frame(),
    );
  const frames = () => viewer.childNodes as FakeElement[];
  return { ...context, renderer, builder, urls, viewer, chunk, frames };
}

const DOCUMENT = [...new TextEncoder().encode("%PDF-1.4\n% a tiny document\n%%EOF\n")];

describe("a PDF viewer", () => {
  test("a document in one chunk becomes a frame showing a blob URL typed as a PDF", () => {
    const context = mounted();
    assert.equal(context.frames().length, 0, "nothing is drawn before the bytes are here");
    assert.deepEqual(context.chunk(0, DOCUMENT.length, DOCUMENT), []);
    const [frame] = context.frames();
    assert.equal(context.frames().length, 1);
    assert.equal(frame?.localName, "iframe");
    const url = frame?.getAttribute("src") ?? "";
    const blob = context.urls.made.get(url);
    assert.ok(blob instanceof FakeBlob, `the frame shows ${url}`);
    assert.equal(blob.type, "application/pdf");
    assert.deepEqual([...blob.bytes], DOCUMENT);
  });

  test("chunks are put back together in order, and the frame waits for the last", () => {
    const context = mounted();
    const first = DOCUMENT.slice(0, 10);
    const second = DOCUMENT.slice(10, 25);
    const third = DOCUMENT.slice(25);
    assert.deepEqual(context.chunk(0, DOCUMENT.length, first), []);
    assert.deepEqual(context.chunk(10, DOCUMENT.length, second), []);
    assert.equal(context.frames().length, 0);
    assert.equal(context.urls.made.size, 0);
    assert.deepEqual(context.chunk(25, DOCUMENT.length, third), []);
    assert.equal(context.frames().length, 1);
    assert.deepEqual([...[...context.urls.made.values()][0]!.bytes], DOCUMENT);
  });

  test("the frame names the page the attribute does, as a fragment", () => {
    const context = mounted("3");
    context.chunk(0, DOCUMENT.length, DOCUMENT);
    const url = [...context.urls.made.keys()][0];
    assert.equal(context.frames()[0]?.getAttribute("src"), `${url}#page=3`);
  });

  test("with no page the URL has no fragment", () => {
    const context = mounted("");
    context.chunk(0, DOCUMENT.length, DOCUMENT);
    assert.equal(context.frames()[0]?.getAttribute("src"), [...context.urls.made.keys()][0]);
  });

  test("a page change moves the frame without a new blob, and the old URL stays good", () => {
    const context = mounted("1");
    context.chunk(0, DOCUMENT.length, DOCUMENT);
    const url = [...context.urls.made.keys()][0];
    context.renderer.receive(context.builder.prop(2, "data-spar-pdf", context.builder.str("4")).frame());
    assert.equal(context.urls.made.size, 1, "no new blob");
    assert.equal(context.frames().length, 1, "one frame shows it");
    assert.equal(context.frames()[0]?.getAttribute("src"), `${url}#page=4`);
    assert.deepEqual(context.urls.revoked, []);
    // Back to no page.
    context.renderer.receive(context.builder.prop(2, "data-spar-pdf", context.builder.str("")).frame());
    assert.equal(context.frames()[0]?.getAttribute("src"), url);
    assert.equal(context.urls.made.size, 1);
  });

  test("a page that is already shown makes no new frame", () => {
    const context = mounted("2");
    context.chunk(0, DOCUMENT.length, DOCUMENT);
    const frame = context.frames()[0];
    context.renderer.receive(context.builder.prop(2, "data-spar-pdf", context.builder.str("2")).frame());
    assert.equal(context.frames()[0], frame);
  });

  test("a page set before the bytes come is the page the frame opens at", () => {
    const context = mounted("1");
    context.renderer.receive(context.builder.prop(2, "data-spar-pdf", context.builder.str("5")).frame());
    assert.equal(context.frames().length, 0);
    context.chunk(0, DOCUMENT.length, DOCUMENT);
    assert.match(context.frames()[0]?.getAttribute("src") ?? "", /#page=5$/);
  });

  test("new bytes replace the document and revoke the old URL", () => {
    const context = mounted("2");
    context.chunk(0, DOCUMENT.length, DOCUMENT);
    const [old] = [...context.urls.made.keys()];
    const next = [...DOCUMENT, 10];
    context.chunk(0, next.length, next);
    assert.equal(context.urls.made.size, 2);
    assert.deepEqual(context.urls.revoked, [old]);
    assert.equal(context.frames().length, 1);
    const url = [...context.urls.made.keys()][1];
    assert.equal(context.frames()[0]?.getAttribute("src"), `${url}#page=2`);
    assert.deepEqual([...context.urls.made.get(url!)!.bytes], next);
  });

  test("the old document stays until the new one is whole", () => {
    const context = mounted();
    context.chunk(0, DOCUMENT.length, DOCUMENT);
    const [old] = [...context.urls.made.keys()];
    context.chunk(0, 100, new Array(40).fill(1));
    assert.equal(context.frames()[0]?.getAttribute("src"), old);
    assert.deepEqual(context.urls.revoked, []);
  });

  test("removing the element revokes the URL and takes the frame with it", () => {
    const context = mounted();
    context.chunk(0, DOCUMENT.length, DOCUMENT);
    const [url] = [...context.urls.made.keys()];
    const frame = context.frames()[0];
    context.renderer.receive(context.builder.push({ op: "remove", node: 2 }).frame());
    assert.deepEqual(context.urls.revoked, [url]);
    assert.equal(frame?.parentNode, null);
  });

  test("a subtree holding a viewer revokes it when the subtree is removed", () => {
    const context = setup();
    const renderer = new Renderer({ root: context.root as unknown as Element, send: context.send });
    const builder = new FrameBuilder();
    builder.create(2, "div").create(3, "div").prop(3, "data-spar-pdf", builder.str("")).insert(2, 3).insert(1, 2);
    renderer.receive(builder.frame());
    renderer.receive(
      builder
        .push({
          op: "call",
          node: 3,
          method: builder.sid("loadPDF"),
          args: [{ type: "int", value: 0 }, { type: "int", value: 3 }, { type: "bytes", bytes: Uint8Array.from([1, 2, 3]) }],
        })
        .frame(),
    );
    renderer.receive(builder.push({ op: "remove", node: 2 }).frame());
    assert.equal(context.document.defaultView.URL.revoked.length, 1);
  });

  test("ending the session revokes every document", () => {
    const context = mounted();
    context.chunk(0, DOCUMENT.length, DOCUMENT);
    context.renderer.suspend();
    assert.equal(context.urls.revoked.length, 1);
  });

  test("a call with no bytes and a total of 0 takes the document away, and the viewer takes another after it", () => {
    const context = mounted("2");
    context.chunk(0, DOCUMENT.length, DOCUMENT);
    const [url] = [...context.urls.made.keys()];
    const frame = context.frames()[0];
    assert.deepEqual(context.chunk(0, 0, []), []);
    assert.deepEqual(context.urls.revoked, [url]);
    assert.equal(context.frames().length, 0);
    assert.equal(frame?.parentNode, null);
    // A page change with nothing to show does nothing.
    context.renderer.receive(context.builder.prop(2, "data-spar-pdf", context.builder.str("3")).frame());
    assert.equal(context.frames().length, 0);
    context.chunk(0, DOCUMENT.length, DOCUMENT);
    assert.match(context.frames()[0]?.getAttribute("src") ?? "", /#page=3$/);
    // Clearing an element that was never given a document is fine too.
    const fresh = mounted();
    assert.deepEqual(fresh.chunk(0, 0, []), []);
  });

  test("a chunk that doesn't follow the last drops what had come, and shows nothing new", () => {
    const context = mounted();
    context.chunk(0, 30, DOCUMENT.slice(0, 10));
    context.chunk(15, 30, DOCUMENT.slice(15, 30));
    context.chunk(10, 30, DOCUMENT.slice(10, 20));
    assert.equal(context.frames().length, 0);
    assert.equal(context.urls.made.size, 0);
  });

  test("a chunk the page can't use is a protocol error and changes nothing", () => {
    const cases: [string, number, number, number[], number, string][] = [
      ["before the start", -1, 10, [1, 2], 2, "invalidValue"],
      ["past the end", 0, 2, [1, 2, 3], 2, "invalidValue"],
      ["no bytes", 0, 10, [], 2, "invalidValue"],
      ["no bytes past the start", 5, 0, [], 2, "invalidValue"],
      ["bytes in a document of no length", 0, 0, [1], 2, "invalidValue"],
      ["the root isn't a viewer", 0, 3, [1, 2, 3], 1, "wrongNodeType"],
    ];
    for (const [name, offset, total, bytes, node, code] of cases) {
      const context = mounted();
      assert.equal(context.chunk(offset, total, bytes, node)[0]?.code, code, name);
      assert.equal(context.urls.made.size, 0, name);
      assert.equal(context.frames().length, 0, name);
    }
  });

  test("an element with no viewer attribute takes no document", () => {
    const context = mounted();
    context.renderer.receive(context.builder.create(3, "div").insert(1, 3).frame());
    assert.equal(context.chunk(0, 3, [1, 2, 3], 3)[0]?.code, "wrongNodeType");
  });

  test("the attribute and a document in the same frame are checked together", () => {
    const context = setup();
    const renderer = new Renderer({ root: context.root as unknown as Element, send: context.send });
    const builder = new FrameBuilder();
    builder
      .create(2, "div")
      .prop(2, "data-spar-pdf", builder.str("2"))
      .push({
        op: "call",
        node: 2,
        method: builder.sid("loadPDF"),
        args: [{ type: "int", value: 0 }, { type: "int", value: 3 }, { type: "bytes", bytes: Uint8Array.from([37, 80, 68]) }],
      })
      .insert(1, 2);
    assert.deepEqual(renderer.receive(builder.frame()), []);
    const viewer = context.root.childNodes[0] as FakeElement;
    assert.match((viewer.childNodes[0] as FakeElement).getAttribute("src") ?? "", /#page=2$/);
  });
});

describe("pdfPage and pdfFrameURL", () => {
  test("a page is a positive whole number", () => {
    assert.equal(pdfPage("3"), 3);
    for (const value of [null, "", "0", "-1", "1.5", "x", "1e3", " 2"]) {
      assert.equal(pdfPage(value), null, String(value));
    }
  });

  test("the fragment is the page", () => {
    assert.equal(pdfFrameURL("blob:x", 7), "blob:x#page=7");
    assert.equal(pdfFrameURL("blob:x", null), "blob:x");
  });
});
