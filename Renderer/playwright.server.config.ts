import { defineConfig, devices } from "@playwright/test";

/**
 * Server tests: the examples' browser walks, run against a Spar server that runs their Swift
 * (docs/server.md) instead of against their Wasm builds, and what a dropped connection does. Build the servers first, with
 * `swift build --product WorkspaceServer`; `SPAR_SERVER_BIN` names the folder they're in, by
 * default the debug build's.
 */
const port = 8765;
const bin = process.env["SPAR_SERVER_BIN"] ?? "../.build/debug";
process.env["SPAR_EXAMPLE_SERVERS"] = JSON.stringify({ Workspace: `http://127.0.0.1:${port}` });

export default defineConfig({
  testDir: "browser",
  testMatch: ["workspace.spec.ts", "server.spec.ts"],
  forbidOnly: Boolean(process.env["CI"]),
  reporter: process.env["CI"] ? "github" : "list",
  // The same baselines as the Wasm builds': the server must draw the same pages.
  snapshotPathTemplate: "{testDir}/__screenshots__/{platform}/{projectName}/{arg}{ext}",
  updateSnapshots: "none",
  expect: {
    toHaveScreenshot: { animations: "disabled", caret: "hide", scale: "device" },
  },
  projects: [
    { name: "chromium", use: { ...devices["Desktop Chrome"] } },
    // WebKit refuses the style Playwright adds to hold a screenshot still, under the server's
    // content security policy; Chromium lets it through, and checks the policy for both.
    { name: "webkit", use: { ...devices["Desktop Safari"], bypassCSP: true } },
  ],
  webServer: {
    // A short reconnect window, so a test can outlast it.
    command: `${bin}/WorkspaceServer --port ${port} --reconnect-window 3`,
    url: `http://127.0.0.1:${port}/`,
    reuseExistingServer: !process.env["CI"],
    stdout: "pipe",
    stderr: "pipe",
  },
});
