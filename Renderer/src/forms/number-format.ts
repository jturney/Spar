/**
 * Formatting as you type for the Forms plugin's number fields: currency, percent and plain decimal.
 *
 * A field's text is reduced to what the user typed, a `Typed` value: a sign, integer digits, and
 * fraction digits after a decimal separator. That's shown in the locale's format, with grouping,
 * the currency symbol or percent sign, and the user's minus sign; the cursor is put back after
 * the same number of significant characters (digits, the decimal separator and the minus sign)
 * it followed before. Swift sees only the canonical value: plain digits with `.` and `-`, which
 * for a percent is the fraction it stands for (`5.25%` is `0.0525`).
 */

/** What the user has typed into a number field, without its formatting. */
export interface Typed {
  readonly negative: boolean;
  /** Integer digits, without leading zeros; empty when none were typed. */
  readonly integer: string;
  /** Fraction digits, or `null` when no decimal separator was typed. */
  readonly fraction: string | null;
}

export const EMPTY: Typed = { negative: false, integer: "", fraction: null };

/** How a field formats: a currency in a currency code, a percent, or a plain decimal number. */
export interface NumberStyle {
  readonly style: "currency" | "percent" | "decimal";
  /** The ISO 4217 code, for a currency. */
  readonly currency?: string;
  /** A BCP 47 locale. */
  readonly locale: string;
  /** For a percent, how many decimals the percent may have; a currency's own count is used. */
  readonly percentDecimals?: number;
  /** Whether the value may be negative. */
  readonly allowsNegative?: boolean;
  /** For a decimal, how many fraction digits it may have at most. */
  readonly decimals?: number;
  /** For a decimal, how many fraction digits a finished value shows at least. */
  readonly minDecimals?: number;
  /** For a decimal, whether thousands are grouped; on unless `false`. */
  readonly grouping?: boolean;
}

const MINUS_SIGNS = new Set(["-", "−"]);

function isDigit(character: string): boolean {
  return character >= "0" && character <= "9";
}

/** The rules for one field's format. */
export class NumberFormat {
  /** The locale's decimal separator. */
  readonly decimal: string;
  /** How many fraction digits a value may have. */
  readonly maxFraction: number;
  /** How many fraction digits a finished value shows: a currency's minor units. */
  readonly minFraction: number;
  private readonly style: NumberStyle;
  private readonly grouping: Intl.NumberFormat;
  private readonly template: Intl.NumberFormat;

  constructor(style: NumberStyle) {
    this.style = style;
    const locale = Intl.NumberFormat.supportedLocalesOf([style.locale]).length > 0 ? style.locale : "en-US";
    const base = { numberingSystem: "latn" } as const;
    const full = style.style === "currency"
      ? new Intl.NumberFormat(locale, { ...base, style: "currency", currency: style.currency ?? "USD" })
      : new Intl.NumberFormat(locale, { ...base, style: style.style });
    this.decimal = full.formatToParts(1.5).find((part) => part.type === "decimal")?.value ?? ".";
    if (style.style === "currency") {
      this.maxFraction = full.resolvedOptions().maximumFractionDigits ?? 2;
      this.minFraction = this.maxFraction;
    } else if (style.style === "decimal") {
      this.maxFraction = Math.max(0, style.decimals ?? 0);
      this.minFraction = Math.min(Math.max(0, style.minDecimals ?? 0), this.maxFraction);
    } else {
      this.maxFraction = style.percentDecimals ?? 2;
      this.minFraction = 0;
    }
    this.grouping = new Intl.NumberFormat(locale, {
      ...base,
      maximumFractionDigits: 0,
      useGrouping: style.style === "decimal" ? style.grouping !== false : true,
    });
    // The shape of a formatted value, with no fraction: where the symbol, sign and digits go.
    this.template = style.style === "currency"
      ? new Intl.NumberFormat(locale, {
        ...base,
        style: "currency",
        currency: style.currency ?? "USD",
        minimumFractionDigits: 0,
        maximumFractionDigits: 0,
      })
      : new Intl.NumberFormat(locale, { ...base, style: style.style, maximumFractionDigits: 0 });
  }

  /** Whether a character in the formatted text is one the user typed: a digit, decimal or minus. */
  isSignificant(character: string): boolean {
    return isDigit(character) || character === this.decimal || MINUS_SIGNS.has(character);
  }

  /** What the user typed, from a field's text: everything but digits, one decimal and a minus is dropped. */
  parse(text: string): Typed {
    let negative = false;
    let integer = "";
    let fraction: string | null = null;
    for (const character of text) {
      if (isDigit(character)) {
        if (fraction === null) {
          integer += character;
        } else if (fraction.length < this.maxFraction) {
          fraction += character;
        }
      } else if (character === this.decimal && fraction === null && this.maxFraction > 0) {
        fraction = "";
      } else if (MINUS_SIGNS.has(character) && this.style.allowsNegative === true) {
        negative = true;
      }
    }
    integer = integer.replace(/^0+(?=\d)/, "");
    return { negative, integer, fraction };
  }

