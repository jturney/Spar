import { expect, type Page, test } from "@playwright/test";

/**
 * URLs a session's app opens (docs/protocol.md, "Opening a URL"), in a browser and in the
 * desktop app a page is in. Run against the fixture server (`Tests/ServerFixture`), whose Links
 * section opens an address per button and shows what it was told.
 */

const fixture = process.env["SPAR_FIXTURE_SERVER"] ?? "http://127.0.0.1:8770";

/** Opens the fixture server's page, collecting the problems it reports. */
async function openFixture(page: Page): Promise<string[]> {
  const problems: string[] = [];
  page.on("console", (message) => {
    if (message.type() === "error" || message.type() === "warning") {
      problems.push(`${message.type()}: ${message.text()}`);
    }
  });
  page.on("pageerror", (error) => problems.push(`page error: ${error.message}`));
  await page.goto(`${fixture}/`);
  await expect(page.getByText("No link opened")).toBeVisible();
  return problems;
}

/** Keeps the docs address from leaving the machine: the new tab is answered locally. */
async function serveDocs(page: Page): Promise<void> {
  await page.context().route("https://docs.example/**", (route) => route.fulfill({ contentType: "text/html", body: "<title>Docs</title>docs" }));
}

test("a click makes the session open a new tab through the page, and the session learns it opened", async ({ page }) => {
  await serveDocs(page);
  const problems = await openFixture(page);
  const popup = page.waitForEvent("popup");
  await page.getByRole("button", { name: "Help address" }).click();
  const tab = await popup;
  await tab.waitForLoadState();
  expect(tab.url()).toBe("https://docs.example/help");
  expect(await tab.evaluate(() => window.opener)).toBeNull();
  await expect(page.getByText("https://docs.example/help opened: true")).toBeVisible();
  expect(page.context().pages()).toHaveLength(2);
  expect(problems).toEqual([]);
});

test("a file address, or any other scheme, opens nothing and the session is told so", async ({ page }) => {
  const problems = await openFixture(page);
  await page.getByRole("button", { name: "File address" }).click();
  await expect(page.getByText("file:///etc/hosts opened: false")).toBeVisible();
  await page.getByRole("button", { name: "Custom address" }).click();
  await expect(page.getByText("slack://open opened: false")).toBeVisible();
  expect(page.context().pages()).toHaveLength(1);
  expect(problems).toEqual([]);
});

test("a page in a desktop app hands the address to the app, with no tab opened, and tells the session the app's answer", async ({ page }) => {
  await serveDocs(page);
  const problems: string[] = [];
  page.on("pageerror", (error) => problems.push(`page error: ${error.message}`));
  // The desktop app's bridge, which these tests stand in for.
  await page.addInitScript(() => {
    const posted: unknown[] = [];
    (globalThis as { posted?: unknown[] }).posted = posted;
    (globalThis as { sparDesktop?: unknown }).sparDesktop = {
      version: 1,
      platform: "linux",
      menus: false,
      windows: true,
      openURL: true,
      post: (message: string) => posted.push(JSON.parse(message)),
    };
  });
  await page.goto(`${fixture}/`);
  await expect(page.getByText("No link opened")).toBeVisible();
  const requests = async () =>
    (await page.evaluate(() => (globalThis as unknown as { posted: Record<string, unknown>[] }).posted))
      .filter((message) => "openURL" in message)
      .map((message) => message["openURL"]);

  await page.getByRole("button", { name: "Help address" }).click();
  await expect.poll(requests).toEqual([{ id: 1, url: "https://docs.example/help" }]);
  // The page opens no tab itself, and the session waits for the app.
  expect(page.context().pages()).toHaveLength(1);
  await expect(page.getByText("No link opened")).toBeVisible();
  const answer = (message: unknown) =>
    page.evaluate((sent) => (globalThis as unknown as { sparDesktop: { receive: (message: unknown) => void } }).sparDesktop.receive(sent), message);
  await answer({ urlAnswer: { id: 1, opened: true } });
  await expect(page.getByText("https://docs.example/help opened: true")).toBeVisible();

  // The app's refusal is passed on.
  await page.getByRole("button", { name: "Mail address" }).click();
  await expect.poll(requests).toHaveLength(2);
  await answer({ urlAnswer: { id: 2, opened: false } });
  await expect(page.getByText("mailto:help@docs.example opened: false")).toBeVisible();

  // A file is on the server's machine, never the user's: the page doesn't even ask the app.
  await page.getByRole("button", { name: "File address" }).click();
  await expect(page.getByText("file:///etc/hosts opened: false")).toBeVisible();
  expect(await requests()).toHaveLength(2);
  expect(problems).toEqual([]);
});
