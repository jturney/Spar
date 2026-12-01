/**
 * Builds a Spar example for the browser, and optionally serves it.
 *
 *   node scripts/example.ts <Product> [--release] [--serve] [--port <n>] [--log-renders]
 *
 * It runs Spar's `spar-web` command, which compiles the product to Wasm and writes the page to
 * `.build/examples/<Product>/web/`; the extensions an example uses are compiled too, into
 * `web/extensions/<id>/`, and listed with their SHA-256 in `web/extensions.json`. A release
 * build is checked for the development tools and its size recorded.
 */
import { spawnSync } from "node:child_process";
import { readFileSync, rmSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { extname, join, normalize } from "node:path";
import { brotliCompressSync, constants as zlib } from "node:zlib";
import { repository, swiftCommand, wasmSDK } from "./swift.ts";
import { resourceAccessors } from "./wasm-resources.ts";
import { debugSections } from "./wasm-sections.ts";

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

const web = join(repository, ".build", "examples", product, "web");

/** The extensions each example loads at run time: their products and ids. */
const extensionsByExample: Record<string, { product: string; id: string }[]> = {
  Atlas: [{ product: "Stamps", id: "stamps" }],
};
const extensions = extensionsByExample[product] ?? [];

/** Builds the page with `spar-web`, in a scratch path of its own so native builds never mix in. */
function build(): void {
  rmSync(web, { recursive: true, force: true });
  const [command, commandArgs] = swiftCommand([
    "package", "--scratch-path", join(repository, ".build", "wasm"), "--swift-sdk", wasmSDK,
    "--allow-writing-to-package-directory", "spar-web", "--product", product, "--output", web,
    ...(release ? ["--release"] : []),
    ...(logRenders ? ["--log-renders"] : []),
    ...extensions.flatMap((extension) => ["--extension", `${extension.product}=${extension.id}`]),
  ]);
  const swift = spawnSync(command, commandArgs, { cwd: repository, stdio: "inherit" });
  if (swift.status !== 0) {
    fail(`swift package spar-web failed for ${product}`);
  }
  checkNoResourceBundle();
}

/**
 * Fails if SwiftPM generated a resource bundle accessor for the app's own target, which links
 * Foundation into the Wasm build: an app excludes its `Assets` folder from `resources` instead
 * (docs/rendering.md, "App assets").
 */
function checkNoResourceBundle(): void {
  const accessors = resourceAccessors(join(repository, ".build", "wasm"), product);
  if (accessors.length > 0) {
    fail(
      `${product} has a resource bundle in its Wasm build (${accessors.join(", ")}); ` +
        'keep its Assets folder out of `resources` with `exclude: ["Assets"]`',
    );
  }
}

/** Checks a release build and records its sizes, the app's and each extension's. */
function checkRelease(): void {
  const module = readFileSync(join(web, `${product}.wasm`));
  checkDevelopmentToolsLeftOut(product, module);
  checkDebugInfoLeftOut(product, module);
  recordSize(product, module);
  for (const extension of extensions) {
    const extensionModule = readFileSync(join(web, "extensions", extension.id, `${extension.product}.wasm`));
    checkDebugInfoLeftOut(extension.product, extensionModule);
    recordSize(extension.product, extensionModule);
  }
}

/** Fails if a release module still has DWARF debug information, which spar-web leaves out. */
function checkDebugInfoLeftOut(product: string, module: Uint8Array): void {
  const debug = debugSections(module);
  if (debug.length > 0) {
    fail(`${product}.wasm is a release build but has debug sections: ${debug.join(", ")}`);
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
  ".png": "image/png",
  ".svg": "image/svg+xml",
  ".jpg": "image/jpeg",
  ".jpeg": "image/jpeg",
  ".gif": "image/gif",
  ".webp": "image/webp",
  ".avif": "image/avif",
  ".woff2": "font/woff2",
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

build();
if (release) {
  checkRelease();
}
if (args.includes("--serve")) {
  serve();
}
