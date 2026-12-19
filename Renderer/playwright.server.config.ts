import { defineConfig, devices } from "@playwright/test";

/**
 * Server tests: the examples' browser walks, run against Spar servers that run their Swift
 * (docs/server.md) instead of against their Wasm builds, what a dropped connection does, an
 * extension on a server, a desktop app's windows and menus against the fixture server, and drag
 * and drop with refusing destinations against the fixture's bins. Build the servers first, with `swift build --product WorkspaceServer`
 * and `swift build --product AtlasServer`, the fixture with `swift build --product ServerFixture`,
 * and Atlas's signed Stamps extension with
 * `scripts/server-extensions.sh .build/server-extensions Stamps=stamps:card`.
 * `SPAR_SERVER_BIN` names the folder the servers are in, by default the debug build's, and
 * `SPAR_SERVER_EXTENSIONS` the extensions' folder.
 */
const port = 8765;
const atlasPort = 8768;
const fixturePort = 8770;
const signInPort = 8771;
const splitPort = 8772;
const splitBarPort = 8773;
const binsPort = 8774;
const routesPort = 8775;
const submitPort = 8776;
const searchPort = 8777;
const pdfPort = 8778;
const scrollPort = 8779;
const mathPort = 8780;
const mathLayoutPort = 8781;
const bin = process.env["SPAR_SERVER_BIN"] ?? "../.build/debug";
const extensions = process.env["SPAR_SERVER_EXTENSIONS"] ?? "../.build/server-extensions";
process.env["SPAR_FIXTURE_SERVER"] = `http://127.0.0.1:${fixturePort}`;
process.env["SPAR_SPLIT_SERVER"] = `http://127.0.0.1:${splitPort}`;
process.env["SPAR_SPLIT_BAR_SERVER"] = `http://127.0.0.1:${splitBarPort}`;
process.env["SPAR_ROUTES_SERVER"] = `http://127.0.0.1:${routesPort}`;
process.env["SPAR_BINS_SERVER"] = `http://127.0.0.1:${binsPort}`;
process.env["SPAR_SUBMIT_SERVER"] = `http://127.0.0.1:${submitPort}`;
process.env["SPAR_SEARCH_SERVER"] = `http://127.0.0.1:${searchPort}`;
process.env["SPAR_PDF_SERVER"] = `http://127.0.0.1:${pdfPort}`;
process.env["SPAR_SCROLL_SERVER"] = `http://127.0.0.1:${scrollPort}`;
process.env["SPAR_MATH_SERVER"] = `http://127.0.0.1:${mathPort}`;
process.env["SPAR_MATH_LAYOUT_SERVER"] = `http://127.0.0.1:${mathLayoutPort}`;
process.env["SPAR_SIGNIN_SERVER"] = `http://127.0.0.1:${signInPort}`;
process.env["SPAR_EXAMPLE_SERVERS"] = JSON.stringify({
  Workspace: `http://127.0.0.1:${port}`,
  Atlas: `http://127.0.0.1:${atlasPort}`,
});

