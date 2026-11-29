/**
 * Copies JavaScriptKit's page loader into `vendor/javascriptkit/`, or checks the copy is current.
 *
 *   node scripts/javascriptkit-loader.ts [--check]
 *
 * The loader that JavaScriptKit's PackageToJS plugin generates is the same for every product but
 * for the module's file name, so Spar's page for the browser bundles one copy of it, and a
 * package that depends on Spar builds for the browser without PackageToJS. This generates the
 * loader for Counter and names its module `app.wasm`; the page always passes the module it
 * loads, so that name only reaches WASI as the program's name. With `--check`, it fails if the
 * copy differs, as it will when a JavaScriptKit upgrade changes the loader.
 */
import { spawnSync } from "node:child_process";
import { mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { renderer, repository, swiftCommand, wasmSDK } from "./swift.ts";

/** The loader's files a page in the browser uses, with their declarations. */
const files = [
  "index.js",
  "index.d.ts",
  "instantiate.js",
  "instantiate.d.ts",
  "runtime.js",
  "runtime.d.ts",
  "platforms/browser.js",
  "platforms/browser.d.ts",
  "platforms/uwasi.js",
];

const vendor = join(renderer, "vendor", "javascriptkit");
const generated = join(repository, ".build", "javascriptkit-loader");
const check = process.argv.includes("--check");

rmSync(generated, { recursive: true, force: true });
const [command, args] = swiftCommand([
  "package", "--scratch-path", join(repository, ".build", "wasm"), "--swift-sdk", wasmSDK,
  "--allow-writing-to-directory", generated, "js", "--product", "Counter", "--wasi-runtime", "uwasi",
  "--output", generated,
]);
const swift = spawnSync(command, args, { cwd: repository, stdio: "inherit" });
if (swift.status !== 0) {
  console.error("javascriptkit-loader: swift package js failed");
  process.exit(1);
}

const stale: string[] = [];
for (const file of files) {
  const contents = readFileSync(join(generated, file), "utf8").replaceAll("Counter.wasm", "app.wasm");
  const destination = join(vendor, file);
  if (check) {
    let current: string | undefined;
    try {
      current = readFileSync(destination, "utf8");
    } catch {
      current = undefined;
    }
    if (current !== contents) {
      stale.push(file);
    }
  } else {
    mkdirSync(dirname(destination), { recursive: true });
    writeFileSync(destination, contents);
  }
}
if (stale.length > 0) {
  console.error(`javascriptkit-loader: vendor/javascriptkit differs from JavaScriptKit's loader: ${stale.join(", ")}`);
  console.error("javascriptkit-loader: run `node scripts/javascriptkit-loader.ts` and rebuild the renderer");
  process.exit(1);
}
console.log(check ? "javascriptkit-loader: vendor/javascriptkit is current" : `javascriptkit-loader: wrote ${vendor}`);
