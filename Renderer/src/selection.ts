/**
 * The selection gestures lists and grids share: which mode a click or a key asks for, how the
 * request goes to Swift, and the Shift-click that must not select the text between two rows.
 *
 * A row asks for a selection with a `spar-select` event on itself whose `detail` is the mode;
 * Swift owns the selection and answers with `aria-selected`, so the page never guesses one. A
 * row with no `aria-selected` takes part in no selection and sends nothing.
 *
 * - `replace`: select only this row.
 * - `toggle`: add the row to the selection, or take it out.
 * - `extend`: select the rows from the last one selected to this one.
 * - `all`: select every row; only a list that selects several rows sends it.
 */

/** What a request to select a row asks Swift to do. */
export type SelectMode = "replace" | "toggle" | "extend" | "all";

/** The modifier keys of a pointer or key event. */
export interface Modifiers {
  readonly metaKey: boolean;
  readonly ctrlKey: boolean;
  readonly shiftKey: boolean;
}

/**
 * The mode of a click on a row: with several rows selectable, Command or Control toggles and
 * Shift extends; with one, a click always replaces.
 */
export function clickMode(event: Modifiers, multiple: boolean): SelectMode {
  if (!multiple) {
    return "replace";
  }
  return event.metaKey || event.ctrlKey ? "toggle" : event.shiftKey ? "extend" : "replace";
}

/**
 * The mode of moving the focus to another row with the keyboard: with one row selectable the
 * move selects it; with several, only a move holding Shift selects, extending from the last row,
 * and a plain move just moves the focus.
 */
export function moveMode(shift: boolean, multiple: boolean): SelectMode | undefined {
  return multiple ? (shift ? "extend" : undefined) : "replace";
}

/** The mode of Space on the focused row. */
export function spaceMode(multiple: boolean): SelectMode {
  return multiple ? "toggle" : "replace";
}

/** Asks Swift to select a row, if the row takes part in a selection. */
export function requestSelect(row: Element, mode: SelectMode): void {
  if (row.hasAttribute("aria-selected")) {
    row.dispatchEvent(new CustomEvent("spar-select", { detail: mode }));
  }
}

/**
 * Keeps a Shift press from selecting the text between two rows, and gives the row the focus the
 * press would have given it.
 */
export function holdTextSelection(event: MouseEvent, row: HTMLElement | null | undefined): void {
  if (event.shiftKey) {
    event.preventDefault();
    row?.focus({ preventScroll: true });
  }
}
