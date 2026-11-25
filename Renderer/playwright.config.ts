import { defineConfig, devices } from "@playwright/test";

/** Browser tests: the renderer and its CSS in real engines. */
export default defineConfig({
  testDir: "browser",
  forbidOnly: Boolean(process.env["CI"]),
  reporter: process.env["CI"] ? "github" : "list",
  // Screenshots differ by platform (font rendering), so each platform keeps its own baselines.
  snapshotPathTemplate: "{testDir}/__screenshots__/{platform}/{projectName}/{arg}{ext}",
  // CI never writes baselines: a missing or changed screenshot fails until one is reviewed and
  // committed.
  updateSnapshots: process.env["CI"] ? "none" : "missing",
  expect: {
    toHaveScreenshot: { animations: "disabled", caret: "hide", scale: "device" },
  },
  projects: [
    { name: "chromium", use: { ...devices["Desktop Chrome"] } },
    { name: "webkit", use: { ...devices["Desktop Safari"] } },
  ],
});
