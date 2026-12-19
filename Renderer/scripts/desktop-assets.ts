/**
 * The native hosts' and the server's web assets: the page scripts and the stylesheet with its
 * font, built with esbuild. `npm run build` writes them into `Sources/SparNative/Web/`, where they're committed as
 * SwiftPM resources; a renderer test fails if the committed files differ from a fresh build.
 */
import { existsSync, readdirSync } from "node:fs";
import { readFile } from "node:fs/promises";
import { dirname, join, relative } from "node:path";
import { fileURLToPath } from "node:url";
import { build, type Plugin } from "esbuild";

export const renderer = fileURLToPath(new URL("..", import.meta.url));
export const webDirectory = join(renderer, "..", "Sources", "SparNative", "Web");
/**
 * Where the `spar-web` command finds the page script for an app built for the browser. It sits
 * with the command's plugin, not in `webDirectory`, so desktop apps don't carry it as a resource;
 * the command copies the stylesheet, font and plugin renderers from `webDirectory`.
 */
export const browserPageDirectory = join(renderer, "..", "Plugins", "SparWeb", "Page");

/** The plugin renderers in `src/plugins/`, by namespace: `charts.ts` is the `charts` plugin. */
export function pluginSources(): Map<string, string> {
  const directory = join(renderer, "src", "plugins");
  const sources = new Map<string, string>();
  if (existsSync(directory)) {
    for (const file of readdirSync(directory).sort()) {
      if (file.endsWith(".ts")) {
        sources.set(file.slice(0, -3), join(directory, file));
      }
    }
  }
  return sources;
}

/**
 * What a plugin's build gives besides its script. A plugin whose renderer wraps a library
 * (KaTeX, Mermaid) is minified; every other plugin is left readable.
 */
const minifiedPlugins = new Set(["math", "diagrams"]);

/**
 * KaTeX's stylesheet names each font in three formats; every browser Spar runs in reads woff2,
 * so the woff and ttf sources are dropped and only the woff2 files are shipped.
 */
function woff2Only(): Plugin {
  return {
    name: "woff2-only",
    setup(build) {
      build.onLoad({ filter: /katex\.min\.css$/ }, async (args) => {
        const css = (await readFile(args.path, "utf8")).replace(
          /,url\([^)]*\.(?:woff|ttf)\) format\("(?:woff|truetype)"\)/g,
          "",
        );
        if (/\.(?:woff|ttf)\b/.test(css)) {
          throw new Error("katex.min.css still names a woff or ttf font after dropping them");
        }
        return { contents: css, loader: "css", resolveDir: dirname(args.path) };
      });
    },
  };
}

/**
 * Builds each plugin renderer as its own module, so a page imports it only when needed.
 *
 * A plugin may ship more than its script, all of it under `plugins/` and loaded only when the
 * plugin is:
 *
 * - A stylesheet the script imports is written beside it, as `plugins/<namespace>.css`, with the
 *   fonts it names in `plugins/<namespace>/`. The script links the stylesheet itself, at
 *   `new URL("<namespace>.css", import.meta.url)`.
 * - A script that imports code with `import()` is split: each piece is a chunk in
 *   `plugins/<namespace>/`, which the browser fetches when the script first needs it.
 *
 * Only the top-level `plugins/<namespace>.js` files are plugins; the folder of the same name
 * holds what belongs to one.
 */
export async function buildPlugins(): Promise<Map<string, Uint8Array>> {
  const modules = new Map<string, Uint8Array>();
  for (const [namespace, source] of pluginSources()) {
    const outdir = join(renderer, "plugins");
    const result = await build({
      absWorkingDir: renderer,
      entryPoints: [source],
      bundle: true,
      splitting: true,
      write: false,
      format: "esm",
      target: "es2022",
      logLevel: "warning",
      minify: minifiedPlugins.has(namespace),
      outdir,
      entryNames: "[name]",
      chunkNames: `${namespace}/[name]-[hash]`,
      assetNames: `${namespace}/[name]`,
      loader: { ".woff2": "file" },
      plugins: [woff2Only()],
    });
    for (const output of result.outputFiles) {
      modules.set(`plugins/${relative(outdir, output.path)}`, output.contents);
    }
  }
  return modules;
}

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
  // The page a Spar server serves, whose Swift runs on the server (docs/server.md).
  const server = await build({
    ...common,
    entryPoints: ["src/server-entry.ts"],
    format: "esm",
    target: "es2022",
    outfile: join(webDirectory, "spar-server.js"),
  });
  const style = await build({
    ...common,
    entryPoints: ["css/spar.css"],
    loader: { ".woff2": "file" },
    assetNames: "[name]",
    outfile: join(webDirectory, "spar.css"),
  });
  const files = new Map<string, Uint8Array>();
  for (const output of [...script.outputFiles, ...server.outputFiles, ...style.outputFiles]) {
    files.set(output.path.slice(webDirectory.length + 1), output.contents);
  }
  for (const [name, contents] of await buildPlugins()) {
    files.set(name, contents);
  }
  return files;
}

/**
 * Builds the page script for an app built for the browser: the renderer with JavaScriptKit's
 * loader (`vendor/javascriptkit/`) and its WASI shim, file name to contents.
 */
export async function buildBrowserPage(): Promise<Map<string, Uint8Array>> {
  const script = await build({
    absWorkingDir: renderer,
    entryPoints: ["src/browser-entry.ts"],
    bundle: true,
    write: false,
    logLevel: "warning",
    format: "esm",
    target: "es2022",
    outfile: join(browserPageDirectory, "spar-browser.js"),
  });
  const files = new Map<string, Uint8Array>();
  for (const output of script.outputFiles) {
    files.set(output.path.slice(browserPageDirectory.length + 1), output.contents);
  }
  return files;
}
