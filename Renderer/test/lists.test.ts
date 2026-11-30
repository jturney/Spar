import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { type ListClock, Lists, listTarget, tabStopIndex, typeAheadTarget } from "../src/lists.ts";
import { clickMode, holdTextSelection, moveMode, requestSelect, spaceMode } from "../src/selection.ts";

describe("listTarget", () => {
  test("Up and Down move one row and stop at the ends", () => {
    assert.equal(listTarget("ArrowDown", 1, 5, 3), 2);
    assert.equal(listTarget("ArrowUp", 1, 5, 3), 0);
    assert.equal(listTarget("ArrowUp", 0, 5, 3), 0);
    assert.equal(listTarget("ArrowDown", 4, 5, 3), 4);
  });

  test("Home and End go to the first and last row", () => {
    assert.equal(listTarget("Home", 3, 5, 3), 0);
    assert.equal(listTarget("End", 1, 5, 3), 4);
  });

  test("Page Up and Page Down move a screenful and stop at the ends", () => {
    assert.equal(listTarget("PageDown", 0, 20, 7), 7);
    assert.equal(listTarget("PageDown", 18, 20, 7), 19);
    assert.equal(listTarget("PageUp", 10, 20, 7), 3);
    assert.equal(listTarget("PageUp", 2, 20, 7), 0);
  });

  test("a page is at least one row", () => {
    assert.equal(listTarget("PageDown", 2, 20, 0), 3);
    assert.equal(listTarget("PageUp", 2, 20, -4), 1);
  });

  test("other keys, and a list with no rows, move nowhere", () => {
    assert.equal(listTarget("ArrowLeft", 1, 5, 3), undefined);
    assert.equal(listTarget("a", 1, 5, 3), undefined);
    assert.equal(listTarget("ArrowDown", 0, 0, 3), undefined);
  });
});

describe("typeAheadTarget", () => {
  const texts = ["Alpha", "Bravo", "Charlie", "Beta", "alpine"];

  test("a letter finds the next row that starts with it, ignoring case", () => {
    assert.equal(typeAheadTarget(texts, 0, "b"), 1);
    assert.equal(typeAheadTarget(texts, 1, "b"), 3);
    assert.equal(typeAheadTarget(texts, 0, "B"), 1);
  });

  test("the same letter again steps through the rows that start with it, and wraps", () => {
    assert.equal(typeAheadTarget(texts, 3, "b"), 1);
    assert.equal(typeAheadTarget(texts, 0, "a"), 4);
    assert.equal(typeAheadTarget(texts, 4, "a"), 0);
  });

  test("letters typed together match from the row the focus is on", () => {
    assert.equal(typeAheadTarget(texts, 0, "al"), 0);
    assert.equal(typeAheadTarget(texts, 1, "al"), 4);
    assert.equal(typeAheadTarget(texts, 0, "alp"), 0);
    assert.equal(typeAheadTarget(texts, 0, "alpi"), 4);
  });

  test("text is matched without its leading space", () => {
    assert.equal(typeAheadTarget(["  Gamma"], 0, "g"), 0);
  });

  test("nothing matches nothing", () => {
    assert.equal(typeAheadTarget(texts, 0, "z"), undefined);
    assert.equal(typeAheadTarget(texts, 0, ""), undefined);
    assert.equal(typeAheadTarget([], 0, "a"), undefined);
  });
});

describe("tabStopIndex", () => {
  test("the row that last had the focus keeps the stop", () => {
    assert.equal(tabStopIndex([false, true, false], 2), 2);
  });

  test("without one, the first selected row takes it", () => {
    assert.equal(tabStopIndex([false, false, true, true], -1), 2);
  });

  test("with no selection either, the first row does", () => {
    assert.equal(tabStopIndex([false, false], -1), 0);
  });

  test("a row that is gone gives the stop to the selected row", () => {
    assert.equal(tabStopIndex([false, true], 5), 1);
  });
});

