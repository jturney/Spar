import { expect, type Page, test } from "@playwright/test";
import { emulatePlatform } from "./harness.ts";

/**
 * A diagram and a formula far wider than their column, in a scrolling column beside a sidebar: they
 * scroll inside their own boxes and the page never gets wider than the window, on a fresh load
 * and after moving to another document. Run against the fixture server's `--math-layout` page.
 */

const server =
  process.env["SPAR_MATH_LAYOUT_SERVER"] ?? "http://127.0.0.1:8781";

/** What the page's width and the wide views' boxes are. */
const measure = (page: Page) =>
  page.evaluate(() => {
    const diagram = document.querySelector(
      "spar-diagrams-mermaid",
    ) as HTMLElement;
    const svg = diagram.shadowRoot?.querySelector("svg") as SVGSVGElement;
    const math = document.querySelector("spar-math-tex") as HTMLElement;
    const column = diagram.parentElement as HTMLElement;
    return {
      view: window.innerWidth,
      page: document.documentElement.scrollWidth,
      scrolledX: window.scrollX,
      column: column.clientWidth,
      diagramBox: diagram.clientWidth,
      diagramScrolls: diagram.scrollWidth > diagram.clientWidth + 1,
      svg: svg.getBoundingClientRect().width,
      natural: svg.viewBox.baseVal.width,
      mathBox: math.clientWidth,
      mathScrolls: math.scrollWidth > math.clientWidth + 1,
    };
  });

const ready = (page: Page) =>
  page.waitForFunction(
    () =>
      document
        .querySelector("spar-diagrams-mermaid")
        ?.shadowRoot?.querySelector("svg .node") != null &&
      document.querySelector("spar-math-tex .katex") != null,
  );

async function check(page: Page): Promise<void> {
  await ready(page);
  await page.evaluate(() => document.fonts.ready.then(() => undefined));
  // Let the observers settle: nothing may change after this.
  await expect
    .poll(async () => (await measure(page)).diagramScrolls)
    .toBe(true);
  const first = await measure(page);
  expect(first.natural * 0.75).toBeGreaterThan(first.column);
  expect(first.page).toBe(first.view);
  expect(first.scrolledX).toBe(0);
  expect(first.diagramBox).toBeLessThanOrEqual(first.column);
  expect(Math.abs(first.svg - first.natural * 0.75)).toBeLessThan(1);
  expect(first.mathScrolls).toBe(true);
  expect(first.mathBox).toBeLessThanOrEqual(first.column);
  await page.waitForTimeout(500);
  expect(await measure(page)).toEqual(first);
}

test("wide views in a scrolling column beside a sidebar don't widen the page, on load and after navigating", async ({
  page,
}) => {
  await emulatePlatform(page, "MacIntel");
  await page.setViewportSize({ width: 878, height: 700 });
  await page.goto(`${server}/`);
  await expect(
    page.getByText("Short document", { exact: true }).first(),
  ).toBeVisible();
  await check(page);

  await page.getByRole("button", { name: "Other document" }).click();
  await expect(
    page.getByText("Other document", { exact: true }).last(),
  ).toBeVisible();
  await check(page);
  await page.getByRole("button", { name: "Short document" }).click();
  await check(page);
});
