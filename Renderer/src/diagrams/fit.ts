/**
 * How wide a diagram is drawn: its natural width, scaled down to fit the column when it is wider,
 * but never below this share of its natural width. A diagram that would need a smaller scale is
 * drawn at this share and scrolls sideways inside its own box, so its text stays readable.
 */
export const MINIMUM_SCALE = 0.75;

/**
 * The width to draw a diagram at, in CSS pixels.
 *
 * @param natural The diagram's own width, from its viewBox.
 * @param column The width the column offers. A column that isn't known yet (zero) leaves the diagram at its natural width.
 */
export function fittedWidth(natural: number, column: number): number {
  if (!(natural > 0) || !(column > 0)) {
    return natural;
  }
  return Math.max(Math.min(natural, column), natural * MINIMUM_SCALE);
}
