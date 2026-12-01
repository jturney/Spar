import { existsSync, readFileSync } from "node:fs";
import { extname } from "node:path";
import { fileURLToPath } from "node:url";
import { expect, type Locator, type Page, test } from "@playwright/test";
import { build } from "esbuild";
import { fixture } from "./harness.ts";

/**
 * `.labelsHidden()`, from `Tests/VisualFixtures/labels-hidden.bin`: the label of a control is not
 * drawn and takes no room, and is still the control's accessible name.
 */

const dist = new URL("../dist/", import.meta.url);

const page = `<!doctype html>
<html>
  <head>
    <meta charset="utf-8">
    <link rel="stylesheet" href="/spar.css">
    <style>body { margin: 0; background-color: var(--spar-color-bg); }</style>
  </head>
  <body>
    <div id="root"></div>
    <script type="module">
      import { Renderer } from "/spar-renderer.js";
      window.SparRenderer = Renderer;
    </script>
  </body>
</html>`;

const types: Record<string, string> = {
  ".js": "text/javascript; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".woff2": "font/woff2",
};

/** The Forms plugin's renderer, bundled from its source the way the real build does. */
async function formsPlugin(): Promise<string> {
  const result = await build({
    entryPoints: [fileURLToPath(new URL("../src/plugins/forms.ts", import.meta.url))],
    bundle: true,
    write: false,
    format: "esm",
    target: "es2022",
  });
  return result.outputFiles[0]?.text ?? "";
}

async function open(browserPage: Page): Promise<void> {
  const forms = await formsPlugin();
  await browserPage.route("http://spar.test/**", async (route) => {
    const path = new URL(route.request().url()).pathname;
    if (path === "/") {
      await route.fulfill({ contentType: "text/html", body: page });
    } else if (path === "/plugins/forms.js") {
      await route.fulfill({ contentType: "text/javascript", body: forms });
    } else {
      const file = fileURLToPath(new URL(`.${path}`, dist));
      const type = types[extname(file)];
      if (type === undefined || !existsSync(file)) {
        await route.fulfill({ status: 404 });
      } else {
        await route.fulfill({ contentType: type, body: readFileSync(file) });
      }
    }
  });
  await browserPage.goto("http://spar.test/");
  await browserPage.waitForFunction(() => "SparRenderer" in window);
  const messages = await browserPage.evaluate((frame) => {
    const root = document.getElementById("root") as HTMLElement;
    const sent: string[] = [];
    const Renderer = (window as unknown as {
      SparRenderer: new (options: object) => { receive(frame: Uint8Array): unknown[] };
    }).SparRenderer;
    new Renderer({
      root,
      send: (message: string) => sent.push(message),
      plugins: { forms: "/plugins/forms.js" },
    }).receive(new Uint8Array(frame));
    return sent;
  }, [...fixture("VisualFixtures/labels-hidden.bin")]);
  expect(messages).toEqual([]);
  await browserPage.evaluate(() => document.fonts.ready);
  // The fields are built once the plugin has loaded.
  await expect(browserPage.locator("spar-forms-number .spar-field-input")).toHaveCount(9);
}

async function size(locator: Locator): Promise<{ width: number; height: number }> {
  const box = await locator.boundingBox();
  if (box === null) {
    throw new Error("no box");
  }
  return { width: box.width, height: box.height };
}

/** The field element holding the label's text, and its input. */
function field(browserPage: Page, label: string): { host: Locator; input: Locator; label: Locator } {
  const host = browserPage.locator("spar-forms-number, spar-forms-date").filter({
    has: browserPage.locator(".spar-field-label", { hasText: new RegExp(`^${label}$`) }),
  });
  return { host, input: host.locator("input"), label: host.locator(".spar-field-label") };
}

test.use({ colorScheme: "light", viewport: { width: 900, height: 900 } });
test.beforeEach(async ({ page: browserPage }) => open(browserPage));

