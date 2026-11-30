import assert from "node:assert/strict";
import { afterEach, describe, mock, test } from "node:test";

import { Renderer } from "../src/renderer.ts";
import { MIN_REPORT_INTERVAL, Sliders, type SliderClock } from "../src/sliders.ts";
import { FakeElement, FakeEvent, setup } from "./fake-dom.ts";
import { FrameBuilder } from "./encode.ts";

/** A clock and frame queue that only move when a test says so. */
class ScriptedClock implements SliderClock {
  time = 1000;
  private next = 1;
  readonly frames = new Map<number, () => void>();

  now(): number {
    return this.time;
  }
  requestFrame(callback: () => void): number {
    this.frames.set(this.next, callback);
    return this.next++;
  }
  cancelFrame(handle: number): void {
    this.frames.delete(handle);
  }
  /** Moves time on by `milliseconds` and runs the frame callbacks asked for so far. */
  frame(milliseconds = 16.7): void {
    this.time += milliseconds;
    const callbacks = [...this.frames.values()];
    this.frames.clear();
    for (const callback of callbacks) {
      callback();
    }
  }
}

function harness() {
  const context = setup();
  const clock = new ScriptedClock();
  const sliders = new Sliders(context.root as unknown as Element, clock);
  const input = context.document.createElement("input");
  input.setAttribute("type", "range");
  input.setAttribute("min", "0");
  input.setAttribute("max", "100");
  input.value = "0";
  context.root.append(input);
  /** What the page and the module did, in order. */
  const log: string[] = [];
  input.addEventListener("spar-editing", ((event: CustomEvent) => log.push(event.detail)) as never);
  const reportValue = () => log.push(`report ${input.value}`);
  /** The user moves the thumb: the value changes and the `input` event reaches the module. */
  const move = (value: string) => {
    input.value = value;
    sliders.report(input as unknown as Element, reportValue);
  };
  const fire = (type: string, init: Record<string, unknown> = {}) =>
    context.root.dispatchEvent(new FakeEvent(type, { target: input, ...init }));
  const fireOnDocument = (type: string) => context.document.dispatchEvent(new FakeEvent(type));
  return { ...context, clock, sliders, input, log, move, fire, fireOnDocument };
}

describe("coalescing", () => {
  test("many input events in one frame report once, with the last value", () => {
    const { clock, move, log } = harness();
    move("10");
    move("20");
    move("30");
    assert.deepEqual(log, ["begin"], "nothing is reported before the frame");
    clock.frame();
    assert.deepEqual(log, ["begin", "report 30"]);
    clock.frame();
    assert.deepEqual(log, ["begin", "report 30"], "and nothing more for what was already sent");
  });

  test("an element is reported at most once every 16 ms, however often frames come", () => {
    const { clock, move, log } = harness();
    move("10");
    clock.frame(16.7);
    move("20");
    clock.frame(4);
    assert.deepEqual(log.filter((entry) => entry.startsWith("report")), ["report 10"], "too soon");
    move("30");
    clock.frame(4);
    clock.frame(4);
    assert.deepEqual(log.filter((entry) => entry.startsWith("report")), ["report 10"], "still too soon");
    clock.frame(MIN_REPORT_INTERVAL);
    assert.deepEqual(log.filter((entry) => entry.startsWith("report")), ["report 10", "report 30"]);
  });

  test("a display at 240 Hz sends about 60 reports a second", () => {
    const { clock, move, log } = harness();
    const frame = 1000 / 240;
    for (let i = 0; i < 240; i++) {
      move(String(i % 100));
      clock.frame(frame);
    }
    const reports = log.filter((entry) => entry.startsWith("report")).length;
    assert.ok(reports <= 62 && reports >= 40, `${reports} reports in a second`);
  });

  test("a held report is dropped for an element that left the page", () => {
    const { clock, move, input, log, sliders } = harness();
    move("10");
    (input as unknown as { isConnected: boolean }).isConnected = false;
    clock.frame();
    assert.deepEqual(log, ["begin"]);
    assert.equal(sliders.holds(input as unknown as Element), false);
  });

  test("an element is held until its report goes out", () => {
    const { clock, move, input, sliders } = harness();
    assert.equal(sliders.holds(input as unknown as Element), false);
    move("10");
    assert.equal(sliders.holds(input as unknown as Element), true);
    clock.frame();
    assert.equal(sliders.holds(input as unknown as Element), false);
  });

  test("a held report goes out at once when the page is hidden", () => {
    const { move, log, document, fireOnDocument } = harness();
    move("10");
    document.visibilityState = "hidden";
    fireOnDocument("visibilitychange");
    assert.deepEqual(log, ["begin", "report 10"]);
  });

  test("closing drops held reports and stops listening", () => {
    const { move, log, sliders, clock, root, document } = harness();
    move("10");
    sliders.close();
    clock.frame();
    assert.deepEqual(log, ["begin"]);
    assert.equal(clock.frames.size, 0);
    assert.equal(root.listenerCount(), 0);
    assert.equal(document.listenerCount(), 0);
  });
});

