/**
 * Builds the event messages the renderer sends to Swift. See "Event messages" in
 * `docs/protocol.md` for the fields each event kind carries.
 */

/** The modifier keys, in the order they appear in `mods`. */
const MODIFIERS = [
  ["alt", "altKey"],
  ["ctrl", "ctrlKey"],
  ["meta", "metaKey"],
  ["shift", "shiftKey"],
] as const;

/** Per-node state an input's events need. */
export interface InputState {
  /** The number of `input` events reported for this node, which is the latest `seq`. */
  reportedSeq: number;
}

/** Builds the JSON event message for a DOM event a handler listens to. */
export function eventMessage(
  handler: number,
  kind: string,
  event: Event,
  element: Element,
  state: InputState,
): string {
  switch (kind) {
    case "input":
      state.reportedSeq += 1;
      return JSON.stringify({ t: "event", h: handler, kind, value: valueOf(element), seq: state.reportedSeq });
    case "change":
      return JSON.stringify({ t: "event", h: handler, kind, value: valueOf(element), seq: state.reportedSeq });
    case "keydown":
    case "keyup": {
      const keyboard = event as KeyboardEvent;
      const mods = MODIFIERS.filter(([, property]) => keyboard[property]).map(([name]) => name);
      return JSON.stringify({ t: "event", h: handler, kind, key: keyboard.key, mods });
    }
    case "spar-drop": {
      // Where the drop landed, from the destination's top-left corner.
      const detail = (event as Partial<CustomEvent>).detail as { x?: unknown; y?: unknown } | undefined;
      const x = typeof detail?.x === "number" && Number.isFinite(detail.x) ? detail.x : 0;
      const y = typeof detail?.y === "number" && Number.isFinite(detail.y) ? detail.y : 0;
      return JSON.stringify({ t: "event", h: handler, kind, x, y });
    }
    case "popstate": {
      const state = (event as PopStateEvent).state as { spar?: unknown } | null;
      // An entry Swift didn't make, such as one for an address typed into the bar, sends the
      // location's fragment instead, so Swift can show the path it holds.
      const index = typeof state?.spar === "number" ? String(state.spar) : element.ownerDocument.defaultView?.location.hash ?? "";
      return JSON.stringify({ t: "event", h: handler, kind, value: index });
    }
    default: {
      // A custom event, such as an extension slot's status or a plugin element's own event,
      // carries its value as a string `detail`.
      const detail = (event as Partial<CustomEvent>).detail;
      return typeof detail === "string"
        ? JSON.stringify({ t: "event", h: handler, kind, value: detail })
        : JSON.stringify({ t: "event", h: handler, kind });
    }
  }
}

function valueOf(element: Element): string {
  const value = (element as Partial<HTMLInputElement>).value;
  return typeof value === "string" ? value : "";
}
