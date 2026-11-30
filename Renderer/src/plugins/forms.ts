/**
 * The Forms plugin's renderer: currency, percent, number and date fields.
 *
 * Each field is a label, an input and a message, built inside the plugin element, with the
 * message tied to the input for assistive technology. Number fields format as the user types,
 * here in the page, so the cursor never waits on Swift; the element's `value` is the canonical
 * value Swift parses, and Swift sets it only when the app changes the value. `docs/forms.md`
 * describes the fields.
 */
import { addDecimals, EMPTY, NumberFormat, type Typed } from "../forms/number-format.ts";
import { localeOf } from "../locale.ts";
import { SparElement } from "../plugin.ts";

let nextID = 1;

/** A label, an input and a message, with the message describing the input when there is one. */
abstract class Field extends SparElement {
  static readonly observedAttributes = ["label", "message"];
  protected readonly input: HTMLInputElement;
  private readonly labelElement: HTMLLabelElement;
  private readonly messageElement: HTMLSpanElement;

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
    // Always there, empty when there's no message, so a message appearing moves nothing.
    this.messageElement.className = "spar-field-message";
  }

  connectedCallback(): void {
    if (this.input.parentNode === null) {
      this.append(this.labelElement, this.input, this.messageElement);
    }
    this.adoptProperties("value");
    this.update();
  }

  attributeChangedCallback(): void {
    this.update();
  }

  /** The canonical value: what Swift parses. */
  abstract get value(): string;
  abstract set value(value: string);

  protected update(): void {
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
}

/**
 * A currency, percent or number field (`forms/number`). Attributes: `label`, `message`, `format`
 * (`currency`, `percent` or `decimal`), `currency` (an ISO 4217 code), `locale`, `decimals` (a
 * percent's, or a decimal's most), `negative` (whether negatives are allowed), and for a
 * decimal `min-decimals` (the fewest digits a finished value shows), `grouping` (`false` for no
 * thousands separators) and `step` (what the Up and Down keys add, as plain decimal text).
 * Property: `value`.
 */
class NumberField extends Field {
  static override readonly observedAttributes = [
    ...Field.observedAttributes, "format", "currency", "locale", "decimals", "negative",
    "min-decimals", "grouping", "step",
  ];
  private format: NumberFormat | undefined;
  private typed: Typed = EMPTY;
  /** The value Swift last set, kept until the format is known. */
  private pending: string | undefined;

  constructor() {
    super();
    this.input.inputMode = "decimal";
    this.input.autocomplete = "off";
    this.input.addEventListener("beforeinput", (event) => this.deleteAcrossFormatting(event));
    this.input.addEventListener("keydown", (event) => this.stepWithArrows(event));
    // Runs before the renderer's listener on this element hears the same event, so Swift
    // gets the value as reformatted.
    this.input.addEventListener("input", () => this.reformat());
    this.input.addEventListener("blur", () => this.show(this.numberFormat().finish(this.typed)));
  }

  get value(): string {
    return this.format === undefined ? (this.pending ?? "") : this.format.canonical(this.typed);
  }

  set value(value: string) {
    if (!this.isConnected || this.format === undefined) {
      this.pending = value;
      return;
    }
    this.show(this.format.fromCanonical(String(value ?? "")));
  }

  override attributeChangedCallback(name?: string): void {
    if (name !== "label" && name !== "message" && name !== "step") {
      // A new format: keep the value, shown the new way.
      const value = this.format === undefined ? (this.pending ?? "") : this.value;
      this.format = undefined;
      this.pending = value;
    }
    super.attributeChangedCallback();
  }

  protected override update(): void {
    super.update();
    if (this.format === undefined && this.isConnected) {
      const value = this.pending ?? "";
      this.pending = undefined;
      this.format = this.numberFormat();
      this.show(this.format.fromCanonical(value));
    }
  }

  private numberFormat(): NumberFormat {
    if (this.format === undefined) {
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
        allowsNegative: this.hasAttribute("negative"),
      });
      // Whole numbers get the digits keypad; fractions need a decimal separator.
      this.input.inputMode = style === "decimal" && this.format.maxFraction === 0 ? "numeric" : "decimal";
    }
    return this.format;
  }

  /** Up and Down add and subtract the field's `step`, exactly, when it has one. */
  private stepWithArrows(event: KeyboardEvent): void {
    const step = this.getAttribute("step");
    const up = event.key === "ArrowUp";
    if (step === null || (!up && event.key !== "ArrowDown") || event.altKey || event.ctrlKey || event.metaKey) {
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

  private show(typed: Typed): void {
    this.typed = typed;
    const text = this.numberFormat().display(typed);
    if (this.input.value !== text) {
      this.input.value = text;
    }
  }

  private reformat(): void {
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
  private deleteAcrossFormatting(event: InputEvent): void {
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
}

/** A date field (`forms/date`): the browser's date input. Its value is `YYYY-MM-DD`, or empty. */
class DateField extends Field {
  constructor() {
    super();
    this.input.type = "date";
  }

  get value(): string {
    return this.input.value;
  }

  set value(value: string) {
    const date = String(value ?? "");
    if (this.input.value !== date) {
      this.input.value = date;
    }
  }
}

customElements.define("spar-forms-number", NumberField);
customElements.define("spar-forms-date", DateField);
