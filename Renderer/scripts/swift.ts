/** Running swift.org's toolchain from the renderer's scripts, with the Swift SDK for Wasm. */
import { existsSync, readFileSync } from "node:fs";
import { homedir } from "node:os";
import { join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

export const renderer = fileURLToPath(new URL("..", import.meta.url));
export const repository = resolve(renderer, "..");
export const swiftVersion = readFileSync(join(repository, ".swift-version"), "utf8").trim();
/** The Swift SDK for Wasm that matches `.swift-version`; set SPAR_WASM_SDK to override. */
export const wasmSDK = process.env["SPAR_WASM_SDK"] ?? `swift-${swiftVersion}-RELEASE_wasm`;

/**
 * The command that runs swift.org's toolchain. Xcode's toolchain can't link Wasm (it has no
 * swift-autolink-extract), so on macOS this goes through swiftly; set SPAR_SWIFT to override.
 */
export function swiftCommand(args: string[]): [string, string[]] {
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
