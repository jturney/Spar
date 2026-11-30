import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { addDecimals, NumberFormat, shiftDecimal } from "../src/forms/number-format.ts";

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

const count = new NumberFormat({ style: "decimal", locale: "en-US", decimals: 0 });
const weight = new NumberFormat({
  style: "decimal", locale: "en-US", decimals: 3, minDecimals: 1, allowsNegative: true,
});
const plain = new NumberFormat({ style: "decimal", locale: "en-US", decimals: 2, grouping: false });
const german = new NumberFormat({ style: "decimal", locale: "de-DE", decimals: 2, minDecimals: 2 });
const swiss = new NumberFormat({ style: "decimal", locale: "de-CH", decimals: 2 });
const indian = new NumberFormat({ style: "decimal", locale: "en-IN", decimals: 0 });

describe("number fields: the decimal style", () => {
  test("groups its digits and has no symbol", () => {
    assert.equal(shown(type(weight, "12500.5")), "12,500.5|");
    assert.equal(weight.canonical(weight.parse("12,500.5")), "12500.5");
    assert.equal(shown(type(count, "1234567")), "1,234,567|");
  });

  test("a field of whole numbers takes no decimal separator", () => {
    assert.equal(count.maxFraction, 0);
    assert.equal(shown(type(count, "12.5")), "125|");
    assert.equal(count.canonical(count.parse("1,234")), "1234");
  });

  test("a field's most decimals are kept and the rest dropped", () => {
    assert.equal(shown(type(weight, "1.23456")), "1.234|");
  });

  test("grouping can be turned off", () => {
    assert.equal(shown(type(plain, "12500.5")), "12500.5|");
    assert.equal(plain.canonical(plain.parse("12500.5")), "12500.5");
  });

  test("the fewest decimals show once the value is finished, and not before", () => {
    assert.equal(weight.display(weight.parse("12")), "12");
    assert.equal(weight.display(weight.finish(weight.parse("12"))), "12.0");
    assert.equal(weight.display(weight.fromCanonical("7")), "7.0");
    assert.equal(weight.display(weight.fromCanonical("7.1250")), "7.125");
    assert.equal(weight.display(weight.fromCanonical("")), "");
    assert.equal(german.display(german.fromCanonical("1234.5")), "1.234,50");
    // Past the minimum, trailing zeros go.
    assert.equal(weight.display(weight.finish(weight.parse("1.500"))), "1.5");
  });

  test("negatives follow what the field allows", () => {
    assert.equal(shown(type(weight, "-12")), "-12|");
    assert.equal(weight.canonical(weight.parse("-12.5")), "-12.5");
    assert.equal(weight.display(weight.fromCanonical("-0.5")), "-0.5");
    assert.equal(shown(type(count, "-12")), "12|");
    assert.equal(count.display(count.fromCanonical("-12")), "12");
  });

  test("locales use their own separators", () => {
    assert.equal(shown(type(german, "12500,5")), "12.500,5|");
    assert.equal(german.canonical(german.parse("12.500,5")), "12500.5");
    assert.equal(swiss.display(swiss.parse("12500.5")), swiss.display(swiss.parse(swiss.display(swiss.parse("12500.5")))));
    assert.equal(swiss.canonical(swiss.parse(swiss.display(swiss.fromCanonical("12500.5")))), "12500.5");
    assert.equal(indian.canonical(indian.parse("12,34,567")), "1234567");
    assert.equal(indian.display(indian.parse("1234567")), "12,34,567");
  });

  test("the caret stays after the digit typed in the middle", () => {
    // "12,|500" with a 9 typed at the caret.
    assert.equal(shown(count.reformat("12,9500", 4)), "129|,500");
  });

  test("a lone decimal separator shows a zero before it", () => {
    assert.equal(shown(type(weight, ".5")), "0.5|");
  });
});

describe("number fields: stepping", () => {
  test("decimals add exactly", () => {
    assert.equal(addDecimals("0.1", "0.2"), "0.3");
    assert.equal(addDecimals("1.1", "2.25"), "3.35");
    assert.equal(addDecimals("12500", "0.5"), "12500.5");
    assert.equal(addDecimals("5", "-1"), "4");
  });

  test("a sum can cross zero or end on it", () => {
    assert.equal(addDecimals("0.5", "-1"), "-0.5");
    assert.equal(addDecimals("-0.5", "0.5"), "0");
    assert.equal(addDecimals("-0.25", "-0.5"), "-0.75");
    assert.equal(addDecimals("0", "-0.5"), "-0.5");
  });

  test("a value past a number's safe range stays exact", () => {
    assert.equal(addDecimals("12345678901234567890.123", "1"), "12345678901234567891.123");
  });
});
