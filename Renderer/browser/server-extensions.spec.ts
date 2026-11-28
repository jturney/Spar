import { expect, test } from "@playwright/test";
import { openExample } from "./harness.ts";

/**
 * Atlas on a Spar server, whose Stamps extension runs there too, as a signed helper beside the
 * page's session: the card renders in the app's slot, and its events reach the app. Run by
 * `npm run test:server`.
 */

test("Atlas on a server: a city's card comes from the Stamps extension on the server, and its stamps reach the app", async ({ page }) => {
  const problems = await openExample(page, "Atlas", "Choose a city");
  await page.getByRole("button", { name: "Kyoto" }).click();
  const card = page.locator(".spar-extension");
  await expect(card).toContainText("Passport: Kyoto");
  await expect(page.getByText("Not stamped yet")).toBeVisible();
  // The slot is the 120 points its frame gives it, whatever the card shows.
  expect((await card.boundingBox())?.height).toBe(120);

  await card.getByRole("button", { name: "Stamp" }).click();
  await expect(card).toContainText("Stamped once");
  await expect(page.getByText("Stamped for Kyoto")).toBeVisible();

  // Another city's screen opens a new instance, from the same helper.
  await page.getByRole("button", { name: "Lisbon" }).click();
  await expect(card).toContainText("Passport: Lisbon");
  await card.getByRole("button", { name: "Stamp" }).click();
  await expect(page.getByText("Stamped for Lisbon")).toBeVisible();
  expect(problems).toEqual([]);
});

test("Atlas on a server: the extension's card survives a dropped connection", async ({ page }) => {
  let routes: { page: import("@playwright/test").WebSocketRoute; server: import("@playwright/test").WebSocketRoute }[] = [];
  await page.routeWebSocket(/\/session/, (route) => {
    routes.push({ page: route, server: route.connectToServer() });
  });
  const problems = await openExample(page, "Atlas", "Choose a city");
  await page.getByRole("button", { name: "Kyoto" }).click();
  const card = page.locator(".spar-extension");
  await expect(card).toContainText("Passport: Kyoto");

  for (const { page: pageSide, server } of routes.splice(0)) {
    await server.close({ code: 4000 });
    await pageSide.close({ code: 4000 });
  }
  // The page reconnects, and the instance's session carries on through it; the click waits in
  // the page meanwhile.
  await card.getByRole("button", { name: "Stamp" }).click();
  await expect(card).toContainText("Stamped once", { timeout: 10_000 });
  await expect(page.getByText("Stamped for Kyoto")).toBeVisible();
  expect(problems).toEqual([]);
});