describe("editing", () => {
  test("a drag is one begin and one end, with the last value reported before the end", () => {
    const { move, fire, fireOnDocument, clock, log } = harness();
    fire("pointerdown", { button: 0 });
    move("10");
    clock.frame();
    move("40");
    fireOnDocument("pointerup");
    fire("change");
    assert.deepEqual(log, ["begin", "report 10", "report 40", "end"]);
  });

  test("a press and release with no movement still begins and ends", () => {
    const { fire, fireOnDocument, log } = harness();
    fire("pointerdown", { button: 0 });
    fireOnDocument("pointerup");
    assert.deepEqual(log, ["begin", "end"]);
  });

  test("the change event flushes before it ends the editing", () => {
    const { move, fire, log } = harness();
    fire("pointerdown", { button: 0 });
    move("70");
    fire("change");
    assert.deepEqual(log, ["begin", "report 70", "end"]);
    fire("change");
    assert.deepEqual(log, ["begin", "report 70", "end"], "once for each begin");
  });

  test("a drag cancelled or captured away ends once", () => {
    for (const end of ["pointercancel", "lostpointercapture"]) {
      const { move, fire, fireOnDocument, log } = harness();
      fire("pointerdown", { button: 0 });
      move("5");
      if (end === "pointercancel") {
        fireOnDocument(end);
      } else {
        fire(end);
      }
      fireOnDocument("pointerup");
      fire("change");
      assert.deepEqual(log, ["begin", "report 5", "end"], end);
    }
  });

  test("a key press begins on the first moving key and ends on its keyup", () => {
    const { move, fire, clock, log } = harness();
    fire("keydown", { key: "ArrowRight" });
    move("1");
    fire("change");
    clock.frame();
    // Holding the key repeats keydown, input and change; it stays one session.
    fire("keydown", { key: "ArrowRight", repeat: true });
    move("2");
    fire("change");
    fire("keyup", { key: "ArrowRight" });
    assert.deepEqual(log, ["begin", "report 1", "report 2", "end"]);
  });

  test("keys that don't move the thumb, and modified ones, begin nothing", () => {
    const { fire, log } = harness();
    fire("keydown", { key: "Tab" });
    fire("keydown", { key: "a" });
    fire("keydown", { key: "ArrowLeft", metaKey: true });
    fire("keydown", { key: "ArrowLeft", altKey: true });
    fire("keyup", { key: "Tab" });
    assert.deepEqual(log, []);
    for (const key of ["Home", "End", "PageUp", "PageDown", "ArrowUp", "ArrowDown", "ArrowLeft"]) {
      fire("keydown", { key });
      fire("keyup", { key });
    }
    assert.equal(log.filter((entry) => entry === "begin").length, 7);
    assert.equal(log.filter((entry) => entry === "end").length, 7);
  });

  test("losing the focus flushes and ends the editing", () => {
    const { move, fire, log } = harness();
    fire("keydown", { key: "ArrowRight" });
    move("9");
    fire("blur");
    fire("keyup", { key: "ArrowRight" });
    assert.deepEqual(log, ["begin", "report 9", "end"]);
  });

  test("a change with no pointer or key before it is an editing of its own", () => {
    const { move, fire, log } = harness();
    move("33");
    fire("change");
    assert.deepEqual(log, ["begin", "report 33", "end"]);
  });

  test("a second drag begins again", () => {
    const { move, fire, fireOnDocument, log } = harness();
    for (const value of ["1", "2"]) {
      fire("pointerdown", { button: 0 });
      move(value);
      fireOnDocument("pointerup");
    }
    assert.deepEqual(log, ["begin", "report 1", "end", "begin", "report 2", "end"]);
  });

  test("a secondary button does not begin a drag", () => {
    const { fire, log } = harness();
    fire("pointerdown", { button: 2 });
    assert.deepEqual(log, []);
  });

  test("events on other elements, or on inputs that are not ranges, are not its business", () => {
    const { fire, root, document, log, sliders } = harness();
    const field = document.createElement("input");
    root.append(field);
    root.dispatchEvent(new FakeEvent("pointerdown", { target: field, button: 0 }));
    root.dispatchEvent(new FakeEvent("keydown", { target: field, key: "ArrowLeft" }));
    root.dispatchEvent(new FakeEvent("change", { target: field }));
    assert.equal(sliders.isRange(field as unknown as Element), false);
    fire("keydown", { key: "ArrowLeft", target: root });
    assert.deepEqual(log, []);
  });
});

