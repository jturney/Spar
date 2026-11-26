/**
 * Motion: the renderer's half of `animate` and `leave` (see "Motion" in docs/protocol.md).
 *
 * An animated segment measures the elements in its scope when it opens. When the frame ends,
 * the renderer takes leaving elements out of flow, measures again, and slides or resizes each
 * element whose box changed from where it was, entering elements play their transition in, and
 * leaving ones play theirs out, then are reported `left`. With reduced motion, or where the page
 * can't animate, every change is immediate.
 */

/** A spring as `animate` gives it; `null` fields come from the motion tokens. */
export interface Spring {
  duration: number | null;
  bounce: number | null;
}

/** A spring resolved to what the Web Animations API takes. */
export interface Timing {
  /** Milliseconds until the spring settles. */
  duration: number;
  /** A CSS `linear()` easing that follows the spring. */
  easing: string;
}

/**
 * The spring SwiftUI's `spring(duration:bounce:)` describes: the step response of a unit mass
 * with stiffness `(2π / duration)²` and damping from the bounce, sampled until it settles.
 */
export function springTiming(duration: number, bounce: number): Timing {
  if (!(duration > 0)) {
    return { duration: 0, easing: "linear" };
  }
  const stiffness = (2 * Math.PI / duration) ** 2;
  const damping = bounce >= 0
    ? 4 * Math.PI * (1 - bounce) / duration
    : 4 * Math.PI / (duration * (1 + bounce));
  const step = 1 / 600;
  let position = 0;
  let velocity = 0;
  const samples: number[] = [0];
  let settled = 0;
  // Integrated in small steps until it stays within 0.1% of rest, up to five durations.
  for (let time = step; time < duration * 5; time += step) {
    const acceleration = stiffness * (1 - position) - damping * velocity;
    velocity += acceleration * step;
    position += velocity * step;
    samples.push(position);
    if (Math.abs(1 - position) < 0.001 && Math.abs(velocity) < 0.01) {
      settled += 1;
      if (settled > 6) {
        break;
      }
    } else {
      settled = 0;
    }
  }
  samples[samples.length - 1] = 1;
  const seconds = (samples.length - 1) * step;
  // About one point per 16 ms is smooth at any frame rate and keeps the easing short.
  const points = Math.max(8, Math.min(80, Math.round(seconds * 60)));
  const values: string[] = [];
  for (let index = 0; index <= points; index++) {
    const sample = samples[Math.round((index / points) * (samples.length - 1))] ?? 1;
    values.push(String(Math.round(sample * 10000) / 10000));
  }
  return { duration: Math.round(seconds * 1000), easing: `linear(${values.join(", ")})` };
}

/** A box, in viewport pixels. */
export interface Box {
  x: number;
  y: number;
  width: number;
  height: number;
}

/**
 * How far an element moved and resized, apart from how its parent moved: a child carried
 * along by its parent's move doesn't move again on its own.
 */
export function relativeChange(
  before: Box,
  after: Box,
  parentBefore: Box | undefined,
  parentAfter: Box | undefined,
): { dx: number; dy: number; width: number; height: number } {
  const carriedX = parentBefore && parentAfter ? parentAfter.x - parentBefore.x : 0;
  const carriedY = parentBefore && parentAfter ? parentAfter.y - parentBefore.y : 0;
  return {
    dx: before.x - (after.x - carriedX),
    dy: before.y - (after.y - carriedY),
    width: before.width,
    height: before.height,
  };
}

/** The effects a `data-spar-transition` names for entering or leaving. */
export function transitionEffects(attribute: string | null, entering: boolean): string[] {
  if (attribute === null || attribute.trim() === "") {
    return ["opacity"];
  }
  const effects: string[] = [];
  for (const token of attribute.trim().split(/\s+/)) {
    if (token.startsWith("in:")) {
      if (entering) effects.push(token.slice(3));
    } else if (token.startsWith("out:")) {
      if (!entering) effects.push(token.slice(4));
    } else {
      effects.push(token);
    }
  }
  return effects;
}

