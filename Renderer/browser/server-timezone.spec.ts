import { expect, test } from "@playwright/test";

/**
 * The viewer's time zone on a Spar server: the page reports its zone in `hello`, a view reads it
 * as `@Environment(\.timeZone)` and the session as `ServerSession.timeZone`, and a change the
 * page notices when its window gets the focus or its tab becomes visible reaches both. Run against
 * the fixture server (`Tests/ServerFixture`), whose page shows both zones.
 */

const fixture = process.env["SPAR_FIXTURE_SERVER"] ?? "http://127.0.0.1:8770";

test.describe("a page in Tokyo", () => {
  test.use({ timezoneId: "Asia/Tokyo" });

  test("the view and the session see the page's zone from the start", async ({ page }) => {
    await page.goto(`${fixture}/`);
    await expect(page.getByText("View zone Asia/Tokyo", { exact: true })).toBeVisible();
    await expect(page.getByText("Session zone Asia/Tokyo", { exact: true })).toBeVisible();
  });
});

test.describe("a page in New York", () => {
  test.use({ timezoneId: "America/New_York" });

  test("the view shows the zone the context set", async ({ page }) => {
    await page.goto(`${fixture}/`);
    await expect(page.getByText("View zone America/New_York", { exact: true })).toBeVisible();
  });
});

test.describe("a page whose zone changes while it is open", () => {
  // Only Chromium can move a page's zone after it has loaded, through the DevTools protocol;
  // Playwright fixes a WebKit context's zone when it is made.
  test("a new zone is noticed on focus and when the tab becomes visible", async ({ page, context, browserName }) => {
    test.skip(browserName !== "chromium", "only Chromium can change an open page's zone");
    // The zone is set through the protocol, not the context's `timezoneId`, which fixes it for
    // the page's life.
    const session = await context.newCDPSession(page);
    await session.send("Emulation.setTimezoneOverride", { timezoneId: "Europe/Paris" });
    await page.goto(`${fixture}/`);
    await expect(page.getByText("View zone Europe/Paris", { exact: true })).toBeVisible();

    await session.send("Emulation.setTimezoneOverride", { timezoneId: "Australia/Sydney" });
    // A browser has no event for it: nothing changes until the page looks again.
    await page.waitForTimeout(300);
    await expect(page.getByText("View zone Europe/Paris", { exact: true })).toBeVisible();

    await page.evaluate(() => window.dispatchEvent(new Event("focus")));
    await expect(page.getByText("View zone Australia/Sydney", { exact: true })).toBeVisible();
    await expect(page.getByText("Session zone Australia/Sydney", { exact: true })).toBeVisible();

    await session.send("Emulation.setTimezoneOverride", { timezoneId: "America/Sao_Paulo" });
    await page.evaluate(() => document.dispatchEvent(new Event("visibilitychange")));
    await expect(page.getByText("View zone America/Sao_Paulo", { exact: true })).toBeVisible();
    await expect(page.getByText("Session zone America/Sao_Paulo", { exact: true })).toBeVisible();
  });
});