export default defineConfig({
  testDir: "browser",
  testMatch: [
    "workspace.spec.ts",
    "server.spec.ts",
    "server-extensions.spec.ts",
    "server-desktop.spec.ts",
    "server-menubar.spec.ts",
    "server-files.spec.ts",
    "server-assets.spec.ts",
    "server-openurl.spec.ts",
    "server-timezone.spec.ts",
    "server-drag.spec.ts",
    "server-fragment.spec.ts",
    "server-submit.spec.ts",
    "server-search.spec.ts",
    "server-pdf.spec.ts",
    "server-scroll.spec.ts",
    "server-math.spec.ts",
    "server-math-layout.spec.ts",
  ],
  forbidOnly: Boolean(process.env["CI"]),
  reporter: process.env["CI"] ? "github" : "list",
  // A failing test keeps its trace (each step's DOM snapshot, events, console and network),
  // which CI uploads with the test results; `npx playwright show-trace` opens it.
  use: { trace: "retain-on-failure" },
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
  webServer: [
    {
      // A short reconnect window, so a test can outlast it, yet longer than the page's retries
      // take to reach their 3.75 s try (browser/server.spec.ts), however long a slow browser
      // keeps the line down before it's restored.
      command: `${bin}/WorkspaceServer --port ${port} --reconnect-window 6`,
      url: `http://127.0.0.1:${port}/`,
      reuseExistingServer: !process.env["CI"],
      stdout: "pipe",
      stderr: "pipe",
    },
    {
      command: `${bin}/AtlasServer --port ${atlasPort} --extensions ${extensions}`,
      url: `http://127.0.0.1:${atlasPort}/`,
      reuseExistingServer: !process.env["CI"],
      stdout: "pipe",
      stderr: "pipe",
    },
    {
      // A server with a sign-in (browser/server.spec.ts): its pages are for signed-in clients.
      command: `${bin}/ServerFixture --port ${signInPort} --sign-in --lock`,
      url: `http://127.0.0.1:${signInPort}/sign-in`,
      reuseExistingServer: !process.env["CI"],
      stdout: "pipe",
      stderr: "pipe",
    },
    {
      // A desktop app's windows (browser/server-desktop.spec.ts), everyone anonymous.
      command: `${bin}/ServerFixture --port ${fixturePort} --open --lock`,
      url: `http://127.0.0.1:${fixturePort}/`,
      reuseExistingServer: !process.env["CI"],
      stdout: "pipe",
      stderr: "pipe",
    },
    {
      // A split view whose columns are padded stacks, under the page's menu bar (browser/server-menubar.spec.ts).
      command: `${bin}/ServerFixture --port ${splitPort} --open --split`,
      url: `http://127.0.0.1:${splitPort}/`,
      reuseExistingServer: !process.env["CI"],
      stdout: "pipe",
      stderr: "pipe",
    },
    {
      // The same, with the page's menu bar shown.
      command: `${bin}/ServerFixture --port ${splitBarPort} --open --split --menu-bar`,
      url: `http://127.0.0.1:${splitBarPort}/`,
      reuseExistingServer: !process.env["CI"],
      stdout: "pipe",
      stderr: "pipe",
    },
    {
      // A card and five bins, four of which refuse it (browser/server-drag.spec.ts).
      command: `${bin}/ServerFixture --port ${binsPort} --open --bins`,
      url: `http://127.0.0.1:${binsPort}/`,
      reuseExistingServer: !process.env["CI"],
      stdout: "pipe",
      stderr: "pipe",
    },
    {
      // A stack of routes in a path, which the address bar's fragment can change (browser/server-fragment.spec.ts).
      command: `${bin}/ServerFixture --port ${routesPort} --open --stack`,
      url: `http://127.0.0.1:${routesPort}/`,
      reuseExistingServer: !process.env["CI"],
      stdout: "pipe",
      stderr: "pipe",
    },
    {
      // Text fields that submit with Return (browser/server-submit.spec.ts).
      command: `${bin}/ServerFixture --port ${submitPort} --open --submit`,
      url: `http://127.0.0.1:${submitPort}/`,
      reuseExistingServer: !process.env["CI"],
      stdout: "pipe",
      stderr: "pipe",
    },
    {
      // A search field with results below it, whose own closure and container's action run on Return (browser/server-search.spec.ts).
      command: `${bin}/ServerFixture --port ${searchPort} --open --search`,
      url: `http://127.0.0.1:${searchPort}/`,
      reuseExistingServer: !process.env["CI"],
      stdout: "pipe",
      stderr: "pipe",
    },
    {
      // A PDF viewer showing a file on the server's disk (browser/server-pdf.spec.ts).
      command: `${bin}/ServerFixture --port ${pdfPort} --open --pdf`,
      url: `http://127.0.0.1:${pdfPort}/`,
      reuseExistingServer: !process.env["CI"],
      stdout: "pipe",
      stderr: "pipe",
    },
    {
      // A scroll view whose position the app follows and sets (browser/server-scroll.spec.ts).
      command: `${bin}/ServerFixture --port ${scrollPort} --open --scroll`,
      url: `http://127.0.0.1:${scrollPort}/`,
      reuseExistingServer: !process.env["CI"],
      stdout: "pipe",
      stderr: "pipe",
    },
    {
      // Formulas and diagrams under the server's content security policy (browser/server-math.spec.ts).
      command: `${bin}/ServerFixture --port ${mathPort} --open --math`,
      url: `http://127.0.0.1:${mathPort}/`,
      reuseExistingServer: !process.env["CI"],
      stdout: "pipe",
      stderr: "pipe",
    },
    {
      // A sidebar beside a scrolling column of wide diagrams and formulas (browser/server-math-layout.spec.ts).
      command: `${bin}/ServerFixture --port ${mathLayoutPort} --open --math-layout`,
      url: `http://127.0.0.1:${mathLayoutPort}/`,
      reuseExistingServer: !process.env["CI"],
      stdout: "pipe",
      stderr: "pipe",
    },
  ],
});