/**
 * The keyframe that shows an element fully out: where it enters from, or leaves to. `null`
 * for `identity`, which has none.
 */
export function hiddenKeyframe(effects: readonly string[], rightToLeft: boolean): Keyframe | null {
  const transforms: string[] = [];
  let opacity: number | undefined;
  for (const effect of effects) {
    switch (effect) {
      case "opacity":
        opacity = 0;
        break;
      case "scale":
        transforms.push("scale(0.85)");
        opacity = 0;
        break;
      case "move-top":
        transforms.push("translateY(-100%)");
        break;
      case "move-bottom":
        transforms.push("translateY(100%)");
        break;
      case "move-leading":
        transforms.push(`translateX(${rightToLeft ? "" : "-"}100%)`);
        break;
      case "move-trailing":
        transforms.push(`translateX(${rightToLeft ? "-" : ""}100%)`);
        break;
      default:
        break;
    }
  }
  if (transforms.length === 0 && opacity === undefined) {
    return null;
  }
  const frame: Keyframe = {};
  if (transforms.length > 0) {
    frame["transform"] = transforms.join(" ");
  }
  if (opacity !== undefined) {
    frame["opacity"] = opacity;
  }
  return frame;
}

/** Elements measured in more than this many in one scope aren't moved, only entered and left. */
const MEASURE_LIMIT = 2000;

/** The inline styles that take a leaving element out of flow, restored if it comes back. */
const OUT_OF_FLOW = ["position", "left", "top", "width", "height", "margin", "pointer-events", "z-index"] as const;

interface Leaving {
  node: number;
  /** Where it was before it left, to hold it there out of flow. */
  box: Box | null;
  /** The inline styles it had, to put back if it returns. */
  saved: Map<string, string> | null;
  animation: Animation | null;
  /** Set once the frame it left in ends, when its styles and animation are in place. */
  started: boolean;
}

interface Measured {
  box: Box;
  timing: Timing;
  parent: Element | null;
}

/** What the motion needs from the session. */
export interface MotionHost {
  /** Sends a message to Swift. */
  send(message: string): void;
}

/** Per-session motion state. */
export class Motion {
  private readonly host: MotionHost;
  private readonly window: (Window & typeof globalThis) | null;
  /** The open segment's timing, or `null` outside one. */
  private current: Timing | null = null;
  /** Elements measured this frame, before the segments' changes. */
  private readonly measured = new Map<Element, Measured>();
  /** Elements that enter this frame, with their timing. */
  private readonly entering = new Map<Element, Timing>();
  /** Elements created this frame: a child inserted into one enters with it, not on its own. */
  private readonly created = new Set<Element>();
  private readonly leaving = new Map<Element, Leaving>();
  /** Leaving elements that come back this frame. */
  private readonly returning = new Map<Element, Timing | null>();
  /** Elements the page reports left, sent together. */
  private leftQueue: number[] = [];
  /** Every animation of ours that hasn't ended. */
  private readonly running = new Set<Animation>();
  /** Our running move and resize animations, by element, so a new one replaces them. */
  private readonly moves = new WeakMap<Element, Animation>();

  private readonly document: Document;
  /** Finishes every animation when the page is hidden. */
  private readonly visibilityListener = () => {
    if (this.document.visibilityState === "hidden") {
      this.finishAll();
    }
  };

  constructor(host: MotionHost, root: Element) {
    this.host = host;
    this.document = root.ownerDocument;
    this.window = (root.ownerDocument.defaultView as (Window & typeof globalThis) | null) ?? null;
    this.document.addEventListener?.("visibilitychange", this.visibilityListener);
  }

  /** Stops listening; the session is over. */
  close(): void {
    this.document.removeEventListener?.("visibilitychange", this.visibilityListener);
  }

