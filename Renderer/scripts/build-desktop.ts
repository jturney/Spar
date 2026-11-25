/** Writes the desktop host's web assets into `Sources/SparHost/Web/`. */
import { mkdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { buildDesktopAssets, webDirectory } from "./desktop-assets.ts";

mkdirSync(webDirectory, { recursive: true });
for (const [name, contents] of await buildDesktopAssets()) {
  writeFileSync(join(webDirectory, name), contents);
  console.log(`desktop: ${name} (${contents.length} bytes)`);
}
