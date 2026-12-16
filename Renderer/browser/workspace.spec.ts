import { expect, type Page, test } from "@playwright/test";
import { emulatePlatform, openExample } from "./harness.ts";

/**
 * Walks the Workspace example, built by `npm run example -- Workspace`, as a user would: the
 * sidebar and its search, a station's service form, the edit sheet, the readings table, the
 * charts, navigation and its history, deep links, and adding and removing stations.
 */

async function openStation(page: Page, name: string): Promise<void> {
  await page.locator(".spar-split-sidebar").getByRole("option", { name, exact: true }).click();
  await expect(page.getByRole("heading", { name }).or(page.getByText(name, { exact: true }).nth(1))).toBeVisible();
  await expect(page.getByText("1440 hourly readings")).toBeVisible();
}

const temperatures = (page: Page) =>
  page.getByRole("grid").getByRole("row").locator("[role=gridcell]:nth-child(2)").allInnerTexts();

const degrees = (text: string) => Number(text.replace(/[^\d.-]/g, ""));


// Shortcuts are tested as on a Mac, whatever the runner: a page's platform decides whether a
// shortcut's .command is ⌘ or Ctrl.
test.beforeEach(async ({ page }) => {
  await emulatePlatform(page, "MacIntel");
});

test("Workspace: the sidebar's search narrows the stations, and a station opens its screen", async ({ page }) => {
  const problems = await openExample(page, "Workspace", "Choose a station");
  const sidebar = page.locator(".spar-split-sidebar");
  await expect(sidebar.getByRole("option")).toHaveCount(12);
  // The search matches names and regions.
  await sidebar.getByRole("textbox", { name: "Search stations" }).fill("kestrel");
  await expect(sidebar.getByRole("option")).toHaveText(["Kestrel Ridge"]);
  await sidebar.getByRole("textbox", { name: "Search stations" }).fill("zzz");
  await expect(sidebar.getByRole("option")).toHaveCount(0);
  await expect(sidebar.getByText("No station matches “zzz”.")).toBeVisible();
  await sidebar.getByRole("textbox", { name: "Search stations" }).fill("");
  await expect(sidebar.getByRole("option")).toHaveCount(12);

  await openStation(page, "Basalt Gap");
  await expect(page).toHaveTitle("Basalt Gap");
  expect(problems).toEqual([]);
});

test("Workspace: the service form checks its fields", async ({ page }) => {
  const problems = await openExample(page, "Workspace", "Choose a station");
  await openStation(page, "Basalt Gap");
  const target = page.getByRole("textbox", { name: "Uptime target" });
  await target.fill("120");
  await target.blur();
  await expect(target).toHaveAccessibleDescription("At most 100%");
  await target.fill("97.5");
  await target.blur();
  await expect(target).toHaveAccessibleDescription("");
  expect(problems).toEqual([]);
});

test("Workspace: the edit sheet holds unsaved changes against Escape, and Save renames the station", async ({ page }) => {
  const problems = await openExample(page, "Workspace", "Choose a station");
  await openStation(page, "Basalt Gap");
  await page.keyboard.press("Meta+KeyE");
  const sheet = page.getByRole("dialog");
  await expect(sheet).toBeVisible();
  const name = sheet.getByRole("textbox", { name: "Name" });
  await expect(name).toHaveValue("Basalt Gap");
  await name.fill("Basalt Gap North");
  await page.keyboard.press("Escape");
  await expect(sheet).toBeVisible();
  await sheet.getByRole("button", { name: "Save" }).click();
  await expect(sheet).toHaveCount(0);
  await expect(page.locator(".spar-split-sidebar").getByRole("option", { name: "Basalt Gap North" })).toBeVisible();
  await expect(page).toHaveTitle("Basalt Gap North");
  expect(problems).toEqual([]);
});

test("Workspace: the readings sort by temperature and keep their selection", async ({ page }) => {
  const problems = await openExample(page, "Workspace", "Choose a station");
  await openStation(page, "Cinder Flats");
  const grid = page.getByRole("grid");
  const first = grid.getByRole("row").nth(1);
  await first.click();
  const picked = await first.locator("[role=gridcell]").first().innerText();
  await expect(page.getByText(/^1 selected, with/)).toBeVisible();

  await grid.getByRole("columnheader", { name: "Temperature" }).click();
  await expect(grid.getByRole("columnheader", { name: "Temperature" })).toHaveAttribute("aria-sort", "ascending");
  const ascending = (await temperatures(page)).map(degrees);
  expect(ascending.length).toBeGreaterThan(5);
  expect([...ascending].sort((a, b) => a - b)).toEqual(ascending);

  await grid.getByRole("columnheader", { name: "Temperature" }).click();
  await expect(grid.getByRole("columnheader", { name: "Temperature" })).toHaveAttribute("aria-sort", "descending");
  const descending = (await temperatures(page)).map(degrees);
  expect([...descending].sort((a, b) => b - a)).toEqual(descending);
  // The selection is the reading, wherever the sort puts it.
  await expect(page.getByText(/^1 selected, with/)).toBeVisible();
  await grid.getByRole("columnheader", { name: "Time" }).click();
  await expect(grid.getByRole("row", { selected: true }).locator("[role=gridcell]").first()).toHaveText(picked);
  expect(problems).toEqual([]);
});