  /**
   * Whether changes animate: the page can animate, the user hasn't asked for less motion, and
   * the page is showing. A hidden page's animation clock stands still, so an exit there would
   * never end, and nobody would see it anyway.
   */
  private get animates(): boolean {
    const window = this.window;
    if (!window || typeof window.Element?.prototype?.animate !== "function") {
      return false;
    }
    if (this.document.visibilityState === "hidden") {
      return false;
    }
    return !window.matchMedia?.("(prefers-reduced-motion: reduce)").matches;
  }

  /** Ends every animation of ours at once, so leaving elements are reported left. */
  private finishAll(): void {
    for (const animation of [...this.running]) {
      animation.finish();
    }
  }

  /** Plays keyframes on an element, keeping the animation until it ends. */
  private play(element: Element, keyframes: Keyframe[], options: KeyframeAnimationOptions): Animation {
    const animation = element.animate(keyframes, options);
    this.running.add(animation);
    const done = () => this.running.delete(animation);
    animation.addEventListener("finish", done);
    animation.addEventListener("cancel", done);
    return animation;
  }

  /** `create`: notes an element made this frame. */
  noteCreated(element: Element): void {
    this.created.add(element);
  }

  /**
   * `animate`: opens a segment over `scope`, whose Swift-made elements are `elements`, or ends
   * the open one when `scope` is `null`.
   */
  segment(scope: Element | null, elements: () => readonly { element: Element; parent: Element | null }[], spring: Spring): void {
    if (scope === null || !this.animates) {
      this.current = null;
      return;
    }
    const timing = this.timing(spring, scope);
    this.current = timing;
    const list = elements();
    if (list.length > MEASURE_LIMIT) {
      return;
    }
    for (const { element, parent } of list) {

      if (!this.measured.has(element) && !this.created.has(element)) {
        this.measured.set(element, { box: boxOf(element), timing, parent });
      }
    }
  }

  /** `insert`: an element made this frame enters; a leaving one comes back. */
  inserted(element: Element, parent: Element): void {
    if (this.leaving.has(element)) {
      this.returning.set(element, this.current);
      return;
    }
    if (this.current !== null && this.created.has(element) && !this.created.has(parent)) {
      this.entering.set(element, this.current);
    }
  }

  /** `leave`: the element starts leaving, in the open segment's spring or the tokens'. */
  leave(element: Element, node: number): void {
    if (this.leaving.has(element)) {
      this.returning.delete(element);
      return;
    }
    const measured = this.measured.get(element);
    const record: Leaving = {
      node,
      box: this.animates ? measured?.box ?? boxOf(element) : null,
      saved: null,
      animation: null,
      started: false,
    };
    this.leaving.set(element, record);
    this.returning.delete(element);
    if (this.current !== null) {
      this.exitTiming.set(element, this.current);
    }
    element.setAttribute("inert", "");
    element.setAttribute("aria-hidden", "true");
    if (!this.animates) {
      (element as HTMLElement).style?.setProperty("display", "none");
      this.queueLeft(node);
    }
  }

  /** `remove` or a removed ancestor: the element is gone. */
  forget(element: Element): void {
    const record = this.leaving.get(element);
    if (record) {
      record.animation?.cancel();
      this.leaving.delete(element);
    }
    this.returning.delete(element);
    this.entering.delete(element);
  }

  /** The frame's ops are applied: animate what the segments changed. */
  finishFrame(): void {
    this.current = null;
    try {
      this.settle();
    } finally {
      this.measured.clear();
      this.entering.clear();
      this.created.clear();
      this.returning.clear();
    }
  }

