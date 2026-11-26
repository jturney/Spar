/** Writes the desktop host's web assets into `Sources/SparNative/Web/`. */
import { mkdirSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { buildDesktopAssets, webDirectory } from "./desktop-assets.ts";

mkdirSync(webDirectory, { recursive: true });
// Plugins are rebuilt from scratch, so a removed plugin doesn't linger.
rmSync(join(webDirectory, "plugins"), { recursive: true, force: true });
for (const [name, contents] of await buildDesktopAssets()) {
  mkdirSync(dirname(join(webDirectory, name)), { recursive: true });
  writeFileSync(join(webDirectory, name), contents);
  console.log(`desktop: ${name} (${contents.length} bytes)`);
}
