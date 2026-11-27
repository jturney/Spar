/**
 * Builds a Spar example for the browser, and optionally serves it.
 *
 *   node scripts/example.ts <Product> [--release] [--serve] [--port <n>] [--log-renders]
 *
 * It compiles the product to Wasm with JavaScriptKit's PackageToJS plugin, bundles the
 * generated loader with the renderer and its WASI shim, and writes a page to
 * `.build/examples/<Product>/web/`. The extensions an example uses are compiled too, into
 * `web/extensions/<id>/`, and listed with their SHA-256 in `web/extensions.json`.
 */
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { copyFileSync, existsSync, mkdirSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { homedir } from "node:os";
import { extname, join, normalize, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { brotliCompressSync, constants as zlib } from "node:zlib";
import { build } from "esbuild";
import { buildPlugins } from "./desktop-assets.ts";

const renderer = fileURLToPath(new URL("..", import.meta.url));
const repository = resolve(renderer, "..");

function fail(message: string): never {
  console.error(`example: ${message}`);
  process.exit(1);
}

const args = process.argv.slice(2);
/** The product named on the command line: a Swift identifier. */
function parseProduct(): string {
  const named = args.find((arg) => !arg.startsWith("--") && !/^\d+$/.test(arg));
  if (named === undefined || !/^[A-Za-z][A-Za-z0-9]*$/.test(named)) {
    fail("usage: node scripts/example.ts <Product> [--release] [--serve] [--port <n>]");
  }
  return named;
}
const product = parseProduct();
const release = args.includes("--release");
const logRenders = args.includes("--log-renders");
const portIndex = args.indexOf("--port");
const port = portIndex >= 0 ? Number(args[portIndex + 1]) : 8080;
const swiftVersion = readFileSync(join(repository, ".swift-version"), "utf8").trim();
const sdk = process.env["SPAR_WASM_SDK"] ?? `swift-${swiftVersion}-RELEASE_wasm`;

/**
 * The command that runs swift.org's toolchain. Xcode's toolchain can't link Wasm (it has no
 * swift-autolink-extract), so on macOS this goes through swiftly; set SPAR_SWIFT to override.
 */
function swiftCommand(args: string[]): [string, string[]] {
  const override = process.env["SPAR_SWIFT"];
  if (override !== undefined) {
    return [override, args];
  }
  const swiftly = join(homedir(), ".swiftly", "bin", "swiftly");
  if (existsSync(swiftly)) {
    return [swiftly, ["run", "swift", ...args, `+${swiftVersion}`]];
  }
  return ["swift", args];
}

const output = join(repository, ".build", "examples", product);
const packaged = join(output, "package");
const web = join(output, "web");

/** The extensions each example loads at run time: their products and ids. */
const extensionsByExample: Record<string, { product: string; id: string }[]> = {
  Atlas: [{ product: "Stamps", id: "stamps" }],
};
const extensions = extensionsByExample[product] ?? [];

/** Binaryen's wasm-opt, pinned: PackageToJS uses it to strip debug info and optimize. */
const binaryen = {
  version: "version_133",
  sha256: {
    "darwin-arm64": "ad66da82ac13f163e424b1643f16c6dfcccc98b5966296b43e52d3cab04f84a8",
    "linux-x64": "2dc9c7813f5375db93d96ead4b78222fcc3e2677bbb832297af4797782a37489",
  } as Record<string, string>,
  assets: { "darwin-arm64": "arm64-macos", "linux-x64": "x86_64-linux" } as Record<string, string>,
};

/** Downloads and checks the pinned wasm-opt once; returns the directory holding it. */
async function wasmOptDirectory(): Promise<string> {
  const platform = `${process.platform}-${process.arch}`;
  const asset = binaryen.assets[platform];
  const expected = binaryen.sha256[platform];
  if (asset === undefined || expected === undefined) {
    fail(`no pinned wasm-opt for ${platform}`);
  }
  const tools = join(repository, ".build", "tools");
  const bin = join(tools, `binaryen-${binaryen.version}`, "bin");
  if (existsSync(join(bin, "wasm-opt"))) {
    return bin;
  }
  const name = `binaryen-${binaryen.version}-${asset}.tar.gz`;
  const url = `https://github.com/WebAssembly/binaryen/releases/download/${binaryen.version}/${name}`;
  console.log(`example: downloading ${name}`);
  const response = await fetch(url);
  if (!response.ok) {
    fail(`couldn't download ${url}: ${response.status}`);
  }
  const archive = Buffer.from(await response.arrayBuffer());
  const actual = createHash("sha256").update(archive).digest("hex");
  if (actual !== expected) {
    fail(`${name} has SHA-256 ${actual}, expected ${expected}; not using it`);
  }
  mkdirSync(tools, { recursive: true });
  const archivePath = join(tools, name);
  writeFileSync(archivePath, archive);
  const tar = spawnSync("tar", ["-xzf", archivePath, "-C", tools], { stdio: "inherit" });
  rmSync(archivePath);
  if (tar.status !== 0 || !existsSync(join(bin, "wasm-opt"))) {
    fail(`couldn't unpack ${name}`);
  }
  return bin;
}

/** Compiles a product to Wasm and generates its JavaScript loader in `destination`. */
function compile(wasmOpt: string, name: string, destination: string): void {
  // A scratch path of its own, so these builds never mix with native builds from Xcode. The
  // toolset gives the Wasm link (and only it, not host tools such as macros) the stack every
  // Spar app needs; see Examples/wasm-toolset.json and docs/examples.md.
  const [command, commandArgs] = swiftCommand([
    "package", "--scratch-path", join(repository, ".build", "wasm"), "--swift-sdk", sdk,
    "--toolset", join(repository, "Examples", "wasm-toolset.json"),
    "--allow-writing-to-directory", output, "js", "--product", name, "--wasi-runtime", "uwasi", "-c", release ? "release" : "debug",
    "--output", destination,
  ]);
  const swift = spawnSync(command, commandArgs, {
    cwd: repository,
    stdio: "inherit",
    env: { ...process.env, PATH: `${wasmOpt}:${process.env["PATH"] ?? ""}` },
  });
  if (swift.status !== 0) {
    fail(`swift package js failed for ${name}`);
  }
}

/** Bundles the loader, the renderer and the WASI shim, and writes the page. */
async function assemble(): Promise<void> {
  rmSync(web, { recursive: true, force: true });
  mkdirSync(web, { recursive: true });
  // Each plugin renderer is its own module next to the page, imported the first time one of
  // its elements appears.
  const plugins: Record<string, string> = {};
  for (const [name, contents] of await buildPlugins()) {
    // The development tools are only for debug builds, whose Swift side installs them.
    if (release && DEVELOPMENT_PLUGINS.has(name)) {
      continue;
    }
    mkdirSync(join(web, "plugins"), { recursive: true });
    writeFileSync(join(web, name), contents);
    plugins[name.slice("plugins/".length, -".js".length)] = `./${name}`;
  }
  await build({
    stdin: {
      contents: [
        `import { init } from ${JSON.stringify(join(packaged, "index.js"))};`,
        `import { startSpar } from ${JSON.stringify(join(renderer, "src", "index.ts"))};`,
        `startSpar({ root: document.getElementById("app"), load: () => init(), logRenders: ${logRenders}, plugins: ${JSON.stringify(plugins)},`,
        // The page's own loader instantiates each extension's module, once its hash checks out.
        extensions.length === 0 ? "" : `  extensions: { index: "./extensions.json", instantiate: (module) => init({ module }) },`,
        `})`,
        `  .catch((error) => console.error("[Spar]", error));`,
      ].join("\n"),
      resolveDir: renderer,
      loader: "js",
    },
    bundle: true,
    format: "esm",
    target: "es2022",
    sourcemap: true,
    // The generated loader imports the shim by name; resolve it from the renderer's packages.
    nodePaths: [join(renderer, "node_modules")],
    outfile: join(web, "app.js"),
    logLevel: "warning",
  });
  await build({
    entryPoints: [join(renderer, "css", "spar.css")],
    bundle: true,
    loader: { ".woff2": "file" },
    assetNames: "[name]",
    outfile: join(web, "spar.css"),
    logLevel: "warning",
  });
  // The loader fetches the module next to itself.
  copyFileSync(join(packaged, `${product}.wasm`), join(web, `${product}.wasm`));
  writeFileSync(
    join(web, "index.html"),
    readFileSync(join(repository, "Examples", "index.html"), "utf8").replaceAll("{{title}}", product),
  );
  const size = statSync(join(web, `${product}.wasm`)).size;
  console.log(`example: ${product} built in ${web} (${(size / 1024).toFixed(0)} KiB of Wasm)`);
  if (release) {
    const module = readFileSync(join(web, `${product}.wasm`));
    checkDevelopmentToolsLeftOut(product, module);
    recordSize(product, module);
  }
  const index: Record<string, { module: string; sha256: string }> = {};
  for (const extension of extensions) {
    const module = readFileSync(join(output, "extensions", extension.product, `${extension.product}.wasm`));
    mkdirSync(join(web, "extensions", extension.id), { recursive: true });
    writeFileSync(join(web, "extensions", extension.id, `${extension.product}.wasm`), module);
    index[extension.id] = {
      module: `extensions/${extension.id}/${extension.product}.wasm`,
      sha256: createHash("sha256").update(module).digest("hex"),
    };
    console.log(`example: extension ${extension.id} (${extension.product}, ${(module.length / 1024).toFixed(0)} KiB of Wasm)`);
    if (release) {
      recordSize(extension.product, module);
    }
  }
  if (extensions.length > 0) {
    writeFileSync(join(web, "extensions.json"), `${JSON.stringify(index, null, 2)}\n`);
  }
}

/**
 * The size a browser downloads: the module compressed with brotli at its highest quality, as a
 * server would precompress it. Deterministic, so the record changes only when the module does.
 */
function compressedSize(module: Uint8Array): number {
  return brotliCompressSync(module, {
    params: {
      [zlib.BROTLI_PARAM_QUALITY]: zlib.BROTLI_MAX_QUALITY,
      [zlib.BROTLI_PARAM_SIZE_HINT]: module.length,
    },
  }).length;
}

/** The plugin renderers a release page leaves out. */
const DEVELOPMENT_PLUGINS = new Set(["plugins/devtools.js"]);

/**
 * Fails if a release module contains the graph inspector, which only debug builds install:
 * its element kind is a string nothing else has.
 */
function checkDevelopmentToolsLeftOut(product: string, module: Uint8Array): void {
  if (Buffer.from(module).includes("devtools/inspector")) {
    fail(`${product}.wasm is a release build but contains the graph inspector`);
  }
}

/**
 * Records a release build's size, compressed and raw, in `Examples/wasm-size.json`, as the macOS
 * package script records an app's in `desktop-size.json`. Sizes are recorded, not budgeted.
 */
function recordSize(product: string, module: Uint8Array): void {
  const file = join(repository, "Examples", "wasm-size.json");
  const record = JSON.parse(readFileSync(file, "utf8")) as {
    description: string;
    compressed: Record<string, number>;
    raw: Record<string, number>;
  };
  const size = compressedSize(module);
  record.compressed[product] = size;
  record.raw[product] = module.length;
  writeFileSync(file, `${JSON.stringify(record, null, 2)}\n`);
  console.log(`example: ${product}.wasm is ${size} bytes compressed (${module.length} raw)`);
}

const types: Record<string, string> = {
  ".html": "text/html; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".wasm": "application/wasm",
  ".json": "application/json",
  ".map": "application/json",
};

/** Serves the page on localhost only. */
function serve(): void {
  createServer((request, response) => {
    const path = new URL(request.url ?? "/", "http://localhost").pathname;
    const file = normalize(join(web, path === "/" ? "index.html" : path));
    const type = types[extname(file)];
    if (!file.startsWith(web) || type === undefined) {
      response.writeHead(404).end();
      return;
    }
    try {
      const body = readFileSync(file);
      response.writeHead(200, { "content-type": type, "cache-control": "no-store" }).end(body);
    } catch {
      response.writeHead(404).end();
    }
  }).listen(port, "127.0.0.1", () => {
    console.log(`example: serving ${product} at http://localhost:${port}`);
  });
}

const wasmOpt = await wasmOptDirectory();
compile(wasmOpt, product, packaged);
for (const extension of extensions) {
  compile(wasmOpt, extension.product, join(output, "extensions", extension.product));
}
await assemble();
if (args.includes("--serve")) {
  serve();
}