test("Workspace: the chart reads by keyboard, and its data is a table", async ({ page }) => {
  const problems = await openExample(page, "Workspace", "Choose a station");
  await openStation(page, "Dune Reach");
  const chart = page.getByRole("figure", { name: "Daily high and low, °C" });
  await chart.locator(".spar-chart-plot").focus();
  await page.keyboard.press("Home");
  await expect(chart.locator("[aria-live]")).toHaveText(/^Mar 1: High -?\d+(\.\d)?, Low -?\d+(\.\d)?$/);
  await chart.getByRole("button", { name: "Show data" }).click();
  const table = chart.getByRole("table");
  await expect(table.getByRole("row")).toHaveCount(61);
  await expect(table.getByRole("columnheader")).toHaveText(["Day", "High", "Low"]);
  expect(problems).toEqual([]);
});

test("Workspace: a piece of the field kit moves between places by mouse and by keyboard", async ({ page }) => {
  const problems = await openExample(page, "Workspace", "Choose a station");
  await page.getByRole("link", { name: "Field kit" }).or(page.getByRole("button", { name: "Field kit" })).click();
  const van = page.getByRole("group", { name: "In the van" });
  const depot = page.getByRole("group", { name: "At the depot" });
  const pieces = (place: typeof van) => place.locator("[data-spar-drag]").allInnerTexts();
  await expect(van.locator("[data-spar-drag]")).toHaveText(["Rain gauge", "Anemometer", "Spare battery"]);

  // By mouse: the page highlights the place at once, and Swift hears that it is targeted.
  const gauge = (await van.getByText("Rain gauge", { exact: true }).boundingBox())!;
  const target = (await depot.boundingBox())!;
  await page.mouse.move(gauge.x + gauge.width / 2, gauge.y + gauge.height / 2);
  await page.mouse.down();
  await page.mouse.move(target.x + target.width / 2, target.y + target.height / 2, { steps: 10 });
  await expect(depot).toHaveClass(/spar-drop-targeted/);
  await expect(depot.getByText("Drop to keep it here")).toBeVisible();
  await page.mouse.up();
  await expect(depot.locator("[data-spar-drag]")).toHaveText(["Solar panel", "Data logger", "Rain gauge"]);
  expect(await pieces(van)).toEqual(["Anemometer", "Spare battery"]);
  await expect(depot.getByText("Drop to keep it here")).toHaveCount(0);
  await expect(page.locator(".spar-drop-targeted, .spar-dragging, .spar-drag-preview")).toHaveCount(0);

  // By keyboard: pick up, choose the van, drop.
  await depot.locator("[data-spar-drag]", { hasText: "Solar panel" }).focus();
  await page.keyboard.press("Space");
  await page.keyboard.press("ArrowDown");
  await expect(van).toHaveClass(/spar-drop-targeted/);
  await page.keyboard.press("Enter");
  await expect(van.locator("[data-spar-drag]")).toHaveText(["Anemometer", "Spare battery", "Solar panel"]);
  await expect(page.locator("[aria-live=polite]")).toHaveText("Dropped on In the van.");
  // The piece is a new element in its new place, and the focus went there with it.
  await expect(van.locator("[data-spar-drag]", { hasText: "Solar panel" })).toBeFocused();
  expect(problems).toEqual([]);
});