for (const [shown, hidden] of [
  ["Shown currency", "Hidden currency"],
  ["Shown percent", "Hidden percent"],
  ["Shown number", "Hidden number"],
  ["Shown date", "Hidden date"],
] as const) {
  test(`${hidden}: the label takes no room and is still the field's name`, async ({ page }) => {
    const visible = field(page, shown);
    const gone = field(page, hidden);
    // With no message the field is its input alone; the labeled one is its label, its input and
    // its reserved message line, one gap apart.
    const input = await size(gone.input);
    const gap = await gone.host.evaluate((element) => parseFloat(getComputedStyle(element).rowGap));
    const reserved = await size(visible.host.locator(".spar-field-message"));
    expect(gap).toBeGreaterThan(0);
    expect(reserved.height).toBeGreaterThan(8);
    expect((await size(gone.host)).height).toBe(input.height);
    expect((await size(visible.input)).height).toBe(input.height);
    const drawn = await size(visible.label);
    expect(drawn.height).toBeGreaterThan(8);
    expect((await size(visible.host)).height).toBe(drawn.height + input.height + reserved.height + 2 * gap);
    // The label is clipped to a point, so nothing of it is drawn.
    const label = await size(gone.label);
    expect(label.width).toBeLessThanOrEqual(1);
    expect(label.height).toBeLessThanOrEqual(1);
    expect(await gone.label.evaluate((element) => getComputedStyle(element).clipPath)).toBe("inset(50%)");
    // It is not display: none, so it still names the input.
    await expect(gone.input).toHaveAccessibleName(hidden);
    await expect(visible.input).toHaveAccessibleName(shown);
  });
}

test("a toggle without its title is the switch alone, still named by it", async ({ page }) => {
  const visible = page.getByRole("switch", { name: "Shown toggle" });
  const hidden = page.getByRole("switch", { name: "Hidden toggle" });
  await expect(hidden).toHaveAccessibleName("Hidden toggle");
  const gone = await size(hidden);
  const shown = await size(visible);
  const metrics = await hidden.evaluate((element) => {
    const root = getComputedStyle(document.documentElement);
    return {
      switchWidth: parseFloat(root.getPropertyValue("--spar-switch-width")),
      height: parseFloat(root.getPropertyValue("--spar-control-height")),
      title: (() => {
        const range = document.createRange();
        range.selectNodeContents(element);
        return range.getBoundingClientRect().width;
      })(),
    };
  });
  expect(gone.width).toBe(metrics.switchWidth);
  expect(gone.height).toBe(metrics.height);
  expect(shown.height).toBe(metrics.height);
  expect(shown.width).toBeGreaterThan(gone.width + 40);
  expect(metrics.title).toBe(0);
  // It still works: the switch is the control.
  await expect(hidden).toHaveAttribute("aria-checked", "true");
});

test("a checkbox without its title is the box alone", async ({ page }) => {
  const hidden = page.getByRole("checkbox", { name: "Hidden checkbox" });
  await expect(hidden).toHaveAccessibleName("Hidden checkbox");
  expect((await size(hidden)).width).toBe(16);
});

test("a stepper without its title is its two buttons, still named by it", async ({ page }) => {
  const visible = page.getByRole("group", { name: "Shown stepper" });
  const hidden = page.getByRole("group", { name: "Hidden stepper" });
  const gone = await size(hidden);
  const shown = await size(visible);
  const buttons = await hidden.getByRole("button").evaluateAll((all) => all.map((button) => button.getBoundingClientRect().width));
  expect(gone.width).toBe(buttons.reduce((sum, width) => sum + width, 0));
  expect(gone.height).toBe(shown.height);
  expect(shown.width).toBeGreaterThan(gone.width + 20);
  const title = hidden.locator(".spar-stepper-title");
  expect((await size(title)).width).toBeLessThanOrEqual(1);
  await expect(hidden.getByRole("button", { name: "Increase Hidden stepper" })).toBeVisible();
});

