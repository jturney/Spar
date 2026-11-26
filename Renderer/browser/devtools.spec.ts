import { existsSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { expect, type Page, test } from "@playwright/test";
import { build } from "esbuild";

/**
 * The graph inspector's panel in real browsers, from a fixed snapshot as Swift sends it, with
 * no Swift at all: its look in light and dark, its tree's keyboard, and its events.
 */

const css = new URL("../../Sources/SparNative/Web/", import.meta.url);

function view(id: string, name: string, renders: number, children: object[] = [], extra: object = {}) {
  return { id, name, kind: "view", renders, lastPass: renders > 0 ? 6 : 0, reasons: [], states: [], environment: [], children, ...extra };
}

function element(id: string, name: string, node: number, children: object[] = []) {
  return { id, name, kind: "element", element: node, renders: 0, lastPass: 0, reasons: [], states: [], environment: [], children };
}

const snapshot = {
  pass: 9,
  tree: [
    view("1.0", "InboxApp", 2, [
      element("2.0", "VStack", 2, [
        view("3.0", "Toolbar", 0, [element("4.0", "Button", 3)]),
        view("5.0", "MessageList", 6, [
          element("6.0", "VStack", 5, [
            view("7.0", "MessageRow", 12, [element("8.0", "Text", 7)], {
              reasons: ["@State isRead changed"],
              states: ["MessageRow.isRead"],
              environment: ["colorScheme"],
            }),
            view("9.0", "MessageRow", 9, [element("10.0", "Text", 9)]),
          ]),
        ], { reasons: ["its parent re-rendered"], states: ["InboxApp.filter"] }),
      ]),
    ]),
  ],
  types: [
    { name: "MessageRow", renders: 21 },
    { name: "MessageList", renders: 6 },
    { name: "InboxApp", renders: 2 },
  ],
  log: [
    { pass: 9, view: "MessageRow", node: "7.0", reasons: ["@State isRead changed"] },
    { pass: 8, view: "MessageList", node: "5.0", reasons: ["its parent re-rendered"] },
    { pass: 8, view: "InboxApp", node: "1.0", reasons: ["@State filter changed"] },
  ],
};

const page = `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><link rel="stylesheet" href="/spar.css">
<style>body { margin: 0; background: var(--spar-color-bg); color: var(--spar-color-text); font-family: var(--spar-font-family); }</style></head>
<body>
  <spar-devtools-inspector></spar-devtools-inspector>
  <script type="module">
    import "/devtools.js";
    const panel = document.querySelector("spar-devtools-inspector");
    window.events = [];
    for (const kind of ["spar-reset", "spar-close"]) {
      panel.addEventListener(kind, () => window.events.push(kind));
    }
    panel.snapshot = ${JSON.stringify(JSON.stringify(snapshot))};
    window.ready = true;
  </script>
</body></html>`;

async function open(browserPage: Page): Promise<string[]> {
  const result = await build({
    entryPoints: [fileURLToPath(new URL("../src/plugins/devtools.ts", import.meta.url))],
    bundle: true,
    write: false,
    format: "esm",
    target: "es2022",
  });
  const script = result.outputFiles[0]?.text ?? "";
  const problems: string[] = [];
  browserPage.on("pageerror", (error) => problems.push(error.message));
  browserPage.on("console", (message) => {
    if (message.type() === "error" || message.type() === "warning") {
      problems.push(message.text());
    }
  });
  await browserPage.route("https://spar.test/**", async (route) => {
    const path = new URL(route.request().url()).pathname;
    if (path === "/") {
      await route.fulfill({ contentType: "text/html", body: page });
    } else if (path === "/devtools.js") {
      await route.fulfill({ contentType: "text/javascript", body: script });
    } else if (existsSync(fileURLToPath(new URL(`.${path}`, css)))) {
      await route.fulfill({ path: fileURLToPath(new URL(`.${path}`, css)) });
    } else {
      await route.fulfill({ status: 404 });
    }
  });
  await browserPage.goto("https://spar.test/");
  await browserPage.waitForFunction(() => "ready" in window);
  await browserPage.evaluate(() => document.fonts.ready);
  return problems;
}

for (const scheme of ["light", "dark"] as const) {
  test(`the inspector panel, ${scheme}`, async ({ page: browserPage }) => {
    await browserPage.emulateMedia({ colorScheme: scheme, reducedMotion: "reduce" });
    await browserPage.setViewportSize({ width: 800, height: 820 });
    const problems = await open(browserPage);
    await expect(browserPage.locator("spar-devtools-inspector")).toHaveScreenshot(`devtools-${scheme}.png`);
    expect(problems).toEqual([]);
  });
}

test("the most rendered views come first, with the selected view's reads and reasons", async ({ page: browserPage }) => {
  const problems = await open(browserPage);
  const panel = browserPage.getByRole("complementary", { name: "Graph inspector" });
  await expect(panel.locator(".spar-devtools-count .spar-devtools-name")).toHaveText(["MessageRow", "MessageList", "InboxApp"]);
  await panel.getByRole("treeitem", { name: /MessageRow/ }).first().click();
  const details = panel.locator(".spar-devtools-details");
  await expect(details).toContainText("12, last in pass 6");
  await expect(details).toContainText("@State isRead changed");
  await expect(details).toContainText("@State MessageRow.isRead");
  await expect(details).toContainText("environment colorScheme");
  expect(problems).toEqual([]);
});

test("the tree works from the keyboard, as the ARIA tree pattern does", async ({ page: browserPage }) => {
  const problems = await open(browserPage);
  const tree = browserPage.getByRole("tree", { name: "Views" });
  const selected = tree.locator('[aria-selected="true"]');
  await tree.getByRole("treeitem").first().click();
  await expect(selected).toContainText("InboxApp");
  await browserPage.keyboard.press("ArrowDown");
  await expect(selected).toContainText("VStack");
  await expect(selected).toBeFocused();
  // Left closes an open row, then moves to its parent.
  await browserPage.keyboard.press("ArrowLeft");
  await expect(selected).toHaveAttribute("aria-expanded", "false");
  await expect(tree.getByRole("treeitem")).toHaveCount(2);
  await browserPage.keyboard.press("ArrowLeft");
  await expect(selected).toContainText("InboxApp");
  await browserPage.keyboard.press("ArrowLeft");
  await expect(tree.getByRole("treeitem")).toHaveCount(1);
  // Right opens a closed row, then moves to its first child.
  await browserPage.keyboard.press("ArrowRight");
  await expect(tree.getByRole("treeitem")).toHaveCount(2);
  await browserPage.keyboard.press("ArrowRight");
  await expect(selected).toContainText("VStack");
  await browserPage.keyboard.press("ArrowRight");
  await expect(tree.getByRole("treeitem")).toHaveCount(10);
  await browserPage.keyboard.press("End");
  await expect(selected).toContainText("Text");
  await expect(selected).toHaveAttribute("aria-level", "6");
  await browserPage.keyboard.press("Home");
  await expect(selected).toContainText("InboxApp");
  expect(problems).toEqual([]);
});

test("Reset counts and Close go to Swift; a new snapshot keeps the selection and focus", async ({ page: browserPage }) => {
  const problems = await open(browserPage);
  const panel = browserPage.getByRole("complementary", { name: "Graph inspector" });
  await panel.getByRole("button", { name: "Reset counts" }).click();
  await panel.getByRole("button", { name: "Close the graph inspector" }).click();
  expect(await browserPage.evaluate(() => (window as unknown as { events: string[] }).events)).toEqual(["spar-reset", "spar-close"]);

  const row = panel.getByRole("treeitem", { name: /MessageList/ });
  await row.click();
  await browserPage.evaluate(() => {
    const element = document.querySelector("spar-devtools-inspector") as HTMLElement & { snapshot: string };
    const next = JSON.parse(element.snapshot) as { pass: number };
    next.pass = 10;
    element.snapshot = JSON.stringify(next);
  });
  await expect(panel.getByRole("treeitem", { name: /MessageList/ })).toHaveAttribute("aria-selected", "true");
  await expect(panel.getByRole("treeitem", { name: /MessageList/ })).toBeFocused();
  expect(problems).toEqual([]);
});