test("Workspace: a full van refuses another piece, says why at once, and a release on it moves nothing", async ({ page }) => {
  const problems = await openExample(page, "Workspace", "Choose a station");
  await page.getByRole("link", { name: "Field kit" }).or(page.getByRole("button", { name: "Field kit" })).click();
  const van = page.getByRole("group", { name: "In the van" });
  const depot = page.getByRole("group", { name: "At the depot" });
  await expect(van.locator("[data-spar-drag]")).toHaveText(["Rain gauge", "Anemometer", "Spare battery"]);

  // By mouse: as soon as the drag starts, the full van shows that it refuses the panel.
  const panel = (await depot.getByText("Solar panel", { exact: true }).boundingBox())!;
  await page.mouse.move(panel.x + panel.width / 2, panel.y + panel.height / 2);
  await page.mouse.down();
  await page.mouse.move(panel.x + panel.width / 2 + 10, panel.y + panel.height / 2 + 10, { steps: 4 });
  await expect(van).toHaveClass(/spar-drop-refused/);
  await expect(van).toHaveAttribute("aria-description", "The van holds 3 pieces");
  await expect(van.getByText("The van holds 3 pieces")).toBeVisible();
  await expect(depot).not.toHaveClass(/spar-drop-refused/);
  const target = (await van.boundingBox())!;
  await page.mouse.move(target.x + target.width / 2, target.y + target.height / 2, { steps: 10 });
  await expect(van).toHaveClass(/spar-drop-targeted/);
  await page.mouse.up();
  await expect(van.locator("[data-spar-drag]")).toHaveText(["Rain gauge", "Anemometer", "Spare battery"]);
  await expect(depot.locator("[data-spar-drag]")).toHaveText(["Solar panel", "Data logger"]);
  await expect(page.locator(".spar-drop-refused, .spar-drop-targeted, .spar-dragging, .spar-drag-preview")).toHaveCount(0);
  await expect(van.getByText("The van holds 3 pieces")).toHaveCount(0);
  await expect(van).not.toHaveAttribute("aria-description");

  // By keyboard: the van is announced as refusing, and Enter on it drops nothing.
  await depot.locator("[data-spar-drag]", { hasText: "Data logger" }).focus();
  await page.keyboard.press("Space");
  await expect(van).toHaveClass(/spar-drop-refused/);
  await page.keyboard.press("ArrowDown");
  const live = page.locator("[aria-live=polite]");
  await expect(live).toHaveText("In the van, refused: The van holds 3 pieces, drop place 1 of 2");
  await page.keyboard.press("Enter");
  await expect(live).toHaveText("Not dropped. In the van, refused: The van holds 3 pieces.");
  await expect(depot.locator("[data-spar-drag]")).toHaveText(["Solar panel", "Data logger"]);

  // Once a piece leaves the van, it takes one again.
  await van.locator("[data-spar-drag]", { hasText: "Spare battery" }).focus();
  await page.keyboard.press("Space");
  await page.keyboard.press("ArrowDown");
  await page.keyboard.press("ArrowDown");
  await expect(depot).toHaveClass(/spar-drop-targeted/);
  await page.keyboard.press("Enter");
  await expect(depot.locator("[data-spar-drag]")).toHaveText(["Solar panel", "Data logger", "Spare battery"]);
  await depot.locator("[data-spar-drag]", { hasText: "Solar panel" }).focus();
  await page.keyboard.press("Space");
  await page.keyboard.press("ArrowDown");
  await expect(van).not.toHaveClass(/spar-drop-refused/);
  await page.keyboard.press("Enter");
  await expect(van.locator("[data-spar-drag]")).toHaveText(["Rain gauge", "Anemometer", "Solar panel"]);
  expect(problems).toEqual([]);
});

test("Workspace: rainfall is a screen of its own, with history and a deep link", async ({ page }) => {
  const problems = await openExample(page, "Workspace", "Choose a station");
  await openStation(page, "Elk Hollow");
  await page.getByRole("link", { name: "Rainfall" }).or(page.getByRole("button", { name: "Rainfall" })).click();
  await expect(page.getByText("Rainfall at Elk Hollow", { exact: true })).toBeVisible();
  await expect(page.getByRole("figure", { name: "Daily rainfall, mm" }).locator(".spar-chart-marks rect")).toHaveCount(60);
  const link = new URL(page.url()).hash;
  expect(link).not.toBe("");

  await page.goBack();
  await expect(page.getByText("1440 hourly readings")).toBeVisible();
  await page.goForward();
  await expect(page.getByText("Rainfall at Elk Hollow", { exact: true })).toBeVisible();

  // The same place, opened fresh from its link.
  const fresh = await page.context().newPage();
  const freshProblems = await openExample(fresh, "Workspace", "Rainfall at Elk Hollow", link);
  await fresh.close();
  expect(problems).toEqual([]);
  expect(freshProblems).toEqual([]);
});

