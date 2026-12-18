import { expect, type Page, test } from "@playwright/test";
import { emulatePlatform } from "./harness.ts";

/**
 * Submitting a search field on a server: Return runs the field's own closure, and the action of a
 * container, with the results below already rendered. Run against the fixture server's
 * `--search` page.
 */

const server = process.env["SPAR_SEARCH_SERVER"] ?? "http://127.0.0.1:8777";

async function open(page: Page): Promise<void> {
  await emulatePlatform(page, "MacIntel");
  await page.goto(`${server}/`);
  await expect(page.getByText("Opened: nothing")).toBeVisible();
}

test("on a server, Return in a search field with results runs its closure", async ({ page }) => {
  await open(page);
  const find = page.getByRole("searchbox", { name: "Find", exact: true });
  await find.focus();
  await page.keyboard.type("al");
  await expect(page.getByText("Result alpha")).toBeVisible();
  await expect(page.getByText("Result beta")).toHaveCount(0);
  await page.keyboard.press("Enter");
  await expect(page.getByText(/^Opened: /)).toHaveText("Opened: al");
});

test("on a server, Return right after typing runs the closure with the whole text", async ({ page }) => {
  await open(page);
  const find = page.getByRole("searchbox", { name: "Find", exact: true });
  await find.focus();
  await page.keyboard.type("alp");
  await page.keyboard.press("Enter");
  await expect(page.getByText(/^Opened: /)).toHaveText("Opened: alp");
});

test("on a server, a search field's closure and its container's action both run", async ({ page }) => {
  await open(page);
  const other = page.getByRole("searchbox", { name: "Other", exact: true });
  await other.focus();
  await page.keyboard.type("zz");
  await page.keyboard.press("Enter");
  await expect(page.getByText(/^Both: /)).toHaveText("Both: own:zz, container");
});