test("controls that draw no label keep their names, and their size", async ({ page }) => {
  const shown = await size(page.getByRole("textbox", { name: "Shown text" }));
  const hidden = page.getByRole("textbox", { name: "Hidden text" });
  expect(await size(hidden)).toEqual(shown);
  await expect(hidden).toHaveAttribute("placeholder", "Hidden text");
  await expect(page.locator("input[type=password]")).toHaveAccessibleName("Hidden secure");
  await expect(page.getByRole("searchbox", { name: "Hidden search" })).toBeVisible();
  await expect(page.getByRole("slider", { name: "Hidden slider" })).toBeVisible();
  await expect(page.getByRole("button", { name: "Hidden menu: a" })).toBeVisible();
  await expect(page.getByRole("radiogroup", { name: "Hidden segments" })).toBeVisible();
});

test("on a container, it reaches the controls inside", async ({ page }) => {
  const currency = field(page, "Inside currency");
  expect((await size(currency.host)).height).toBe((await size(currency.input)).height);
  await expect(currency.input).toHaveAccessibleName("Inside currency");
  const toggle = page.getByRole("switch", { name: "Inside toggle" });
  expect((await size(toggle)).width).toBe(36);
  const stepper = page.getByRole("group", { name: "Inside stepper" });
  expect((await size(stepper.locator(".spar-stepper-title"))).width).toBeLessThanOrEqual(1);
  // The controls outside it are untouched.
  expect((await size(field(page, "Shown currency").label)).width).toBeGreaterThan(40);
});

test("a table row with a hidden label is as tall as the field alone", async ({ page }) => {
  const groceries = field(page, "Groceries");
  const rent = field(page, "Rent");
  const input = await size(groceries.input);
  expect((await size(rent.input)).height).toBe(input.height);
  const grid = page.locator(".spar-grid");
  // Each row is its input, the control height, and the rows are one gap of 8 apart.
  const controlHeight = await page.evaluate(() => parseFloat(getComputedStyle(document.documentElement).getPropertyValue("--spar-control-height")));
  expect(controlHeight).toBe(32);
  expect(input.height).toBe(controlHeight);
  expect((await size(groceries.host)).height).toBe(controlHeight);
  expect((await size(grid)).height).toBe(controlHeight * 2 + 8);
  // The category text and its field share the row.
  const text = await page.locator(".spar-grid :not(label):text-is(\"Groceries\")").boundingBox();
  const box = await groceries.input.boundingBox();
  expect(Math.abs((text?.y ?? 0) + (text?.height ?? 0) / 2 - ((box?.y ?? 0) + (box?.height ?? 0) / 2))).toBeLessThan(input.height / 2);
  await expect(groceries.input).toHaveAccessibleName("Groceries");
});

test("a hidden-label field grows to show a message, and a labeled one is unchanged", async ({ page }) => {
  const gone = field(page, "Hidden currency");
  const visible = field(page, "Shown currency");
  const before = (await size(gone.host)).height;
  const labeled = (await size(visible.host)).height;
  const gap = await gone.host.evaluate((element) => parseFloat(getComputedStyle(element).rowGap));
  for (const host of [gone.host, visible.host]) {
    await host.evaluate((element) => element.setAttribute("message", "Enter an amount"));
  }
  const message = gone.host.locator(".spar-field-message");
  await expect(message).toBeVisible();
  await expect(message).toHaveText("Enter an amount");
  const line = (await size(message)).height;
  expect(line).toBeGreaterThan(8);
  expect((await size(gone.host)).height).toBe(before + gap + line);
  // The labeled field already had the line, so a message changes nothing about its height.
  expect((await size(visible.host)).height).toBe(labeled);
  // Taking the message away returns the hidden-label field to its input.
  await gone.host.evaluate((element) => element.removeAttribute("message"));
  await expect(message).toBeHidden();
  expect((await size(gone.host)).height).toBe(before);
});