describe("the fill", () => {
  const fill = (input: FakeElement) => input.style.getPropertyValue("--spar-slider-fill");

  test("it follows the value on every input", () => {
    const { move, input } = harness();
    move("25");
    assert.equal(fill(input), "25");
    move("100");
    assert.equal(fill(input), "100");
    move("33.333333");
    assert.equal(fill(input), "33.333");
  });

  test("it respects the bounds, and never leaves 0 to 100", () => {
    const { sliders, input } = harness();
    input.setAttribute("min", "-50");
    input.setAttribute("max", "50");
    input.value = "0";
    sliders.sync(input as unknown as Element);
    assert.equal(fill(input), "50");
    input.value = "99";
    sliders.sync(input as unknown as Element);
    assert.equal(fill(input), "100");
    input.setAttribute("max", "-50");
    sliders.sync(input as unknown as Element);
    assert.equal(fill(input), "0", "an empty range fills nothing");
  });

  test("an element that is not a range input is left alone", () => {
    const { document, sliders } = harness();
    const field = document.createElement("input");
    field.value = "50";
    sliders.sync(field as unknown as Element);
    assert.equal(field.style.getPropertyValue("--spar-slider-fill"), "");
  });
});

/** A renderer with a range input, node 2, listening for `input` as handler 7. */
function mountedSlider() {
  // The module reads the page's clock, so a test moves it by hand.
  const time = { now: 1000 };
  mock.method(performance, "now", () => time.now);
  const context = setup();
  const window = context.document.defaultView;
  const renderer = new Renderer({ root: context.root as unknown as Element, send: context.send });
  const b = new FrameBuilder();
  b.create(2, "input")
    .prop(2, "max", b.str("100"))
    .prop(2, "min", b.str("0"))
    .prop(2, "step", b.str("1"))
    .prop(2, "type", b.str("range"))
    .insert(1, 2)
    .listen(2, "input", 7)
    .listen(2, "spar-editing", 8);
  assert.deepEqual(renderer.receive(b.push({ op: "setInputValue", node: 2, value: b.sid("40"), seq: 0 }).frame()), []);
  const input = context.root.childNodes[0] as FakeElement;
  context.messages.length = 0;
  const answer = (value: string, seq: number) => {
    assert.deepEqual(renderer.receive(b.push({ op: "setInputValue", node: 2, value: b.sid(value), seq }).frame()), []);
  };
  const prop = (key: string, value: string) => {
    assert.deepEqual(renderer.receive(b.prop(2, key, b.str(value)).frame()), []);
  };
  const fire = (type: string, init: Record<string, unknown> = {}) =>
    context.root.dispatchEvent(new FakeEvent(type, { target: input, ...init }));
  return { ...context, time, window, renderer, input, answer, prop, fire };
}

