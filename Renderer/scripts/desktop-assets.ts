/**
 * The desktop host's web assets: the page script and the stylesheet with its font, built with
 * esbuild. `npm run build` writes them into `Sources/SparHost/Web/`, where they're committed as
 * SwiftPM resources; a renderer test fails if the committed files differ from a fresh build.
 */
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { build } from "esbuild";

export const renderer = fileURLToPath(new URL("..", import.meta.url));
export const webDirectory = join(renderer, "..", "Sources", "SparHost", "Web");

/** Builds the assets in memory: file name to contents. */
export async function buildDesktopAssets(): Promise<Map<string, Uint8Array>> {
  const common = { absWorkingDir: renderer, bundle: true, write: false, logLevel: "warning" } as const;
  const script = await build({
    ...common,
    entryPoints: ["src/desktop-entry.ts"],
    format: "esm",
    target: "es2022",
    outfile: join(webDirectory, "spar-desktop.js"),
  });
  const style = await build({
    ...common,
    entryPoints: ["css/spar.css"],
    loader: { ".woff2": "file" },
    assetNames: "[name]",
    outfile: join(webDirectory, "spar.css"),
  });
  const files = new Map<string, Uint8Array>();
  for (const output of [...script.outputFiles, ...style.outputFiles]) {
    files.set(output.path.slice(webDirectory.length + 1), output.contents);
  }
  return files;
}
