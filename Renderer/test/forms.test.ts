import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { NumberFormat, shiftDecimal } from "../src/forms/number-format.ts";

const usd = new NumberFormat({ style: "currency", currency: "USD", locale: "en-US" });
const eur = new NumberFormat({ style: "currency", currency: "EUR", locale: "de-DE" });
const jpy = new NumberFormat({ style: "currency", currency: "JPY", locale: "ja-JP" });
const percent = new NumberFormat({ style: "percent", locale: "en-US" });
const signed = new NumberFormat({ style: "currency", currency: "USD", locale: "en-US", allowsNegative: true });

/** Types `text` at the end of what's there, a character at a time, as a user would. */
function type(format: NumberFormat, text: string, start = ""): { text: string; caret: number } {
  let current = { text: start, caret: start.length };
  for (const character of text) {
    const edited = current.text.slice(0, current.caret) + character + current.text.slice(current.caret);
    current = format.reformat(edited, current.caret + 1);
  }
  return current;
}

/** Marks the caret with `|` in a field's text. */
function shown(field: { text: string; caret: number }): string {
  return `${field.text.slice(0, field.caret)}|${field.text.slice(field.caret)}`;
}

describe("number fields: formatting as you type", () => {
  test("a currency groups its digits and keeps the cursor at the end while typing", () => {
    assert.equal(shown(type(usd, "12500")), "$12,500|");
    assert.equal(shown(type(usd, "12500.5")), "$12,500.5|");
    assert.equal(usd.canonical(usd.parse("$12,500.5")), "12500.5");
  });

  test("typing in the middle keeps the cursor after the digit typed", () => {
    // "$1,250|0" with the caret after the 5: type 9 there.
    const field = { text: "$12,500", caret: 5 };
    const edited = `${field.text.slice(0, field.caret)}9${field.text.slice(field.caret)}`;
    assert.equal(shown(usd.reformat(edited, field.caret + 1)), "$125,9|00");
  });

  test("deleting a digit in the middle keeps the cursor in place", () => {
    // Backspace after the 2 of "$12,|500" removes it.
    const text = "$12,500";
    const edited = text.slice(0, 2) + text.slice(3);
    assert.equal(shown(usd.reformat(edited, 2)), "$1|,500");
  });

  test("a paste keeps only what the field takes", () => {
    assert.equal(shown(usd.reformat("USD 1 234 567.891", 17)), "$1,234,567.89|");
    assert.equal(usd.canonical(usd.parse("abc")), "");
  });

  test("de-DE uses a comma for decimals and a dot for groups", () => {
    assert.equal(shown(type(eur, "12500,5")), "12.500,5| €");
    assert.equal(eur.canonical(eur.parse("12.500,5 €")), "12500.5");
  });

  test("a currency without minor units takes no decimals", () => {
    assert.equal(shown(type(jpy, "12500.5")), "￥125,005|");
    assert.equal(jpy.maxFraction, 0);
  });

  test("a currency takes at most its minor units", () => {
    assert.equal(shown(type(usd, "1.999")), "$1.99|");
  });

  test("leading zeros go, and a lone decimal shows a zero before it", () => {
    assert.equal(shown(type(usd, "007")), "$7|");
    assert.equal(shown(type(usd, ".5")), "$0.5|");
    assert.equal(usd.canonical(usd.parse("$0.5")), "0.5");
  });

  test("a minus sign is kept only where the field allows negatives", () => {
    assert.equal(shown(type(signed, "-12")), "-$12|");
    assert.equal(signed.canonical(signed.parse("-$12")), "-12");
    assert.equal(shown(type(usd, "-12")), "$12|");
  });

  test("a percent shows what's typed and gives Swift the fraction", () => {
    assert.equal(shown(type(percent, "5.25")), "5.25|%");
    assert.equal(percent.canonical(percent.parse("5.25%")), "0.0525");
    assert.equal(percent.display(percent.fromCanonical("0.0525")), "5.25%");
    assert.equal(percent.display(percent.fromCanonical("1")), "100%");
  });

  test("a value Swift sets shows finished: a currency with its minor units", () => {
    assert.equal(usd.display(usd.fromCanonical("12500.5")), "$12,500.50");
    assert.equal(usd.display(usd.fromCanonical("")), "");
    assert.equal(usd.display(usd.finish(usd.parse("$12."))), "$12.00");
    assert.equal(eur.display(eur.fromCanonical("0.1")), "0,10 €");
  });

  test("decimals shift exactly", () => {
    assert.equal(shiftDecimal("5.25", -2), "0.0525");
    assert.equal(shiftDecimal("0.0525", 2), "5.25");
    assert.equal(shiftDecimal("1", 2), "100");
    assert.equal(shiftDecimal("0.1", -2), "0.001");
    assert.equal(shiftDecimal("12345678901234567890.123", 2), "1234567890123456789012.3");
  });
});