describe("selection gestures", () => {
  const none = { metaKey: false, ctrlKey: false, shiftKey: false };

  test("a click replaces when one row is selectable, whatever the modifiers", () => {
    assert.equal(clickMode({ ...none, metaKey: true }, false), "replace");
    assert.equal(clickMode({ ...none, shiftKey: true }, false), "replace");
  });

  test("with several, Command or Control toggles and Shift extends", () => {
    assert.equal(clickMode(none, true), "replace");
    assert.equal(clickMode({ ...none, metaKey: true }, true), "toggle");
    assert.equal(clickMode({ ...none, ctrlKey: true }, true), "toggle");
    assert.equal(clickMode({ ...none, shiftKey: true }, true), "extend");
    assert.equal(clickMode({ ...none, shiftKey: true, ctrlKey: true }, true), "toggle");
  });

  test("a move selects with one row selectable, and with several only holding Shift", () => {
    assert.equal(moveMode(false, false), "replace");
    assert.equal(moveMode(true, false), "replace");
    assert.equal(moveMode(false, true), undefined);
    assert.equal(moveMode(true, true), "extend");
  });

  test("Space toggles with several and replaces with one", () => {
    assert.equal(spaceMode(true), "toggle");
    assert.equal(spaceMode(false), "replace");
  });

  test("a request goes only from a row that takes part in a selection", () => {
    const events: { type: string; detail: unknown }[] = [];
    const row = (attributes: string[]) => ({
      hasAttribute: (name: string) => attributes.includes(name),
      dispatchEvent: (event: CustomEvent) => void events.push({ type: event.type, detail: event.detail }),
    });
    requestSelect(row(["aria-selected"]) as unknown as Element, "extend");
    requestSelect(row([]) as unknown as Element, "replace");
    assert.deepEqual(events, [{ type: "spar-select", detail: "extend" }]);
  });

  test("Shift on a press keeps the text from being selected and focuses the row", () => {
    const log: string[] = [];
    const row = { focus: (options: unknown) => log.push(`focus ${JSON.stringify(options)}`) };
    const press = (shiftKey: boolean) =>
      ({ shiftKey, preventDefault: () => log.push("prevent") }) as unknown as MouseEvent;
    holdTextSelection(press(false), row as unknown as HTMLElement);
    assert.deepEqual(log, []);
    holdTextSelection(press(true), row as unknown as HTMLElement);
    assert.deepEqual(log, ["prevent", 'focus {"preventScroll":true}']);
    holdTextSelection(press(true), null);
  });
});

/** Just enough of an element for the list module. */
class Node {
  readonly nodeType = 1;
  readonly attributes = new Map<string, string>();
  readonly parentElement: Node | null = null;
  readonly ownerDocument: { defaultView: undefined; documentElement: { clientHeight: number } };
  readonly dispatched: { type: string; detail: unknown }[] = [];
  textContent = "";
  isConnected = true;
  scrollTop = 0;
  clientHeight = 160;
  focused = 0;
  height = 32;
  readonly kind: "list" | "row";
  readonly list: Node | null;
  constructor(
    kind: "list" | "row",
    list: Node | null,
    attributes: Record<string, string>,
    documentElement: { clientHeight: number },
  ) {
    this.kind = kind;
    this.list = list;
    this.attributes = new Map(Object.entries(attributes));
    this.ownerDocument = { defaultView: undefined, documentElement };
  }
  rows: Node[] = [];
  getAttribute(name: string): string | null {
    return this.attributes.get(name) ?? null;
  }
  setAttribute(name: string, value: string): void {
    this.attributes.set(name, value);
  }
  hasAttribute(name: string): boolean {
    return this.attributes.has(name);
  }
  closest(selector: string): Node | null {
    if (selector === ".spar-list-row") {
      return this.kind === "row" ? this : null;
    }
    if (selector === ".spar-list") {
      return this.kind === "list" ? this : this.list;
    }
    return null;
  }
  querySelectorAll(selector: string): Node[] {
    return selector === ".spar-list-row" ? this.rows : [];
  }
  body: Node | null = null;
  querySelector(selector: string): Node | null {
    return selector === ".spar-list-body" ? this.body : null;
  }
  focus(): void {
    this.focused++;
    focusedRow = this;
  }
  getBoundingClientRect(): { height: number } {
    return { height: this.height };
  }
  dispatchEvent(event: CustomEvent): void {
    this.dispatched.push({ type: event.type, detail: event.detail });
  }
}

