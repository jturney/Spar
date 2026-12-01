/** Finding the resource bundle accessors a Wasm build generated for an app's own target. */
import { readdirSync } from "node:fs";
import { join, sep } from "node:path";

/**
 * The `resource_bundle_accessor.swift` files under `scratch` that belong to `product`'s target.
 * SwiftPM generates one for a target that declares resources, and it imports Foundation, which a
 * Wasm build then links whole. An app keeps its `Assets` folder out of `resources` (it
 * `exclude`s it), so a build of the app has none. Other modules' accessors, SparNative's for its
 * page among them, are not the app's and are not listed.
 */
export function resourceAccessors(scratch: string, product: string): string[] {
  const found: string[] = [];
  const targetFolders = [`${product}.build`, `${product}-t.build`, `${product}-p.build`];
  const walk = (folder: string): void => {
    for (const entry of readdirSync(folder, { withFileTypes: true })) {
      const path = join(folder, entry.name);
      if (entry.isDirectory()) {
        walk(path);
      } else if (
        entry.name === "resource_bundle_accessor.swift" &&
        path.split(sep).some((part) => targetFolders.includes(part))
      ) {
        found.push(path);
      }
    }
  };
  try {
    walk(scratch);
  } catch {
    // No build folder, so nothing was generated.
  }
  return found;
}
