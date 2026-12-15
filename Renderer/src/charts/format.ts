/**
 * How a chart writes its values and its x positions, in the user's locale.
 */
import { isLog, type ChartSpec, type ValueFormat } from "./geometry.ts";

/** Which axis a format is for: the value axis, `y`, or the x axis. */
export type AxisName = "x" | "y";

/** The format an axis is written in: the y axis's is the chart's `format`, the x axis's its `xFormat`, if the app set one. */
export function formatOf(spec: ChartSpec, axis: AxisName): ValueFormat | undefined {
  return axis === "x" ? spec.xFormat : spec.format;
}

/** Whether a number is written in scientific notation under `.number`: nonzero and below 1e-3 in magnitude, or at least 1e6. */
export function needsScientific(value: number): boolean {
  const magnitude = Math.abs(value);
  return Number.isFinite(value) && magnitude !== 0 && (magnitude < 1e-3 || magnitude >= 1e6);
}

const SUPERSCRIPT: Record<string, string> = { "-": "⁻", "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹" };

/** A number as a mantissa, in the locale, and a superscript power of ten: `2×10⁻⁵`. Zero is `0`. */
export function scientificFormatter(locale: string): (value: string | number) => string {
  const mantissa = new Intl.NumberFormat(locale, { numberingSystem: "latn", maximumSignificantDigits: 6 });
  const zero = new Intl.NumberFormat(locale, { numberingSystem: "latn" });
  return (input) => {
    const value = Number(input);
    if (value === 0 || !Number.isFinite(value)) {
      return zero.format(Number.isFinite(value) ? 0 : value);
    }
    const [digits, power] = value.toExponential().split("e") as [string, string];
    let [lead, exponent] = [Number(digits), Number(power)];
    // Rounding the mantissa to its digits can carry it to 10.
    if (Math.abs(Number(lead.toPrecision(6))) >= 10) {
      lead = Math.sign(lead);
      exponent += 1;
    }
    return `${mantissa.format(lead)}×10${[...String(exponent)].map((character) => SUPERSCRIPT[character] ?? character).join("")}`;
  };
}

/** Formats a log axis's tick on its own: plainly, or as a bare power of ten, or as a mantissa and a power. */
function logTickFormatter(locale: string): (value: number) => string {
  const scientific = scientificFormatter(locale);
  const plain = new Intl.NumberFormat(locale, { numberingSystem: "latn", maximumFractionDigits: 20 });
  return (value) => {
    if (!needsScientific(value)) {
      return plain.format(value);
    }
    const text = scientific(value);
    const [lead, power] = text.split("×10") as [string, string];
    return lead === "1" ? `10${power}` : text;
  };
}

/** The most fraction digits a currency may be given. */
export const MAX_FRACTION_DIGITS = 10;

const warned = new Set<string>();

/** Warns once about a spec's mistake, in the console, as development feedback. */
export function warnOnce(message: string): void {
  if (!warned.has(message)) {
    warned.add(message);
    console.warn(`[Spar] warning: ${message}`);
  }
}

/**
 * The fraction digits a currency is set to show, or `undefined` for the currency's own. A value
 * that isn't a whole number from 0 to 10 is warned about and ignored.
 */
export function currencyFractionDigits(spec: ChartSpec, axis: AxisName = "y"): number | undefined {
  const format = formatOf(spec, axis);
  const digits = format?.fractionDigits;
  if (format?.style !== "currency" || digits === undefined || digits === null) {
    return undefined;
  }
  if (!Number.isInteger(digits) || digits < 0 || digits > MAX_FRACTION_DIGITS) {
    warnOnce(`a chart's currency fractionDigits is ${String(digits)}, not a whole number from 0 to ${MAX_FRACTION_DIGITS}; using the currency's own`);
    return undefined;
  }
  return digits;
}

/** Formats a value, given as exact decimal text or a number, the chart's way. */
export function valueFormatter(spec: ChartSpec, locale: string, axis: AxisName = "y"): (value: string | number) => string {
  const style = formatOf(spec, axis)?.style ?? "number";
  const digits = currencyFractionDigits(spec, axis);
  const scientific = scientificFormatter(locale);
  const format = new Intl.NumberFormat(locale, {
    numberingSystem: "latn",
    ...(style === "currency"
      ? {
          style: "currency",
          currency: formatOf(spec, axis)?.currency ?? "USD",
          ...(digits === undefined ? {} : { minimumFractionDigits: digits, maximumFractionDigits: digits }),
        }
      : style === "percent"
        ? { style: "percent", maximumFractionDigits: 2 }
        : { maximumFractionDigits: 6 }),
  });
  // Intl formats decimal text exactly, so an amount isn't rounded through a binary float.
  // Plain numbers too small or large for it are written as a mantissa and a power of ten.
  return (value) => (style === "scientific" || (style === "number" && needsScientific(Number(value))) ? scientific(value) : format.format(value as unknown as number));
}