test("Workspace: shortcuts add a station and remove it after confirming", async ({ page }) => {
  const problems = await openExample(page, "Workspace", "Choose a station");
  const sidebar = page.locator(".spar-split-sidebar");
  await page.keyboard.press("Alt+Meta+KeyN");
  const sheet = page.getByRole("dialog");
  await expect(sheet.getByRole("textbox", { name: "Name" })).toHaveValue("New Station 1");
  await sheet.getByRole("textbox", { name: "Name" }).fill("Osprey Cove");
  await sheet.getByRole("button", { name: "Save" }).click();
  await expect(sidebar.getByRole("option", { name: "Osprey Cove" })).toBeVisible();
  await expect(sidebar.getByRole("option")).toHaveCount(13);

  await page.keyboard.press("Meta+Backspace");
  const confirm = page.getByRole("alertdialog", { name: "Remove Osprey Cove?" });
  await expect(confirm).toBeVisible();
  await confirm.getByRole("button", { name: "Remove" }).click();
  await expect(sidebar.getByRole("option", { name: "Osprey Cove" })).toHaveCount(0);
  await expect(page.getByText("Choose a station")).toBeVisible();
  expect(problems).toEqual([]);
});

test("Workspace: the page's menu bar holds the Station menu, which follows the selection", async ({ page }) => {
  const problems = await openExample(page, "Workspace", "Choose a station");
  const bar = page.getByRole("menubar");
  await expect(bar).toBeVisible();
  // The bar covers nothing: the sidebar and the detail start below it.
  const barBottom = ((await bar.boundingBox())?.y ?? 0) + ((await bar.boundingBox())?.height ?? 0);
  for (const text of ["Stations", "Choose a station"]) {
    const top = (await page.getByText(text, { exact: true }).first().boundingBox())?.y ?? 0;
    expect(top).toBeGreaterThanOrEqual(barBottom);
  }
  // The app's own menus, and Debug in a debug build: the browser has its own File, Edit and
  // history.
  await expect(bar.getByRole("button").first()).toHaveText("Station");
  for (const name of ["File", "Edit", "Go", "Window"]) {
    await expect(bar.getByRole("button", { name, exact: true })).toHaveCount(0);
  }
  const station = bar.getByRole("button", { name: "Station" });
  await station.click();
  const menu = page.getByRole("menu");
  await expect(menu).toBeVisible();
  await expect(menu.getByRole("menuitem")).toHaveText([/^New Station/, /^Edit Station…/, /^Remove Station…/]);
  await expect(menu.getByRole("menuitem", { name: /^Edit Station…/ })).toHaveAttribute("aria-disabled", "true");
  await page.keyboard.press("Escape");
  await expect(menu).toBeHidden();

  // With a station chosen, its commands name it and are available.
  await openStation(page, "Basalt Gap");
  await station.click();
  await expect(menu.getByRole("menuitem", { name: /^Edit Basalt Gap…/ })).not.toHaveAttribute("aria-disabled", "true");

  // Choosing New Station opens the sheet, as its shortcut does.
  await menu.getByRole("menuitem", { name: /^New Station/ }).click();
  await expect(menu).toBeHidden();
  await expect(page.getByRole("dialog").getByRole("textbox", { name: "Name" })).toHaveValue("New Station 1");
  expect(problems).toEqual([]);
});

for (const scheme of ["light", "dark"] as const) {
  test(`Workspace: a station's screen, ${scheme}`, async ({ page }) => {
    await page.emulateMedia({ colorScheme: scheme, reducedMotion: "reduce" });
    await page.setViewportSize({ width: 1280, height: 860 });
    const problems = await openExample(page, "Workspace", "Choose a station");
    await openStation(page, "Basalt Gap");
    await page.evaluate(() => document.fonts.ready);
    await expect(page).toHaveScreenshot(`workspace-${scheme}.png`);
    expect(problems).toEqual([]);
  });
}

// The Wasm page and a server's page share the layout: the server's page.css restyles the divider
// between a split's columns, and must leave the sidebar's content as wide as the Wasm page's, so
// the sidebar's fields end on the same pixel in both and the baselines are shared.
test("Workspace: the sidebar's content is as wide on a server's page as on the Wasm page", async ({ page }) => {
  await page.setViewportSize({ width: 1280, height: 860 });
  const problems = await openExample(page, "Workspace", "Choose a station");
  const width = await page.locator(".spar-split-sidebar").evaluate((sidebar) => sidebar.clientWidth);
  const field = await page.getByPlaceholder("Search stations").boundingBox();
  // 240 px of sidebar, less the divider's 1 px, which a server draws as the detail's shadow.
  expect(width).toBe(239);
  expect(field === null ? 0 : field.x + field.width).toBe(223);
  expect(problems).toEqual([]);
});
