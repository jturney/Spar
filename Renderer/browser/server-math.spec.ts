import { expect, type Page, test } from "@playwright/test";
import { emulatePlatform } from "./harness.ts";

/**
 * Formulas and diagrams on a server, end to end: the fixture server's `--math` page draws KaTeX
 * and Mermaid in the page under the server's content security policy, serves the plugins'
 * stylesheet, fonts and chunks from their nested paths, and tells the app, once, about TeX and
 * Mermaid source the page can't read.
 *
 * WebKit runs with the policy bypassed here (`playwright.server.config.ts`), so what it can't do
 * under the policy is checked by `math-diagrams.spec.ts`, which enforces it in both engines.
 */

const server = process.env["SPAR_MATH_SERVER"] ?? "http://127.0.0.1:8780";

/** Opens the page, collecting every content security policy violation it raises. */
async function open(page: Page): Promise<() => Promise<string[]>> {
  await emulatePlatform(page, "MacIntel");
  await page.addInitScript(() => {
    const violations: string[] = [];
    (window as unknown as { violations: string[] }).violations = violations;
    document.addEventListener("securitypolicyviolation", (event) => {
      violations.push(`${event.effectiveDirective} ${event.blockedURI} ${event.sample}`);
    });
  });
  await page.goto(`${server}/`);
  await expect(page.getByText("Notation", { exact: true })).toBeVisible();
  return () => page.evaluate(() => (window as unknown as { violations: string[] }).violations);
}

const drawn = (page: Page) =>
  page.waitForFunction(
    () =>
      document.querySelectorAll("spar-math-tex .katex").length === 3 &&
      document.querySelector("spar-diagrams-mermaid")?.shadowRoot?.querySelector("svg .node") != null,
  );

test("the page draws math and a flowchart under the server's policy", async ({ page }) => {
  const violations = await open(page);
  const requested: string[] = [];
  page.on("request", (request) => requested.push(new URL(request.url()).pathname));
  await page.reload();
  await drawn(page);
  await page.evaluate(() => document.fonts.ready.then(() => undefined));
  expect(await violations()).toEqual([]);
  expect(requested).toContain("/plugins/math.js");
  expect(requested).toContain("/plugins/math.css");
  expect(requested.some((path) => /^\/plugins\/math\/KaTeX_.*\.woff2$/.test(path))).toBe(true);
  expect(requested.some((path) => /^\/plugins\/diagrams\/.*\.js$/.test(path))).toBe(true);

  const look = await page.evaluate(() => {
    const svg = document.querySelector("spar-diagrams-mermaid")?.shadowRoot?.querySelector("svg") as SVGSVGElement;
    const node = svg.querySelector(".node rect, .node polygon, .node path") as SVGElement;
    const rule = document.querySelector("spar-math-tex .frac-line") as HTMLElement;
    return { fill: getComputedStyle(node).fill, text: svg.textContent, rule: getComputedStyle(rule).borderBottomWidth };
  });
  expect(look.fill).not.toBe("rgb(0, 0, 0)");
  expect(look.text).toContain("Review");
  expect(parseFloat(look.rule)).toBeGreaterThan(0);
  await expect(page.getByText("Told: nothing", { exact: true })).toBeVisible();
});

test("a plugin's stylesheet, fonts and chunks are served with their types and the page's policy", async ({ page, request }) => {
  await open(page);
  const list = (await (await request.get(`${server}/plugins.json`)).json()) as Record<string, string>;
  // Only a plugin's script is a plugin; its stylesheet, fonts and chunks go with it.
  expect(Object.keys(list).sort()).toEqual(expect.arrayContaining(["charts", "diagrams", "math"]));
  expect(list["math"]).toBe("/plugins/math.js");
  expect(Object.values(list).every((path) => /^\/plugins\/[A-Za-z0-9_-]+\.js$/.test(path))).toBe(true);

  const css = await request.get(`${server}/plugins/math.css`);
  expect(css.headers()["content-type"]).toMatch(/^text\/css/);
  const sheet = await css.text();
  const font = /url\("?\.\/(math\/[^")]+\.woff2)"?\)/.exec(sheet)?.[1] ?? "";
  expect(font).toMatch(/^math\/KaTeX_/);
  const fontResponse = await request.get(`${server}/plugins/${font}`);
  expect(fontResponse.status()).toBe(200);
  expect(fontResponse.headers()["content-type"]).toBe("font/woff2");

  const script = await (await request.get(`${server}/plugins/diagrams.js`)).text();
  const chunk = /"\.\/(diagrams\/[A-Za-z0-9_-]+\.js)"/.exec(script)?.[1] ?? "";
  expect(chunk).toMatch(/^diagrams\//);
  const chunkResponse = await request.get(`${server}/plugins/${chunk}`);
  expect(chunkResponse.status()).toBe(200);
  expect(chunkResponse.headers()["content-type"]).toMatch(/^text\/javascript/);
  expect(chunkResponse.headers()["content-security-policy"]).toContain("style-src 'self'");

  for (const path of ["/plugins/diagrams/../server.html", "/plugins/diagrams/x/y.js", "/plugins/diagrams/missing.js", "/plugins/diagrams/", "/plugins/math/KaTeX_Main-Regular.txt"]) {
    expect((await request.get(`${server}${path}`)).status(), path).toBe(404);
  }
});