let focusedRow: Node | undefined;

class ScriptedClock implements ListClock {
  private next = 1;
  readonly timers = new Map<number, () => void>();
  setTimer(callback: () => void): number {
    this.timers.set(this.next, callback);
    return this.next++;
  }
  clearTimer(handle: number): void {
    this.timers.delete(handle);
  }
  /** Runs every timer, as the time passing does. */
  elapse(): void {
    const due = [...this.timers.values()];
    this.timers.clear();
    due.forEach((callback) => callback());
  }
}

/** A root that remembers its listeners, so a test can send it events. */
class Root {
  readonly nodeType = 1;
  readonly ownerDocument = { defaultView: undefined };
  readonly listeners = new Map<string, ((event: unknown) => void)[]>();
  addEventListener(type: string, listener: (event: unknown) => void): void {
    this.listeners.set(type, [...(this.listeners.get(type) ?? []), listener]);
  }
  removeEventListener(type: string, listener: (event: unknown) => void): void {
    this.listeners.set(
      type,
      (this.listeners.get(type) ?? []).filter((each) => each !== listener),
    );
  }
  send(type: string, event: Record<string, unknown>): { defaultPrevented: boolean } {
    const full = {
      defaultPrevented: false,
      altKey: false,
      ctrlKey: false,
      metaKey: false,
      shiftKey: false,
      preventDefault() {
        full.defaultPrevented = true;
      },
      ...event,
    };
    this.listeners.get(type)?.forEach((listener) => listener(full));
    return full;
  }
}

function harness(texts: readonly string[], attributes: Record<string, string> = {}) {
  const root = new Root();
  const clock = new ScriptedClock();
  const documentElement = { clientHeight: 160 };
  const lists = new Lists(root as unknown as Element, clock);
  const list = new Node("list", null, { role: "listbox", ...attributes }, documentElement);
  list.rows = texts.map((text) => {
    const row = new Node("row", list, { role: "option", "aria-selected": "false" }, documentElement);
    row.textContent = text;
    return row;
  });
  focusedRow = undefined;
  const key = (target: Node, name: string, modifiers: Record<string, boolean> = {}) =>
    root.send("keydown", { target, key: name, ...modifiers });
  const modes = () => list.rows.flatMap((row) => row.dispatched.map((event) => `${event.type} ${event.detail}`));
  return { root, clock, lists, list, rows: list.rows, key, modes };
}

