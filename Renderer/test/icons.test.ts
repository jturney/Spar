import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { describe, test } from "node:test";
import { ICON_SYMBOLS } from "../src/icon-sprite.ts";
import { ICON_SPRITE_ID } from "../src/icons.ts";
import { Renderer } from "../src/renderer.ts";
import { generate, readManifest, renderer, symbolID } from "../scripts/icons.ts";
import { ICON_NAMES } from "./icon-names.ts";
import { FakeElement, serialize, setup } from "./fake-dom.ts";

/** The icon set: the manifest, the sprite, the Swift constants and the list for this test agree. */

describe("the icon set", () => {
  test("the committed outputs match a fresh generation from the manifest and Lucide", () => {
    for (const [path, contents] of generate()) {
      assert.equal(
        readFileSync(`${renderer}${path}`, "utf8"),
        contents,
        `${path} is out of date; run node scripts/icons.ts`,
      );
    }
  });

  test("the sprite, the list and the manifest name the same icons", () => {
    const manifest = readManifest();
    assert.deepEqual(
      ICON_SYMBOLS.map((symbol) => symbol.id),
      manifest.map((entry) => symbolID(entry.name)),
    );
    assert.deepEqual(
      ICON_NAMES,
      manifest.map((entry) => ({ name: entry.name, id: symbolID(entry.name), directional: entry.directional })),
    );
    assert.equal(new Set(ICON_NAMES.map((icon) => icon.id)).size, ICON_NAMES.length, "no duplicate ids");
    assert.ok(ICON_NAMES.length >= 100 && ICON_NAMES.length <= 150, "the first batch is 100 to 150 icons");
  });

  test("every symbol draws something", () => {
    for (const symbol of ICON_SYMBOLS) {
      assert.ok(symbol.shapes.length > 0, `${symbol.id} has no shapes`);
    }
  });

  test("every Swift constant names a symbol, and every symbol has a constant", () => {
    const swift = readFileSync(new URL("../../Sources/SparCore/IconName.swift", import.meta.url), "utf8");
    const constants = [...swift.matchAll(/public static let (\w+) = IconName\("([^"]+)", isDirectional: (true|false)\)/g)];
    const fromSwift = constants.map((match) => ({
      name: match[1],
      id: `spar-icon-${match[2]}`,
      directional: match[3] === "true",
    }));
    assert.deepEqual(fromSwift, ICON_NAMES);
    const symbols = new Set(ICON_SYMBOLS.map((symbol) => symbol.id));
    for (const constant of fromSwift) {
      assert.ok(symbols.has(constant.id), `${constant.name} has no symbol ${constant.id}`);
    }
  });

  test("Lucide's license is vendored unchanged", () => {
    const vendored = readFileSync(`${renderer}icons/LICENSE-lucide`, "utf8");
    assert.equal(vendored, readFileSync(`${renderer}node_modules/lucide-static/LICENSE`, "utf8"));
    assert.match(vendored, /^ISC License/);
  });
});

describe("the sprite in the page", () => {
  function sprites(page: FakeElement): FakeElement[] {
    return page.childNodes.filter(
      (node): node is FakeElement => node instanceof FakeElement && node.getAttribute("id") === ICON_SPRITE_ID,
    );
  }

  test("is added once, next to the container and outside it", () => {
    const context = setup();
    const page = context.root.parentNode as FakeElement;
    new Renderer({ root: context.root as unknown as Element, send: context.send });
    new Renderer({ root: context.root as unknown as Element, send: context.send });
    const found = sprites(page);
    assert.equal(found.length, 1);
    const sprite = found[0] as FakeElement;
    assert.equal(page.childNodes.indexOf(sprite), page.childNodes.indexOf(context.root) + 1);
    assert.equal(context.root.childNodes.length, 0, "no frame can touch it");
    assert.equal(sprite.getAttribute("aria-hidden"), "true");
    assert.equal(sprite.childNodes.length, ICON_SYMBOLS.length);
  });

  test("is built from SVG elements with presentation attributes only", () => {
    const context = setup();
    new Renderer({ root: context.root as unknown as Element, send: context.send });
    const sprite = sprites(context.root.parentNode as FakeElement)[0] as FakeElement;
    assert.ok(!serialize(sprite).includes("style="), "no style attribute, which a strict policy would block");
    const symbol = sprite.childNodes[0] as FakeElement;
    assert.equal(symbol.getAttribute("viewBox"), "0 0 24 24");
    assert.equal((symbol.childNodes[0] as FakeElement).getAttribute("vector-effect"), "non-scaling-stroke");
  });

  test("is not added again for a second container in the same page", () => {
    const context = setup();
    new Renderer({ root: context.root as unknown as Element, send: context.send });
    const other = context.document.createElement("section");
    (context.root.parentNode as FakeElement).append(other);
    new Renderer({ root: other as unknown as Element, send: context.send });
    assert.equal(sprites(context.root.parentNode as FakeElement).length, 1);
  });
});
