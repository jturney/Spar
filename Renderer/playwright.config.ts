import { defineConfig, devices } from "@playwright/test";

/** Browser tests: the renderer and its CSS in real engines. */
export default defineConfig({
  testDir: "browser",
  // Server tests run against a Spar server, with their own configuration.
  testIgnore: ["server.spec.ts", "server-extensions.spec.ts", "server-desktop.spec.ts", "server-files.spec.ts", "server-assets.spec.ts"],
  forbidOnly: Boolean(process.env["CI"]),
  reporter: process.env["CI"] ? "github" : "list",
  // Screenshots differ by platform (font rendering), so each platform keeps its own baselines.
  snapshotPathTemplate: "{testDir}/__screenshots__/{platform}/{projectName}/{arg}{ext}",
  // A missing baseline is written, here and in CI; CI then fails until a person has reviewed and
  // committed it (see the Browser job). A changed screenshot always fails.
  updateSnapshots: "missing",
  expect: {
    toHaveScreenshot: { animations: "disabled", caret: "hide", scale: "device" },
  },
  projects: [
    { name: "chromium", use: { ...devices["Desktop Chrome"] } },
    { name: "webkit", use: { ...devices["Desktop Safari"] } },
    // Firefox for what a browser user meets and the hosts' engines don't: the menus.
    { name: "firefox", use: { ...devices["Desktop Firefox"] }, testMatch: "menus.spec.ts" },
  ],
});