/**
 * Formats axis ticks: as values are, without decimals the ticks don't need. The ticks of an axis
 * share a style: if a plain number's tick needs scientific notation, every tick of the axis uses it.
 * A log y axis is the exception: its ticks are 1, 2 or 5 times a power of ten, so each is written on
 * its own, plainly if it can be, else as a bare power of ten (`10⁻⁴`) or as a mantissa (`2×10⁻⁵`).
 */
export function tickFormatter(spec: ChartSpec, locale: string, ticks: readonly number[], axis: AxisName = "y"): (value: number) => string {
  const style = formatOf(spec, axis)?.style ?? "number";
  if (style === "number" && axis === "y" && isLog(spec)) {
    return logTickFormatter(locale);
  }
  if (style === "scientific" || (style === "number" && ticks.some(needsScientific))) {
    return scientificFormatter(locale);
  }
  let step = Infinity;
  for (let index = 1; index < ticks.length; index += 1) {
    const gap = Math.abs((ticks[index] ?? 0) - (ticks[index - 1] ?? 0));
    if (gap > 0 && gap < step) step = gap;
  }
  if (!Number.isFinite(step)) step = 1;
  const scaled = style === "percent" ? step * 100 : step;
  const decimals = scaled >= 1 || scaled === 0 ? 0 : Math.min(6, Math.ceil(-Math.log10(scaled)));
  const digits = currencyFractionDigits(spec, axis);
  const format = new Intl.NumberFormat(locale, {
    numberingSystem: "latn",
    minimumFractionDigits: 0,
    // A currency set to show some digits never shows more on its axis, however fine the ticks.
    maximumFractionDigits: digits ?? decimals,
    ...(style === "currency"
      ? { style: "currency", currency: formatOf(spec, axis)?.currency ?? "USD" }
      : style === "percent"
        ? { style: "percent" }
        : {}),
  });
  return (value) => format.format(value);
}

/** The time units date ticks step by. */
type Unit = "day" | "month" | "year";

/**
 * Ticks for dates from `low` to `high`, in milliseconds: at the starts of whole days, months or
 * years in the user's time zone, since a date is an instant the user reads in their own.
 */
export function dateTicks(low: number, high: number, count = 5): { ticks: number[]; unit: Unit } {
  const day = 86_400_000;
  const span = Math.max(high - low, day);
  if (span <= day * 62) {
    const step = Math.max(1, Math.ceil(span / day / count));
    const start = new Date(low);
    const ticks: number[] = [];
    for (let offset = 0; ; offset += step) {
      const time = new Date(start.getFullYear(), start.getMonth(), start.getDate() + offset).getTime();
      if (time > high) break;
      if (time >= low) ticks.push(time);
    }
    return { ticks, unit: "day" };
  }
  const months = span / (day * 30.44);
  const useYears = months > count * 12;
  const step = useYears
    ? Math.max(1, Math.ceil(months / 12 / count))
    : [1, 2, 3, 6, 12].find((each) => months / each <= count) ?? 12;
  const first = new Date(low);
  let year = first.getFullYear();
  let month = useYears ? 0 : first.getMonth();
  const ticks: number[] = [];
  for (;;) {
    const time = new Date(year, month, 1).getTime();
    if (time > high) break;
    if (time >= low) ticks.push(time);
    if (useYears) {
      year += step;
    } else {
      month += step;
      year += Math.floor(month / 12);
      month %= 12;
    }
  }
  return { ticks, unit: useYears ? "year" : "month" };
}

/** Formats x positions: categories as they are, numbers in the locale, dates by their unit. */
export function xFormatter(spec: ChartSpec, locale: string, unit: Unit = "day"): (value: string | number) => string {
  if (spec.x.kind === "category") {
    return (value) => String(value);
  }
  if (spec.x.kind === "number" && spec.xFormat !== undefined) {
    return valueFormatter(spec, locale, "x");
  }
  if (spec.x.kind === "number") {
    // Grouping only from five digits, so years read 2026, not 2,026.
    const format = new Intl.NumberFormat(locale, {
      numberingSystem: "latn",
      maximumFractionDigits: 6,
      useGrouping: "min2",
      // TypeScript's library predates the string values of `useGrouping`.
    } as unknown as Intl.NumberFormatOptions);
    return (value) => format.format(Number(value));
  }
  const options: Intl.DateTimeFormatOptions = unit === "year"
    ? { year: "numeric" }
    : unit === "month"
      ? { year: "numeric", month: "short" }
      : { month: "short", day: "numeric" };
  const format = new Intl.DateTimeFormat(locale, options);
  return (value) => format.format(new Date(Number(value)));
}

/**
 * Formats the labels of a numeric x axis's ticks: as the axis's format writes them, with one style
 * for all of them, or as plain numbers when the app set no format.
 */
export function xTickFormatter(spec: ChartSpec, locale: string, positions: readonly (string | number)[], unit: Unit = "day"): (value: string | number) => string {
  if (spec.x.kind === "number" && spec.xFormat !== undefined) {
    const ticks = tickFormatter(spec, locale, positions.map(Number), "x");
    return (value) => ticks(Number(value));
  }
  return xFormatter(spec, locale, unit);
}