  private settle(): void {
    for (const [element, timing] of this.returning) {
      this.comeBack(element, timing);
    }
    const starting = [...this.leaving].filter(([, record]) => !record.started);
    if (this.measured.size === 0 && this.entering.size === 0 && starting.length === 0) {
      return;
    }
    // Leaving elements go out of flow first, so their neighbours close up before they're
    // measured again.
    for (const [element, record] of starting) {
      this.takeOutOfFlow(element, record);
    }
    // Our own moves would skew the new boxes; each starts again from where it is now.
    for (const element of this.measured.keys()) {
      this.moves.get(element)?.cancel();
    }
    const after = new Map<Element, Box>();
    for (const element of this.measured.keys()) {
      if (element.isConnected && !this.leaving.has(element)) {
        after.set(element, boxOf(element));
      }
    }
    for (const [element, { box, timing, parent }] of this.measured) {
      const now = after.get(element);
      if (now) {
        this.flip(element, box, now, parent ? this.measured.get(parent)?.box : undefined, parent ? after.get(parent) : undefined, timing);
      }
    }
    for (const [element, timing] of this.entering) {
      if (element.isConnected) {
        this.enter(element, timing);
      }
    }
    for (const [element, record] of starting) {
      this.exit(element, record);
    }
  }

  private flip(element: Element, before: Box, after: Box, parentBefore: Box | undefined, parentAfter: Box | undefined, timing: Timing): void {
    if (timing.duration === 0 || isEmpty(before) || isEmpty(after)) {
      return;
    }
    const change = relativeChange(before, after, parentBefore, parentAfter);
    const moved = Math.abs(change.dx) >= 0.5 || Math.abs(change.dy) >= 0.5;
    const resized = Math.abs(before.width - after.width) >= 0.5 || Math.abs(before.height - after.height) >= 0.5;
    if (!moved && !resized) {
      return;
    }
    const from: Keyframe = {};
    const to: Keyframe = {};
    if (moved) {
      from["transform"] = `translate(${round(change.dx)}px, ${round(change.dy)}px)`;
      to["transform"] = "translate(0px, 0px)";
      from["composite"] = "add";
      to["composite"] = "add";
    }
    if (resized) {
      const style = this.window?.getComputedStyle(element);
      const inset = style?.boxSizing === "border-box" ? { x: 0, y: 0 } : edges(style);
      from["width"] = `${round(before.width - inset.x)}px`;
      from["height"] = `${round(before.height - inset.y)}px`;
      to["width"] = `${round(after.width - inset.x)}px`;
      to["height"] = `${round(after.height - inset.y)}px`;
      from["overflow"] = "clip";
      to["overflow"] = "clip";
    }
    const animation = this.play(element, [from, to], { duration: timing.duration, easing: timing.easing });
    this.moves.set(element, animation);
    animation.addEventListener("finish", () => {
      if (this.moves.get(element) === animation) {
        this.moves.delete(element);
      }
    });
  }

  private enter(element: Element, timing: Timing): void {
    const hidden = hiddenKeyframe(transitionEffects(element.getAttribute("data-spar-transition"), true), this.isRightToLeft(element));
    if (hidden === null || timing.duration === 0) {
      return;
    }
    this.play(element, [hidden, {}], {
      duration: timing.duration,
      easing: timing.easing,
    });
  }

  private takeOutOfFlow(element: Element, record: Leaving): void {
    const html = element as HTMLElement;
    if (record.box === null || !html.style) {
      return;
    }
    record.saved = new Map(OUT_OF_FLOW.map((name) => [name, html.style.getPropertyValue(name)]));
    html.style.setProperty("position", "absolute");
    html.style.setProperty("margin", "0");
    html.style.setProperty("pointer-events", "none");
    html.style.setProperty("width", `${record.box.width}px`);
    html.style.setProperty("height", `${record.box.height}px`);
    const container = html.offsetParent ?? element.ownerDocument.documentElement;
    const origin = boxOf(container);
    const left = record.box.x - origin.x - container.clientLeft + container.scrollLeft;
    const top = record.box.y - origin.y - container.clientTop + container.scrollTop;
    html.style.setProperty("left", `${round(left)}px`);
    html.style.setProperty("top", `${round(top)}px`);
  }