describe("through the renderer", () => {
  afterEach(() => mock.restoreAll());

  test("input events are held to the frame, and the report carries the value and seq of then", () => {
    const { window, input, messages } = mountedSlider();
    input.value = "41";
    input.dispatchEvent(new FakeEvent("input"));
    input.value = "42";
    input.dispatchEvent(new FakeEvent("input"));
    assert.deepEqual(messages, [{ t: "event", h: 8, kind: "spar-editing", value: "begin" }]);
    window.runFrame();
    assert.deepEqual(messages.slice(1), [{ t: "event", h: 7, kind: "input", value: "42", seq: 1 }]);
  });

  test("the thumb's fill is set when the frame mounts the input, and follows setInputValue and the bounds", () => {
    const { input, answer, prop } = mountedSlider();
    assert.equal(input.style.getPropertyValue("--spar-slider-fill"), "40");
    answer("80", 0);
    assert.equal(input.style.getPropertyValue("--spar-slider-fill"), "80");
    prop("max", "200");
    assert.equal(input.style.getPropertyValue("--spar-slider-fill"), "40");
    prop("min", "50");
    assert.equal(input.style.getPropertyValue("--spar-slider-fill"), "20");
  });

  test("an answer is dropped while a report is held, whatever its seq", () => {
    const { time, window, input, answer, messages } = mountedSlider();
    input.value = "55";
    input.dispatchEvent(new FakeEvent("input"));
    window.runFrame();
    assert.equal(messages.at(-1) !== undefined && (messages.at(-1) as { seq: number }).seq, 1);
    // The user keeps dragging: a report is held, and Swift's answer to the sent one arrives.
    input.value = "60";
    input.dispatchEvent(new FakeEvent("input"));
    answer("55", 1);
    assert.equal(input.value, "60", "the held position survives an answer with the latest seq");
    time.now += 17;
    window.runFrame();
    // The held report has gone out with seq 2; an answer to seq 1 is stale, one to seq 2 applies.
    answer("56", 1);
    assert.equal(input.value, "60");
    answer("58", 2);
    assert.equal(input.value, "58");
  });

  test("a held report is flushed before change and before the editing ends, in order", () => {
    const { input, fire, messages } = mountedSlider();
    fire("pointerdown", { button: 0 });
    input.value = "70";
    input.dispatchEvent(new FakeEvent("input"));
    fire("change");
    assert.deepEqual(
      messages.map((message) => {
        const event = message as { kind: string; value?: string };
        return `${event.kind}:${event.value}`;
      }),
      ["spar-editing:begin", "input:70", "spar-editing:end"],
    );
  });

  test("a text field's input events are not held", () => {
    const context = setup();
    const renderer = new Renderer({ root: context.root as unknown as Element, send: context.send });
    const b = new FrameBuilder();
    b.create(2, "input").insert(1, 2).listen(2, "input", 7);
    renderer.receive(b.frame());
    const input = context.root.childNodes[0] as FakeElement;
    input.value = "a";
    input.dispatchEvent(new FakeEvent("input"));
    assert.deepEqual(context.messages, [{ t: "event", h: 7, kind: "input", value: "a", seq: 1 }]);
  });
});