describe("Lists keys", () => {
  test("an arrow moves the focus and, with one row selectable, asks to select the row", () => {
    const { rows, key, modes } = harness(["a", "b", "c"]);
    const event = key(rows[0] as Node, "ArrowDown");
    assert.equal(event.defaultPrevented, true);
    assert.equal(focusedRow, rows[1]);
    assert.deepEqual(modes(), ["spar-select replace"]);
  });

  test("with several rows selectable a move only moves the focus, and Shift extends", () => {
    const { rows, key, modes } = harness(["a", "b", "c"], { "aria-multiselectable": "true" });
    key(rows[0] as Node, "ArrowDown");
    assert.equal(focusedRow, rows[1]);
    assert.deepEqual(modes(), []);
    key(rows[1] as Node, "ArrowDown", { shiftKey: true });
    assert.equal(focusedRow, rows[2]);
    assert.deepEqual(modes(), ["spar-select extend"]);
  });

  test("a move that goes nowhere asks for nothing, but the key is still taken", () => {
    const { rows, key, modes } = harness(["a", "b"]);
    const event = key(rows[1] as Node, "ArrowDown");
    assert.equal(event.defaultPrevented, true);
    assert.deepEqual(modes(), []);
  });

  test("Home, End and the page keys move by the list's rows and screen", () => {
    const { rows, key } = harness(["a", "b", "c", "d", "e", "f", "g", "h"]);
    key(rows[3] as Node, "End");
    assert.equal(focusedRow, rows[7]);
    key(rows[7] as Node, "Home");
    assert.equal(focusedRow, rows[0]);
    // 160 pixels of 32-pixel rows is five rows; a page moves four.
    key(rows[0] as Node, "PageDown");
    assert.equal(focusedRow, rows[4]);
    key(rows[4] as Node, "PageUp");
    assert.equal(focusedRow, rows[0]);
  });

  test("Space selects the row, or toggles it with several selectable", () => {
    const one = harness(["a", "b"]);
    one.key(one.rows[1] as Node, " ");
    assert.deepEqual(one.modes(), ["spar-select replace"]);
    const several = harness(["a", "b"], { "aria-multiselectable": "true" });
    several.key(several.rows[1] as Node, " ");
    assert.deepEqual(several.modes(), ["spar-select toggle"]);
  });

  test("Control or Command with A selects every row only where several can be selected", () => {
    const several = harness(["a", "b"], { "aria-multiselectable": "true" });
    const taken = several.key(several.rows[0] as Node, "a", { metaKey: true });
    assert.equal(taken.defaultPrevented, true);
    assert.deepEqual(several.modes(), ["spar-select all"]);
    const one = harness(["a", "b"]);
    one.key(one.rows[0] as Node, "A", { ctrlKey: true });
    assert.deepEqual(one.modes(), []);
  });

  test("a letter moves to the next row that starts with it, and letters together narrow", () => {
    const { rows, key, clock, modes } = harness(["Alpha", "Beta", "Bravo", "Brave"]);
    key(rows[0] as Node, "b");
    assert.equal(focusedRow, rows[1]);
    key(rows[1] as Node, "r");
    assert.equal(focusedRow, rows[2]);
    key(rows[2] as Node, "a");
    assert.equal(focusedRow, rows[2]);
    key(rows[2] as Node, "v");
    assert.equal(focusedRow, rows[2]);
    key(rows[2] as Node, "e");
    assert.equal(focusedRow, rows[3]);
    assert.deepEqual(modes(), ["spar-select replace", "spar-select replace", "spar-select replace"]);
    // After a pause the letters start over.
    clock.elapse();
    key(rows[3] as Node, "a");
    assert.equal(focusedRow, rows[0]);
  });

  test("a space after letters is part of the word, not a selection", () => {
    const { rows, key, modes } = harness(["Big cat", "Big dog", "Bigger"]);
    key(rows[2] as Node, "b");
    key(rows[0] as Node, "i");
    key(rows[0] as Node, "g");
    key(rows[0] as Node, " ");
    key(rows[0] as Node, "d");
    assert.equal(focusedRow, rows[1]);
    assert.ok(modes().every((mode) => mode === "spar-select replace"));
  });

  test("keys typed in something inside a row, or with Alt, are left alone", () => {
    const { rows, key, root, modes } = harness(["a", "b"]);
    const inner = new Node("list", null, {}, { clientHeight: 0 });
    inner.closest = (selector: string) => (selector === ".spar-list-row" ? (rows[0] as Node) : null);
    const event = root.send("keydown", { target: inner, key: "ArrowDown" });
    assert.equal(event.defaultPrevented, false);
    assert.equal(key(rows[0] as Node, "ArrowDown", { altKey: true }).defaultPrevented, false);
    assert.deepEqual(modes(), []);
  });

  test("a list that selects nothing has no keys", () => {
    const { rows, list, key, modes } = harness(["a", "b"]);
    list.attributes.set("role", "list");
    assert.equal(key(rows[0] as Node, "ArrowDown").defaultPrevented, false);
    assert.deepEqual(modes(), []);
  });
});