  /** The formatted text for what was typed. */
  display(typed: Typed): string {
    if (typed.integer === "" && typed.fraction === null) {
      return typed.negative ? this.minusSign() : "";
    }
    const grouped = this.grouping
      .formatToParts(BigInt(typed.integer === "" ? "0" : typed.integer))
      .filter((part) => part.type === "integer" || part.type === "group")
      .map((part) => part.value)
      .join("");
    const unit = this.style.style === "percent" ? 0.01 : 1;
    let text = "";
    for (const part of this.template.formatToParts(typed.negative ? -unit : unit)) {
      if (part.type === "integer") {
        text += grouped + (typed.fraction === null ? "" : this.decimal + typed.fraction);
      } else {
        text += part.value;
      }
    }
    return text;
  }

  /** The value for Swift: digits with `.` and `-`, empty when nothing was typed. */
  canonical(typed: Typed): string {
    if (typed.integer === "" && (typed.fraction === null || typed.fraction === "")) {
      return "";
    }
    const digits = (typed.integer === "" ? "0" : typed.integer) + (typed.fraction ? `.${typed.fraction}` : "");
    const value = this.style.style === "percent" ? shiftDecimal(digits, -2) : digits;
    return typed.negative && /[1-9]/.test(value) ? `-${value}` : value;
  }

  /** What to show for a value Swift set, finished: a currency shows all its minor units. */
  fromCanonical(value: string): Typed {
    const match = /^(-?)(\d*)(?:\.(\d*))?$/.exec(value.trim());
    if (match === null || (match[2] === "" && (match[3] ?? "") === "")) {
      return EMPTY;
    }
    let digits = `${match[2] || "0"}${match[3] ? `.${match[3]}` : ""}`;
    if (this.style.style === "percent") {
      digits = shiftDecimal(digits, 2);
    }
    const [integer = "0", fraction = ""] = digits.split(".");
    return this.finish({
      negative: match[1] === "-" && /[1-9]/.test(digits) && this.style.allowsNegative === true,
      integer: integer.replace(/^0+(?=\d)/, ""),
      fraction: fraction === "" ? null : fraction.slice(0, this.maxFraction),
    });
  }

  /**
   * A value as it shows once the user is done with the field: a currency with all its minor
   * units, a decimal with at least its minimum digits, a percent without trailing zeros.
   */
  finish(typed: Typed): Typed {
    if (typed.integer === "" && typed.fraction === null) {
      return EMPTY;
    }
    const integer = typed.integer === "" ? "0" : typed.integer;
    const fraction = (typed.fraction ?? "").replace(/0+$/, "").padEnd(this.minFraction, "0");
    return { ...typed, integer, fraction: fraction === "" ? null : fraction };
  }

  /**
   * Reformats a field after an edit: its new text and the cursor's place in it, kept after the
   * same significant characters it followed.
   */
  reformat(text: string, caret: number): { typed: Typed; text: string; caret: number } {
    const typed = this.parse(text);
    const formatted = this.display(typed);
    const before = this.display(this.parse(text.slice(0, caret)));
    const count = [...before].filter((character) => this.isSignificant(character)).length;
    return { typed, text: formatted, caret: this.caretAfter(formatted, count) };
  }

  /** The index just after the `count`-th significant character, or before the first when 0. */
  caretAfter(text: string, count: number): number {
    const characters = [...text];
    let seen = 0;
    let index = 0;
    for (const character of characters) {
      if (this.isSignificant(character)) {
        if (seen === count) {
          return index;
        }
        seen += 1;
      }
      index += character.length;
      if (seen === count && count > 0) {
        return index;
      }
    }
    return text.length;
  }

  private minusSign(): string {
    return this.template.formatToParts(-1).find((part) => part.type === "minusSign")?.value ?? "-";
  }
}

/** Moves a plain decimal's point `places` to the right (negative: to the left), exactly. */
export function shiftDecimal(value: string, places: number): string {
  const [integer = "0", fraction = ""] = value.split(".");
  let digits = integer + fraction;
  let point = integer.length + places;
  if (point < 0) {
    digits = "0".repeat(-point) + digits;
    point = 0;
  }
  if (point > digits.length) {
    digits += "0".repeat(point - digits.length);
  }
  const whole = digits.slice(0, point).replace(/^0+(?=\d)/, "") || "0";
  const rest = digits.slice(point).replace(/0+$/, "");
  return rest === "" ? whole : `${whole}.${rest}`;
}

/** The sum of two plain decimals, exactly: `1.1` and `2.25` make `3.35`. */
export function addDecimals(left: string, right: string): string {
  const [leftInteger = "0", leftFraction = ""] = left.replace("-", "").split(".");
  const [rightInteger = "0", rightFraction = ""] = right.replace("-", "").split(".");
  const places = Math.max(leftFraction.length, rightFraction.length);
  const scaled = (negative: boolean, integer: string, fraction: string): bigint => {
    const magnitude = BigInt((integer || "0") + fraction.padEnd(places, "0"));
    return negative ? -magnitude : magnitude;
  };
  const sum = scaled(left.startsWith("-"), leftInteger, leftFraction) +
    scaled(right.startsWith("-"), rightInteger, rightFraction);
  const negative = sum < 0n;
  const digits = (negative ? -sum : sum).toString().padStart(places + 1, "0");
  const integer = digits.slice(0, digits.length - places);
  const fraction = digits.slice(digits.length - places).replace(/0+$/, "");
  const text = fraction === "" ? integer : `${integer}.${fraction}`;
  return negative ? `-${text}` : text;
}
