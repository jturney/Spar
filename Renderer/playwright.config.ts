import { defineConfig, devices } from "@playwright/test";

/** Browser tests: the renderer and its CSS in real engines. */
export default defineConfig({
  testDir: "browser",
  // Server tests run against a Spar server, with their own configuration.
  testIgnore: ["server.spec.ts", "server-extensions.spec.ts", "server-desktop.spec.ts", "server-files.spec.ts", "server-assets.spec.ts", "server-openurl.spec.ts", "server-menubar.spec.ts", "server-timezone.spec.ts", "server-drag.spec.ts", "server-fragment.spec.ts", "server-submit.spec.ts", "server-search.spec.ts", "server-pdf.spec.ts", "server-scroll.spec.ts", "server-math.spec.ts", "server-math-layout.spec.ts"],
  forbidOnly: Boolean(process.env["CI"]),
  reporter: process.env["CI"] ? "github" : "list",
  // A failing test keeps its trace (each step's DOM snapshot, events, console and network),
  // which CI uploads with the test results; `npx playwright show-trace` opens it.
  use: { trace: "retain-on-failure" },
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
