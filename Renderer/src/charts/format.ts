/**
 * How a chart writes its values and its x positions, in the user's locale.
 */
import type { ChartSpec } from "./geometry.ts";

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
export function currencyFractionDigits(spec: ChartSpec): number | undefined {
  const digits = spec.format?.fractionDigits;
  if (spec.format?.style !== "currency" || digits === undefined || digits === null) {
    return undefined;
  }
  if (!Number.isInteger(digits) || digits < 0 || digits > MAX_FRACTION_DIGITS) {
    warnOnce(`a chart's currency fractionDigits is ${String(digits)}, not a whole number from 0 to ${MAX_FRACTION_DIGITS}; using the currency's own`);
    return undefined;
  }
  return digits;
}

/** Formats a value, given as exact decimal text or a number, the chart's way. */
export function valueFormatter(spec: ChartSpec, locale: string): (value: string | number) => string {
  const style = spec.format?.style ?? "number";
  const digits = currencyFractionDigits(spec);
  const format = new Intl.NumberFormat(locale, {
    numberingSystem: "latn",
    ...(style === "currency"
      ? {
          style: "currency",
          currency: spec.format?.currency ?? "USD",
          ...(digits === undefined ? {} : { minimumFractionDigits: digits, maximumFractionDigits: digits }),
        }
      : style === "percent"
        ? { style: "percent", maximumFractionDigits: 2 }
        : { maximumFractionDigits: 6 }),
  });
  // Intl formats decimal text exactly, so an amount isn't rounded through a binary float.
  return (value) => format.format(value as unknown as number);
}

/** Formats axis ticks: as values are, without decimals the ticks don't need. */
export function tickFormatter(spec: ChartSpec, locale: string, ticks: readonly number[]): (value: number) => string {
  const step = ticks.length > 1 ? Math.abs((ticks[1] ?? 0) - (ticks[0] ?? 0)) : 1;
  const style = spec.format?.style ?? "number";
  const scaled = style === "percent" ? step * 100 : step;
  const decimals = scaled >= 1 || scaled === 0 ? 0 : Math.min(6, Math.ceil(-Math.log10(scaled)));
  const digits = currencyFractionDigits(spec);
  const format = new Intl.NumberFormat(locale, {
    numberingSystem: "latn",
    minimumFractionDigits: 0,
    // A currency set to show some digits never shows more on its axis, however fine the ticks.
    maximumFractionDigits: digits ?? decimals,
    ...(style === "currency"
      ? { style: "currency", currency: spec.format?.currency ?? "USD" }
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