describe("Lists pointer", () => {
  test("a click asks to select the row; Command toggles and Shift extends with several", () => {
    const { root, rows, modes } = harness(["a", "b", "c"], { "aria-multiselectable": "true" });
    root.send("click", { target: rows[0] });
    root.send("click", { target: rows[1], metaKey: true });
    root.send("click", { target: rows[2], shiftKey: true });
    assert.deepEqual(modes(), ["spar-select replace", "spar-select toggle", "spar-select extend"]);
  });

  test("with one row selectable the modifiers mean nothing", () => {
    const { root, rows, modes } = harness(["a", "b"]);
    root.send("click", { target: rows[1], metaKey: true });
    assert.deepEqual(modes(), ["spar-select replace"]);
  });

  test("a press with Shift keeps the text from being selected, only with several selectable", () => {
    const several = harness(["a", "b"], { "aria-multiselectable": "true" });
    const held = several.root.send("mousedown", { target: several.rows[1], shiftKey: true });
    assert.equal(held.defaultPrevented, true);
    assert.equal(focusedRow, several.rows[1]);
    const one = harness(["a", "b"]);
    assert.equal(one.root.send("mousedown", { target: one.rows[1], shiftKey: true }).defaultPrevented, false);
  });

  test("the focus gives the row the Tab stop", () => {
    const { root, rows } = harness(["a", "b", "c"]);
    root.send("focusin", { target: rows[2] });
    assert.deepEqual(
      rows.map((row) => row.getAttribute("tabindex")),
      ["-1", "-1", "0"],
    );
    root.send("focusin", { target: rows[0] });
    assert.deepEqual(
      rows.map((row) => row.getAttribute("tabindex")),
      ["0", "-1", "-1"],
    );
  });

  test("close removes every listener", () => {
    const { root, lists } = harness(["a"]);
    lists.close();
    assert.equal([...root.listeners.values()].flat().length, 0);
  });
});

describe("Lists windowing", () => {
  /** A windowed list of 100 rows, of which the first three are rendered. */
  function windowed() {
    const context = harness(["a", "b", "c"], { class: "spar-list spar-list-windowed" });
    context.rows.forEach((row, index) => row.setAttribute("aria-posinset", String(index + 1)));
    const body = new Node("list", null, {}, { clientHeight: 0 });
    body.attributes.set("data-spar-first", "0");
    body.attributes.set("data-spar-end", "3");
    body.attributes.set("data-spar-count", "100");
    context.list.body = body;
    return context;
  }

  test("End scrolls to the last row, asks for the rows around it, and waits for them", () => {
    const { rows, list, key, modes } = windowed();
    key(rows[0] as Node, "End");
    // Row 100 is 3168 pixels down; scrolled until its bottom edge is the view's.
    assert.equal(list.scrollTop, 3040);
    assert.deepEqual(list.dispatched, [{ type: "spar-range", detail: "85,100" }]);
    assert.equal(focusedRow, undefined);
    assert.deepEqual(modes(), []);
  });

  test("a move within the rows rendered needs no scrolling", () => {
    const { rows, list, key, modes } = windowed();
    key(rows[0] as Node, "ArrowDown");
    assert.equal(focusedRow, rows[1]);
    assert.equal(list.scrollTop, 0);
    assert.deepEqual(modes(), ["spar-select replace"]);
  });

  test("the rows to move through are all of them, not the ones rendered", () => {
    const { rows, key } = windowed();
    // Down from the last row rendered, with 100 rows in all, goes to a row that is not there.
    key(rows[2] as Node, "ArrowDown");
    assert.equal(focusedRow, undefined);
  });
});
