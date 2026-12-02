import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { destinationAt, destinationName, edgeStep, parseDragToken } from "../src/drag.ts";
import { eventMessage } from "../src/events.ts";

/**
 * The drag controller's rules that need no layout. The controller itself, with real pointers,
 * keys and hit testing, is checked in Chromium and WebKit (`browser/drag.spec.ts`).
 */

/** An element as `destinationAt` sees it: attributes and a parent, with `closest` over them. */
class Box {
  readonly attributes: Record<string, string>;
  readonly parentElement: Box | null;
  constructor(attributes: Record<string, string>, parent: Box | null = null) {
    this.attributes = attributes;
    this.parentElement = parent;
  }
  getAttribute(name: string): string | null {
    return this.attributes[name] ?? null;
  }
  closest(selector: string): Box | null {
    assert.equal(selector, "[data-spar-drop]");
    for (let at: Box | null = this; at !== null; at = at.parentElement) {
      if ("data-spar-drop" in at.attributes) {
        return at;
      }
    }
    return null;
  }
  contains(other: Box): boolean {
    for (let at: Box | null = other; at !== null; at = at.parentElement) {
      if (at === this) {
        return true;
      }
    }
    return false;
  }
}

const asElements = (boxes: Box[]) => boxes as unknown as Element[];
const asElement = (box: Box) => box as unknown as Element;

describe("matching a drag to its destination", () => {
  const root = new Box({});
  const board = new Box({ "data-spar-drop": "App.Card" }, root);
  const list = new Box({ "data-spar-drop": "App.Card" }, board);
  const card = new Box({ "data-spar-drag": "App.Card" }, list);
  const numbers = new Box({ "data-spar-drop": "Swift.Int" }, list);
  const label = new Box({}, numbers);

  test("the nearest destination with the same token wins", () => {
    assert.equal(destinationAt(asElements([card]), "App.Card", asElement(root)), list);
  });

  test("a destination for another type is passed over for one further out", () => {
    assert.equal(destinationAt(asElements([label]), "App.Card", asElement(root)), list);
    assert.equal(destinationAt(asElements([label]), "Swift.Int", asElement(root)), numbers);
  });

  test("the topmost element at the point decides, then the ones under it", () => {
    const loose = new Box({}, root);
    assert.equal(destinationAt(asElements([loose, label]), "Swift.Int", asElement(root)), numbers);
  });

  test("nothing matches a token no destination has, or a destination outside the root", () => {
    assert.equal(destinationAt(asElements([card]), "App.Other", asElement(root)), null);
    const elsewhere = new Box({ "data-spar-drop": "App.Card" });
    assert.equal(destinationAt(asElements([elsewhere]), "App.Card", asElement(root)), null);
  });
});

describe("drag tokens", () => {
  test("a threshold in pixels and a hold in milliseconds or seconds", () => {
    assert.equal(parseDragToken(" 4px", "px"), 4);
    assert.equal(parseDragToken("6", "px"), 6);
    assert.equal(parseDragToken("400ms", "ms"), 400);
    assert.equal(parseDragToken("0.5s", "ms"), 500);
  });

  test("anything else is unreadable, so the default applies", () => {
    assert.equal(parseDragToken("", "px"), null);
    assert.equal(parseDragToken("4em", "px"), null);
    assert.equal(parseDragToken("4px", "ms"), null);
    assert.equal(parseDragToken("-4px", "px"), null);
  });
});

describe("scrolling at a scroller's edge", () => {
  test("only near an edge, faster closer to it, toward that edge", () => {
    assert.equal(edgeStep(200, 0, 400), 0);
    assert.ok(edgeStep(2, 0, 400) < 0);
    assert.ok(edgeStep(398, 0, 400) > 0);
    assert.ok(Math.abs(edgeStep(2, 0, 400)) > Math.abs(edgeStep(28, 0, 400)));
    assert.equal(edgeStep(-50, 0, 400), -16, "never faster than at the edge");
  });

  test("a small scroller keeps a middle that doesn't scroll", () => {
    assert.equal(edgeStep(20, 0, 40), 0);
    assert.ok(edgeStep(2, 0, 40) < 0);
  });
});

describe("naming a destination", () => {
  const named = (attributes: Record<string, string>, text: string) =>
    ({ getAttribute: (name: string) => attributes[name] ?? null, textContent: text }) as unknown as Element;

  test("its label, or else its text with the white space folded", () => {
    assert.equal(destinationName(named({ "aria-label": "Done" }, "Card A Card B")), "Done");
    assert.equal(destinationName(named({}, "  To do\n  Card A ")), "To do Card A");
    assert.equal(destinationName(named({ "aria-label": " " }, "")), "");
  });
});

describe("drag event messages", () => {
  const element = {} as Element;
  const state = { reportedSeq: 0 };

  test("a drop carries where it landed", () => {
    const event = new CustomEvent("spar-drop", { detail: { x: 12.5, y: 40 } });
    assert.deepEqual(JSON.parse(eventMessage(7, "spar-drop", event, element, state)), {
      t: "event", h: 7, kind: "spar-drop", x: 12.5, y: 40,
    });
  });

  test("a drop with no position lands at the corner", () => {
    const event = new CustomEvent("spar-drop", { detail: { x: Number.NaN } });
    assert.deepEqual(JSON.parse(eventMessage(7, "spar-drop", event, element, state)), {
      t: "event", h: 7, kind: "spar-drop", x: 0, y: 0,
    });
  });

  test("the end says how the drag ended, and the others carry nothing", () => {
    const end = new CustomEvent("spar-dragend", { detail: "cancelled" });
    assert.deepEqual(JSON.parse(eventMessage(8, "spar-dragend", end, element, state)), {
      t: "event", h: 8, kind: "spar-dragend", value: "cancelled",
    });
    for (const kind of ["spar-dragstart", "spar-dragenter", "spar-dragleave"]) {
      assert.deepEqual(JSON.parse(eventMessage(9, kind, new CustomEvent(kind), element, state)), {
        t: "event", h: 9, kind,
      });
    }
  });
});
