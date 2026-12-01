import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { describe, test } from "node:test";

import { resourceAccessors } from "../scripts/wasm-resources.ts";

/** A scratch folder with an accessor at each of `paths`, relative to it. */
function scratchWith(paths: string[]): string {
  const root = mkdtempSync(join(tmpdir(), "spar-accessors-"));
  for (const path of paths) {
    const file = join(root, path);
    mkdirSync(join(file, ".."), { recursive: true });
    writeFileSync(file, "import Foundation\n");
  }
  return root;
}

describe("the resource bundle accessors of an app's Wasm build", () => {
  test("a target that declares resources has one, in either build system's layout", () => {
    const root = scratchWith([
      "wasm32-unknown-wasip1/release/Counter.build/DerivedSources/resource_bundle_accessor.swift",
      "out/Intermediates.noindex/Spar.build/Release-webassembly-wasm32/Counter-p.build/DerivedSources/resource_bundle_accessor.swift",
    ]);
    try {
      assert.equal(resourceAccessors(root, "Counter").length, 2);
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("another module's accessor, or a product with none, is not the app's", () => {
    const root = scratchWith([
      "out/Intermediates.noindex/Spar.build/Release-webassembly-wasm32/SparNative-t.build/DerivedSources/resource_bundle_accessor.swift",
      "release/CounterExtras.build/DerivedSources/resource_bundle_accessor.swift",
    ]);
    try {
      assert.deepEqual(resourceAccessors(root, "Counter"), []);
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("a folder that is not there has none", () => {
    assert.deepEqual(resourceAccessors(join(tmpdir(), "spar-accessors-missing"), "Counter"), []);
  });
});