  private exit(element: Element, record: Leaving): void {
    record.started = true;
    if (record.box === null) {
      return;
    }
    const timing = this.timing({ duration: null, bounce: null }, element, this.exitTiming.get(element));
    const hidden = hiddenKeyframe(transitionEffects(element.getAttribute("data-spar-transition"), false), this.isRightToLeft(element));
    if (hidden === null || timing.duration === 0) {
      this.queueLeft(record.node);
      return;
    }
    const animation = this.play(element, [{}, hidden], { duration: timing.duration, easing: timing.easing, fill: "forwards" });
    record.animation = animation;
    animation.finished.then(
      () => {
        // A reversed exit finishes too, back where it began; only one that played out has left.
        if (this.leaving.get(element) === record && animation.playbackRate > 0) {
          this.queueLeft(record.node);
        }
      },
      // Cancelled: it came back, or it was removed.
      () => {},
    );
  }

  /** The timing each leaving element was given by the segment it left in. */
  private readonly exitTiming = new WeakMap<Element, Timing>();

  private comeBack(element: Element, timing: Timing | null): void {
    const record = this.leaving.get(element);
    if (!record) {
      return;
    }
    this.leaving.delete(element);
    element.removeAttribute("inert");
    element.removeAttribute("aria-hidden");
    const html = element as HTMLElement;
    html.style?.removeProperty("display");
    // Held where it was, it moves back into its place with its neighbours.
    const box = record.started && record.box ? boxOf(element) : record.box;
    if (record.saved) {
      for (const [name, value] of record.saved) {
        if (value === "") {
          html.style.removeProperty(name);
        } else {
          html.style.setProperty(name, value);
        }
      }
    }
    const animation = record.animation;
    if (animation && timing !== null) {
      // Play the exit backwards, from wherever it got to.
      animation.updatePlaybackRate(-1);
      animation.addEventListener("finish", () => animation.cancel(), { once: true });
    } else {
      animation?.cancel();
    }
    if (box && timing !== null && !this.measured.has(element)) {
      this.measured.set(element, { box, timing, parent: element.parentElement });
    }
  }

  private queueLeft(node: number): void {
    if (this.leftQueue.length === 0) {
      queueMicrotask(() => {
        const nodes = this.leftQueue;
        this.leftQueue = [];
        if (nodes.length > 0) {
          this.host.send(JSON.stringify({ t: "left", nodes }));
        }
      });
    }
    this.leftQueue.push(node);
  }

  private timing(spring: Spring, element: Element, fallback?: Timing): Timing {
    if (spring.duration === null && spring.bounce === null && fallback) {
      return fallback;
    }
    const style = this.window?.getComputedStyle(element.ownerDocument.documentElement);
    const duration = spring.duration ?? seconds(style?.getPropertyValue("--spar-motion-spring-duration"), 0.4);
    const bounce = spring.bounce ?? (Number.parseFloat(style?.getPropertyValue("--spar-motion-spring-bounce") ?? "") || 0);
    return springTiming(duration, bounce);
  }

  private isRightToLeft(element: Element): boolean {
    return this.window?.getComputedStyle(element).direction === "rtl";
  }
}

function boxOf(element: Element): Box {
  const rect = element.getBoundingClientRect?.();
  return rect ? { x: rect.left, y: rect.top, width: rect.width, height: rect.height } : { x: 0, y: 0, width: 0, height: 0 };
}

function isEmpty(box: Box): boolean {
  return box.width === 0 && box.height === 0;
}

function edges(style: CSSStyleDeclaration | undefined): { x: number; y: number } {
  if (!style) {
    return { x: 0, y: 0 };
  }
  const px = (name: string) => Number.parseFloat(style.getPropertyValue(name)) || 0;
  return {
    x: px("padding-left") + px("padding-right") + px("border-left-width") + px("border-right-width"),
    y: px("padding-top") + px("padding-bottom") + px("border-top-width") + px("border-bottom-width"),
  };
}

/** A CSS time token in seconds, such as `0.4s` or `400ms`. */
function seconds(token: string | undefined, fallback: number): number {
  const text = token?.trim() ?? "";
  const value = Number.parseFloat(text);
  if (!Number.isFinite(value)) {
    return fallback;
  }
  return text.endsWith("ms") ? value / 1000 : value;
}

function round(value: number): number {
  return Math.round(value * 100) / 100;
}