test("display math wider than the window scrolls in its own box and doesn't widen the page", async ({ page }) => {
  await page.setViewportSize({ width: 420, height: 800 });
  const violations = await open(page);
  await drawn(page);
  await page.evaluate(() => document.fonts.ready.then(() => undefined));
  const sizes = await page.evaluate(() => {
    const wide = [...document.querySelectorAll("spar-math-tex")].find((element) => element.scrollWidth > element.clientWidth);
    return {
      scrolls: wide !== undefined,
      client: wide?.clientWidth ?? 0,
      page: document.documentElement.scrollWidth,
      view: document.documentElement.clientWidth,
    };
  });
  expect(sizes.scrolls).toBe(true);
  expect(sizes.client).toBeLessThanOrEqual(420);
  expect(sizes.page).toBe(sizes.view);
  expect(await violations()).toEqual([]);
});

test("source the page can't read shows nothing and the app is told once for each", async ({ page }) => {
  await open(page);
  await drawn(page);
  await page.getByRole("button", { name: "Break the source" }).click();
  const told = page.getByText(/^Told: tex: KaTeX parse error.* \| mermaid: .+/);
  await expect(told).toBeVisible();
  await expect(page.locator("spar-math-tex .katex")).toHaveCount(2);
  expect(await page.evaluate(() => document.querySelector("spar-diagrams-mermaid")?.shadowRoot?.childElementCount)).toBe(0);
  const text = (await told.textContent()) ?? "";
  expect(text.split(" | ")).toHaveLength(2);

  // Breaking it again changes nothing, so nothing is told again.
  await page.getByRole("button", { name: "Break the source" }).click();
  await page.waitForTimeout(300);
  expect(await told.textContent()).toBe(text);

  await page.getByRole("button", { name: "Fix the source" }).click();
  await drawn(page);
  expect(await told.textContent()).toBe(text);
});

test("until the modules load, the page shows each source as the app sent it, muted and monospaced, and the drawing replaces it", async ({ page }) => {
  let release: () => void = () => undefined;
  const gate = new Promise<void>((resolve) => (release = resolve));
  await page.route(/\/plugins\/(math|diagrams)\.js$/, async (route) => {
    await gate;
    await route.continue();
  });
  await emulatePlatform(page, "MacIntel");
  await page.goto(`${server}/`);
  await expect(page.getByText("Notation", { exact: true })).toBeVisible();
  const formula = page.locator("spar-math-tex").first().locator(".spar-text");
  const diagram = page.locator("spar-diagrams-mermaid .spar-text");
  await expect(formula).toHaveText(String.raw`x = \frac{-b \pm \sqrt{b^2 - 4ac}}{2a}`);
  await expect(diagram).toBeVisible();
  expect(await page.locator("spar-math-tex .katex").count()).toBe(0);

  // Design tokens only: the secondary text color and the monospaced family; the diagram's line breaks are kept.
  for (const text of [formula, diagram]) {
    const look = await text.evaluate((element) => {
      const root = getComputedStyle(document.documentElement);
      const probe = document.createElement("span");
      probe.style.color = root.getPropertyValue("--spar-color-text-secondary");
      document.body.append(probe);
      const secondary = getComputedStyle(probe).color;
      probe.remove();
      const style = getComputedStyle(element);
      return { color: style.color, secondary, family: getComputedStyle(element.querySelector(".spar-run-mono") ?? element).fontFamily, mono: root.getPropertyValue("--spar-font-family-mono").trim() };
    });
    expect(look.color).toBe(look.secondary);
    // Engines write the same list with and without quotes and line breaks.
    const plain = (list: string) => list.replace(/["\s]+/g, "");
    expect(plain(look.family)).toBe(plain(look.mono));
  }
  const lines = await diagram.evaluate((element) => ({ white: getComputedStyle(element).whiteSpace, height: element.getBoundingClientRect().height, line: parseFloat(getComputedStyle(element).lineHeight) }));
  expect(lines.white).toBe("pre-wrap");
  expect(lines.height).toBeGreaterThan(lines.line * 3.5);
  const selected = await diagram.evaluate((element) => {
    window.getSelection()?.selectAllChildren(element);
    return window.getSelection()?.toString();
  });
  expect(selected).toBe("flowchart LR\n  A[Draft] --> B{Review}\n  B -->|yes| C[Done]\n  B -->|no| A");

  release();
  await drawn(page);
  await expect(formula).toBeHidden();
  await expect(diagram).toBeHidden();
});
