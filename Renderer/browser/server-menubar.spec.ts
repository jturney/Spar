import { expect, type Page, test } from "@playwright/test";

/**
 * The page's menu bar on a server, in a browser tab. The bar is fixed at the top, so a shown bar
 * must be cleared by the app's content and a split view's columns, and a hidden one (the default
 * in a browser, where the app opts in with `.browserMenuBar(.visible)`) must draw nothing. Run
 * against the fixture server with a split view of padded stacks (`--split`), whose debug build
 * puts a Debug menu in the bar.
 */

const hiddenBar = process.env["SPAR_SPLIT_SERVER"] ?? "http://127.0.0.1:8772";
const shownBar = process.env["SPAR_SPLIT_BAR_SERVER"] ?? "http://127.0.0.1:8773";

async function open(page: Page, server: string): Promise<void> {
  await page.setViewportSize({ width: 1400, height: 860 });
  await page.goto(`${server}/`);
  await expect(page.getByText("Detail title", { exact: true })).toBeVisible();
}

/** The top of each piece of the app's content. */
async function tops(page: Page): Promise<Record<string, number>> {
  const result: Record<string, number> = {};
  for (const name of ["Sidebar button", "Sidebar text", "Detail title", "Detail text"]) {
    result[name] = (await page.getByText(name, { exact: true }).boundingBox())?.y ?? 0;
  }
  return result;
}

test("a shown menu bar is cleared by a split view's columns", async ({ page }) => {
  await open(page, shownBar);
  const bar = page.getByRole("menubar");
  await expect(bar).toBeVisible();
  const box = await bar.boundingBox();
  const barBottom = (box?.y ?? 0) + (box?.height ?? 0);
  expect(barBottom).toBeGreaterThan(0);
  for (const [name, top] of Object.entries(await tops(page))) {
    expect(top, name).toBeGreaterThanOrEqual(barBottom);
  }
});

test("a hidden menu bar draws nothing, and the split view's columns start at the top", async ({ page }) => {
  await open(page, hiddenBar);
  // It stays in the page for its shortcuts, with no box.
  await expect(page.locator(".spar-menubar")).toHaveCount(1);
  await expect(page.locator(".spar-menubar")).toBeHidden();
  const split = await page.locator(".spar-split").boundingBox();
  expect(split?.y).toBe(0);
  // Content sits where its padding puts it, not below a bar's room.
  const first = await tops(page);
  expect(first["Sidebar button"]).toBeLessThan(40);
  expect(first["Detail title"]).toBeLessThan(40);
});
