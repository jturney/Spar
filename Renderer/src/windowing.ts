/**
 * Windowing: the arithmetic of a scroller that holds only the rows in view, shared by the
 * datagrid and by lists whose rows are all one height.
 *
 * Every row is one height, so the page knows where each is without measuring. Swift renders a
 * range of rows, `first` up to `end`, of `count`, and the page works out which rows are in view
 * from the scroll position and asks for a new range, with a margin of a screen on each side,
 * before the view reaches the edge of what is rendered. The rows' group is offset by the rows
 * not rendered above it and is the height of all of them, so the scroll bar is right.
 */

/** The rows Swift has rendered: from `first` up to `end`, of `count` rows in all. */
export interface Rendered {
  readonly first: number;
  readonly end: number;
  readonly count: number;
}

/** A range of rows, by index from 0: from `first` up to, not including, `end`. */
export interface RowRange {
  readonly first: number;
  readonly end: number;
}

/**
 * The rows in view, from the scroll position. `headerHeight` is the height of a header that
 * stays above the rows, which the rows do not use.
 */
export function visibleRows(
  scrollTop: number,
  viewportHeight: number,
  rowHeight: number,
  headerHeight = 0,
): RowRange {
  const first = Math.floor(scrollTop / rowHeight);
  const end = Math.ceil((scrollTop + viewportHeight - headerHeight) / rowHeight);
  return { first, end: Math.max(first + 1, end) };
}

/**
 * The range to ask Swift for, or `undefined` when the rows rendered are enough. A request is
 * due when the rows in view come within half a margin of the edge of the rows rendered, or past
 * it, or when far more rows are rendered than the view and its margins need, as before the
 * first report. The margin is a screen of rows, at least ten, on each side.
 *
 * @param lastReported The range last asked for, which is not asked for again.
 */
export function nextRange(visible: RowRange, rendered: Rendered, lastReported: string): RowRange | undefined {
  const { first, end, count } = rendered;
  const margin = Math.max(10, visible.end - visible.first);
  const wanted = {
    first: Math.max(0, visible.first - margin),
    end: Math.min(count, visible.end + margin),
  };
  const nearTop = first > 0 && visible.first < first + margin / 2;
  const nearBottom = end < count && visible.end > end - margin / 2;
  const outside = first > Math.min(visible.first, Math.max(0, count - 1)) || end < Math.min(visible.end, count);
  const tooMany = end - first > wanted.end - wanted.first + margin;
  if (!nearTop && !nearBottom && !outside && !tooMany) {
    return undefined;
  }
  if (rangeKey(wanted) === lastReported || (wanted.first === first && wanted.end === end)) {
    return undefined;
  }
  return wanted;
}

/** A range as the page sends it: `first,end`. */
export function rangeKey(range: RowRange): string {
  return `${range.first},${range.end}`;
}

/**
 * The scroll position that brings a row fully into view, or the current one when it already is.
 *
 * @param top The row's top, from the top of the rows.
 * @param viewportHeight The height the rows have to show in.
 */
export function revealScrollTop(top: number, rowHeight: number, scrollTop: number, viewportHeight: number): number {
  if (top < scrollTop) {
    return top;
  }
  if (top + rowHeight > scrollTop + viewportHeight) {
    return top + rowHeight - viewportHeight;
  }
  return scrollTop;
}
