import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { TextEditors } from "../src/texteditors.ts";

/** A textarea that lays out like a box: its content height decides `scrollHeight`. */
class StubEditor {
  localName = "textarea";
  classList = { contains: (name: string) => this.classes.has(name) };
  style: { height: string } = { height: "" };
  offsetHeight = 0;
  clientWidth = 300;
  scrollTop = 0;
  contentHeight = 40;
  readonly heights: string[] = [];
  private readonly classes = new Set(["spar-texteditor"]);
  private readonly padding = 18;
  private readonly borders = 2;

  get clientHeight(): number {
    return this.offsetHeight - this.borders;
  }
  get scrollHeight(): number {
    return Math.max(this.contentHeight + this.padding - 0, 0);
  }
  /** The browser lays out on the read of `offsetHeight`, after `height` was set to auto. */
  setHeight(): void {
    this.offsetHeight = this.contentHeight + this.padding + this.borders;
  }
}

function harness(native: boolean | undefined) {
  const listeners = new Map<string, (event: Event) => void>();
  const observed: unknown[] = [];
  let report: ((entries: unknown[]) => void) | undefined;
  class StubObserver {
    constructor(callback: (entries: unknown[]) => void) {
      report = callback;
    }
    observe(element: unknown) {
      observed.push(element);
    }
    disconnect() {
      observed.length = 0;
    }
  }
  const root = {
    ownerDocument: { defaultView: { ResizeObserver: StubObserver, CSS: { supports: () => false } } },
    addEventListener: (type: string, listener: (event: Event) => void) => listeners.set(type, listener),
    removeEventListener: (type: string) => listeners.delete(type),
  };
  const editors = new TextEditors(root as unknown as Element, native);
  const editor = new StubEditor();
  const element = editor as unknown as HTMLTextAreaElement;
  // Make the stub lay out when the module resets the height.
  let height = "";
  Object.defineProperty(editor.style, "height", {
    get: () => height,
    set: (value: string) => {
      height = value;
      editor.heights.push(value);
      if (value === "auto") {
        editor.setHeight();
      }
    },
  });
  return { editors, editor, element, listeners, observed, report: (entries: unknown[]) => report?.(entries) };
}

describe("text editors", () => {
  test("where the engine sizes them, nothing is listened to or set", () => {
    const { editors, editor, element, listeners, observed } = harness(true);
    assert.equal(editors.sizesEditors, false);
    assert.equal(listeners.size, 0);
    editors.sync(element);
    assert.deepEqual(editor.heights, []);
    assert.equal(observed.length, 0);
  });

  test("without field-sizing, an input event sets the height from the text", () => {
    const { editors, editor, element, listeners } = harness(undefined);
    assert.equal(editors.sizesEditors, true);
    editor.contentHeight = 100;
    listeners.get("input")?.({ target: element } as unknown as Event);
    assert.equal(editor.heights.at(-1), `${100 + 18 + 2}px`);
  });

  test("an input event on anything else is ignored", () => {
    const { listeners, editor } = harness(false);
    listeners.get("input")?.({ target: { localName: "input", classList: { contains: () => false } } } as unknown as Event);
    assert.deepEqual(editor.heights, []);
  });

  test("an answer from Swift sizes the editor and starts watching its width", () => {
    const { editors, editor, element, observed } = harness(false);
    editor.contentHeight = 60;
    editors.sync(element);
    assert.equal(editor.heights.at(-1), `${60 + 18 + 2}px`);
    assert.deepEqual(observed, [editor]);
  });

  test("a different width resizes it, and the same width does not", () => {
    const { editors, editor, element, report } = harness(false);
    editors.sync(element);
    const before = editor.heights.length;
    report([{ target: editor }]);
    assert.equal(editor.heights.length, before, "the size our own change caused");
    editor.clientWidth = 200;
    editor.contentHeight = 80;
    report([{ target: editor }]);
    assert.equal(editor.heights.at(-1), `${80 + 18 + 2}px`);
  });

  test("close removes the listener and stops watching", () => {
    const { editors, element, listeners, observed } = harness(false);
    editors.sync(element);
    editors.close();
    assert.equal(listeners.size, 0);
    assert.equal(observed.length, 0);
  });
});
