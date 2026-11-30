// src/forms/number-format.ts
var EMPTY = { negative: false, integer: "", fraction: null };
var MINUS_SIGNS = /* @__PURE__ */ new Set(["-", "\u2212"]);
function isDigit(character) {
  return character >= "0" && character <= "9";
}
var NumberFormat = class {
  /** The locale's decimal separator. */
  decimal;
  /** How many fraction digits a value may have. */
  maxFraction;
  /** How many fraction digits a finished value shows: a currency's minor units. */
  minFraction;
  style;
  grouping;
  template;
  constructor(style) {
    this.style = style;
    const locale = Intl.NumberFormat.supportedLocalesOf([style.locale]).length > 0 ? style.locale : "en-US";
    const base = { numberingSystem: "latn" };
    const full = style.style === "currency" ? new Intl.NumberFormat(locale, { ...base, style: "currency", currency: style.currency ?? "USD" }) : new Intl.NumberFormat(locale, { ...base, style: style.style });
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
      useGrouping: style.style === "decimal" ? style.grouping !== false : true
    });
    this.template = style.style === "currency" ? new Intl.NumberFormat(locale, {
      ...base,
      style: "currency",
      currency: style.currency ?? "USD",
      minimumFractionDigits: 0,
      maximumFractionDigits: 0
    }) : new Intl.NumberFormat(locale, { ...base, style: style.style, maximumFractionDigits: 0 });
  }
  /** Whether a character in the formatted text is one the user typed: a digit, decimal or minus. */
  isSignificant(character) {
    return isDigit(character) || character === this.decimal || MINUS_SIGNS.has(character);
  }
  /** What the user typed, from a field's text: everything but digits, one decimal and a minus is dropped. */
  parse(text) {
    let negative = false;
    let integer = "";
    let fraction = null;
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
  display(typed) {
    if (typed.integer === "" && typed.fraction === null) {
      return typed.negative ? this.minusSign() : "";
    }
    const grouped = this.grouping.formatToParts(BigInt(typed.integer === "" ? "0" : typed.integer)).filter((part) => part.type === "integer" || part.type === "group").map((part) => part.value).join("");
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
  canonical(typed) {
    if (typed.integer === "" && (typed.fraction === null || typed.fraction === "")) {
      return "";
    }
    const digits = (typed.integer === "" ? "0" : typed.integer) + (typed.fraction ? `.${typed.fraction}` : "");
    const value = this.style.style === "percent" ? shiftDecimal(digits, -2) : digits;
    return typed.negative && /[1-9]/.test(value) ? `-${value}` : value;
  }
  /** What to show for a value Swift set, finished: a currency shows all its minor units. */
  fromCanonical(value) {
    const match = /^(-?)(\d*)(?:\.(\d*))?$/.exec(value.trim());
    if (match === null || match[2] === "" && (match[3] ?? "") === "") {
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
      fraction: fraction === "" ? null : fraction.slice(0, this.maxFraction)
    });
  }
  /**
   * A value as it shows once the user is done with the field: a currency with all its minor
   * units, a decimal with at least its minimum digits, a percent without trailing zeros.
   */
  finish(typed) {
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
  reformat(text, caret) {
    const typed = this.parse(text);
    const formatted = this.display(typed);
    const before = this.display(this.parse(text.slice(0, caret)));
    const count = [...before].filter((character) => this.isSignificant(character)).length;
    return { typed, text: formatted, caret: this.caretAfter(formatted, count) };
  }
  /** The index just after the `count`-th significant character, or before the first when 0. */
  caretAfter(text, count) {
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
  minusSign() {
    return this.template.formatToParts(-1).find((part) => part.type === "minusSign")?.value ?? "-";
  }
};
function shiftDecimal(value, places) {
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
function addDecimals(left, right) {
  const [leftInteger = "0", leftFraction = ""] = left.replace("-", "").split(".");
  const [rightInteger = "0", rightFraction = ""] = right.replace("-", "").split(".");
  const places = Math.max(leftFraction.length, rightFraction.length);
  const scaled = (negative2, integer2, fraction2) => {
    const magnitude = BigInt((integer2 || "0") + fraction2.padEnd(places, "0"));
    return negative2 ? -magnitude : magnitude;
  };
  const sum = scaled(left.startsWith("-"), leftInteger, leftFraction) + scaled(right.startsWith("-"), rightInteger, rightFraction);
  const negative = sum < 0n;
  const digits = (negative ? -sum : sum).toString().padStart(places + 1, "0");
  const integer = digits.slice(0, digits.length - places);
  const fraction = digits.slice(digits.length - places).replace(/0+$/, "");
  const text = fraction === "" ? integer : `${integer}.${fraction}`;
  return negative ? `-${text}` : text;
}

// src/locale.ts
function localeOf(element) {
  return element.getAttribute("locale") ?? element.ownerDocument.documentElement.getAttribute("data-spar-locale") ?? element.ownerDocument.defaultView?.navigator.language ?? "en-US";
}

// src/plugin.ts
var SparElement = class extends HTMLElement {
  /** Re-sets properties assigned before the element was defined, so the class's setters see them. */
  adoptProperties(...names) {
    for (const name of names) {
      if (Object.hasOwn(this, name)) {
        const value = this[name];
        delete this[name];
        this[name] = value;
      }
    }
  }
};

// src/plugins/forms.ts
var nextID = 1;
var Field = class extends SparElement {
  static observedAttributes = ["label", "message"];
  input;
  labelElement;
  messageElement;
  constructor() {
    super();
    const id = `spar-field-${nextID++}`;
    this.labelElement = this.ownerDocument.createElement("label");
    this.labelElement.className = "spar-field-label";
    this.labelElement.htmlFor = id;
    this.input = this.ownerDocument.createElement("input");
    this.input.id = id;
    this.input.className = "spar-textfield spar-field-input";
    this.messageElement = this.ownerDocument.createElement("span");
    this.messageElement.id = `${id}-message`;
    this.messageElement.className = "spar-field-message";
  }
  connectedCallback() {
    if (this.input.parentNode === null) {
      this.append(this.labelElement, this.input, this.messageElement);
    }
    this.adoptProperties("value");
    this.update();
  }
  attributeChangedCallback() {
    this.update();
  }
  update() {
    this.labelElement.textContent = this.getAttribute("label") ?? "";
    const message = this.getAttribute("message");
    this.messageElement.textContent = message ?? "";
    if (message === null) {
      this.input.removeAttribute("aria-invalid");
      this.input.removeAttribute("aria-describedby");
    } else {
      this.input.setAttribute("aria-invalid", "true");
      this.input.setAttribute("aria-describedby", this.messageElement.id);
    }
  }
};
var NumberField = class extends Field {
  static observedAttributes = [
    ...Field.observedAttributes,
    "format",
    "currency",
    "locale",
    "decimals",
    "negative",
    "min-decimals",
    "grouping",
    "step"
  ];
  format;
  typed = EMPTY;
  /** The value Swift last set, kept until the format is known. */
  pending;
  constructor() {
    super();
    this.input.inputMode = "decimal";
    this.input.autocomplete = "off";
    this.input.addEventListener("beforeinput", (event) => this.deleteAcrossFormatting(event));
    this.input.addEventListener("keydown", (event) => this.stepWithArrows(event));
    this.input.addEventListener("input", () => this.reformat());
    this.input.addEventListener("blur", () => this.show(this.numberFormat().finish(this.typed)));
  }
  get value() {
    return this.format === void 0 ? this.pending ?? "" : this.format.canonical(this.typed);
  }
  set value(value) {
    if (!this.isConnected || this.format === void 0) {
      this.pending = value;
      return;
    }
    this.show(this.format.fromCanonical(String(value ?? "")));
  }
  attributeChangedCallback(name) {
    if (name !== "label" && name !== "message" && name !== "step") {
      const value = this.format === void 0 ? this.pending ?? "" : this.value;
      this.format = void 0;
      this.pending = value;
    }
    super.attributeChangedCallback();
  }
  update() {
    super.update();
    if (this.format === void 0 && this.isConnected) {
      const value = this.pending ?? "";
      this.pending = void 0;
      this.format = this.numberFormat();
      this.show(this.format.fromCanonical(value));
    }
  }
  numberFormat() {
    if (this.format === void 0) {
      const kind = this.getAttribute("format");
      const style = kind === "percent" || kind === "decimal" ? kind : "currency";
      const decimals = Number(this.getAttribute("decimals") ?? (style === "decimal" ? "0" : "2"));
      this.format = new NumberFormat({
        style,
        currency: this.getAttribute("currency") ?? "USD",
        locale: localeOf(this),
        percentDecimals: decimals,
        decimals,
        minDecimals: Number(this.getAttribute("min-decimals") ?? "0"),
        grouping: this.getAttribute("grouping") !== "false",
        allowsNegative: this.hasAttribute("negative")
      });
      this.input.inputMode = style === "decimal" && this.format.maxFraction === 0 ? "numeric" : "decimal";
    }
    return this.format;
  }
  /** Up and Down add and subtract the field's `step`, exactly, when it has one. */
  stepWithArrows(event) {
    const step = this.getAttribute("step");
    const up = event.key === "ArrowUp";
    if (step === null || !up && event.key !== "ArrowDown" || event.altKey || event.ctrlKey || event.metaKey) {
      return;
    }
    event.preventDefault();
    const format = this.numberFormat();
    const current = format.canonical(this.typed);
    let next = addDecimals(current === "" ? "0" : current, up ? step : "-" + step.replace(/^-/, ""));
    if (next.startsWith("-") && !this.hasAttribute("negative")) {
      next = "0";
    }
    this.show(format.fromCanonical(next));
    this.input.setSelectionRange(this.input.value.length, this.input.value.length);
    this.input.dispatchEvent(new Event("input", { bubbles: true }));
  }
  show(typed) {
    this.typed = typed;
    const text = this.numberFormat().display(typed);
    if (this.input.value !== text) {
      this.input.value = text;
    }
  }
  reformat() {
    const format = this.numberFormat();
    const caret = this.input.selectionStart ?? this.input.value.length;
    const next = format.reformat(this.input.value, caret);
    this.typed = next.typed;
    if (this.input.value !== next.text) {
      this.input.value = next.text;
    }
    this.input.setSelectionRange(next.caret, next.caret);
  }
  /**
   * Backspace or Delete next to a grouping separator or symbol deletes the nearest digit in
   * that direction, since deleting the separator alone would change nothing.
   */
  deleteAcrossFormatting(event) {
    const backward = event.inputType === "deleteContentBackward";
    if (!backward && event.inputType !== "deleteContentForward") {
      return;
    }
    const start = this.input.selectionStart;
    if (start === null || start !== this.input.selectionEnd) {
      return;
    }
    const format = this.numberFormat();
    const text = this.input.value;
    const next = backward ? start - 1 : start;
    if (next < 0 || next >= text.length || format.isSignificant(text.charAt(next))) {
      return;
    }
    event.preventDefault();
    let index = next;
    while (index >= 0 && index < text.length && !format.isSignificant(text.charAt(index))) {
      index += backward ? -1 : 1;
    }
    if (index < 0 || index >= text.length) {
      return;
    }
    this.input.value = text.slice(0, index) + text.slice(index + 1);
    this.input.setSelectionRange(index, index);
    this.input.dispatchEvent(new Event("input", { bubbles: true }));
  }
};
var DateField = class extends Field {
  constructor() {
    super();
    this.input.type = "date";
  }
  get value() {
    return this.input.value;
  }
  set value(value) {
    const date = String(value ?? "");
    if (this.input.value !== date) {
      this.input.value = date;
    }
  }
};
customElements.define("spar-forms-number", NumberField);
customElements.define("spar-forms-date", DateField);
