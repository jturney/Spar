import { expect, type Page, test } from "@playwright/test";

/**
 * The address bar's fragment on a server, end to end: a page showing a stack of routes keeps its
 * path in the URL's fragment, and a change of the fragment alone (the browser doesn't reload)
 * opens the screen it names. Run against the fixture server's stack of screens (`--stack`).
 */

const server = process.env["SPAR_ROUTES_SERVER"] ?? "http://127.0.0.1:8775";
const encoded = (path: unknown) => `#/${encodeURIComponent(JSON.stringify(path))}`;

async function open(page: Page, fragment = "#/[]"): Promise<void> {
  await page.goto(`${server}/${fragment}`);
  await expect(page.getByRole("button", { name: "Pop screen" })).toBeVisible();
}

test("setting the hash opens the screen it names, and Back returns to the root", async ({ page }) => {
  await open(page);
  await page.evaluate((hash) => (location.hash = hash), encoded([{ doc: "x" }]));
  await expect(page.getByText("Screen x")).toBeVisible();
  await expect(page.getByText("Root screen")).toBeHidden();
  await page.goBack();
  await expect(page.getByText("Root screen")).toBeVisible();
  await expect(page.getByText("Screen x")).toBeHidden();
  await page.goForward();
  await expect(page.getByText("Screen x")).toBeVisible();
});

test("an address changed in the bar, with only the fragment different, opens the screen", async ({ page }) => {
  await open(page);
  await page.goto(`${server}/${encoded([{ doc: "x" }])}`);
  await expect(page.getByText("Screen x")).toBeVisible();
  expect(await page.evaluate(() => performance.getEntriesByType("navigation").length)).toBe(1);
  await page.goBack();
  await expect(page.getByText("Root screen")).toBeVisible();
});

test("a link pushed from the page still adds its entry after a typed fragment", async ({ page }) => {
  await open(page);
  await page.evaluate((hash) => (location.hash = hash), encoded([{ doc: "x" }]));
  await expect(page.getByText("Screen x")).toBeVisible();
  await page.goBack();
  await page.getByRole("button", { name: "Open a" }).click();
  await expect(page.getByText("Screen a")).toBeVisible();
  await page.goBack();
  await expect(page.getByText("Root screen")).toBeVisible();
});

test("a fragment the app can't read leaves the screen, and the URL goes back to the current path", async ({ page }) => {
  await open(page);
  await page.getByRole("button", { name: "Open a" }).click();
  await expect(page.getByText("Screen a")).toBeVisible();
  const shown = await page.evaluate(() => location.hash);
  await page.evaluate(() => (location.hash = "#/%5Bnot%20json"));
  await expect.poll(() => page.evaluate(() => location.hash)).toBe(shown);
  await expect(page.getByText("Screen a")).toBeVisible();
});

test("a screen built hidden behind a deep link scrolls in onAppear when it is first shown", async ({ page }) => {
  await open(page, encoded([{ doc: "a" }, { doc: "b" }]));
  await expect(page.getByText("Screen b")).toBeVisible();
  await page.getByRole("button", { name: "Pop screen" }).click();
  await expect(page.getByText("Screen a")).toBeVisible();
  await expect(page.getByText("End of a")).toBeInViewport();
  await expect(page.getByText("Line 1 of a", { exact: true })).not.toBeInViewport();
});
