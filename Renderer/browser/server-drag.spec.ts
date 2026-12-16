import { expect, type Locator, type Page, test } from "@playwright/test";

/**
 * Drag and drop on a server, end to end: the page runs the drag, the session's Swift judges the
 * card against each bin as the drag starts, and the page shows the refusals it sends back. Run
 * against the fixture server's bins (`--bins`): a card on a shelf above five bins, of which only
 * Bin 3 takes it; the others refuse it, each with a reason of its own. Each bin's caption is
 * what its `onDropState` was last told, so it shows what Swift heard.
 */

const server = process.env["SPAR_BINS_SERVER"] ?? "http://127.0.0.1:8774";

async function open(page: Page): Promise<void> {
  await page.setViewportSize({ width: 1000, height: 600 });
  await page.goto(`${server}/`);
  await expect(page.getByText("Bin 5", { exact: true })).toBeVisible();
}

const bin = (page: Page, name: string) => page.locator(`[data-spar-drop][aria-label="${name}"]`);
const card = (page: Page) => page.locator("[data-spar-drag]", { hasText: "Card A" });
const names = ["Bin 1", "Bin 2", "Bin 3", "Bin 4", "Bin 5"];

async function center(locator: Locator): Promise<{ x: number; y: number }> {
  const box = await locator.boundingBox();
  expect(box).not.toBeNull();
  return { x: box!.x + box!.width / 2, y: box!.y + box!.height / 2 };
}

/** Presses the card and moves the mouse past the threshold, over no bin; leaves the button down. */
async function pickUp(page: Page): Promise<void> {
  const from = await center(card(page));
  await page.mouse.move(from.x, from.y);
  await page.mouse.down();
  await page.mouse.move(from.x + 60, from.y + 10, { steps: 4 });
  await expect(card(page)).toHaveClass(/spar-dragging/);
}

test("on a server, every refusing bin shows its own reason as the drag starts, and a release on one drops nothing", async ({ page }) => {
  await open(page);
  for (const name of names) {
    await expect(bin(page, name)).toContainText("Idle");
  }
  await pickUp(page);
  // Before the pointer comes over any bin, Swift has judged them all, and the page shows it.
  for (const name of names) {
    if (name === "Bin 3") {
      await expect(bin(page, name)).toContainText("Takes it");
      await expect(bin(page, name)).not.toHaveClass(/spar-drop-refused/);
      await expect(bin(page, name)).not.toHaveAttribute("aria-description");
    } else {
      await expect(bin(page, name)).toContainText(`${name} is full`);
      await expect(bin(page, name)).toHaveClass(/spar-drop-refused/);
      await expect(bin(page, name)).toHaveAttribute("aria-description", `${name} is full`);
    }
  }
  await expect(page.locator(".spar-drop-refused")).toHaveCount(4);

  const second = await center(bin(page, "Bin 2"));
  await page.mouse.move(second.x, second.y, { steps: 8 });
  await expect(bin(page, "Bin 2")).toHaveClass(/spar-drop-targeted/);
  await expect(bin(page, "Bin 2")).toContainText("No: Bin 2 is full");
  await page.mouse.up();
  // Nothing dropped: the card is still on the shelf, and every bin is idle again.
  await expect(page.locator(".spar-drop-refused, .spar-drop-targeted, .spar-dragging")).toHaveCount(0);
  for (const name of names) {
    await expect(bin(page, name)).toContainText("Idle");
  }
  await expect(bin(page, "Bin 2").locator("[data-spar-drag]")).toHaveCount(0);
  await expect(card(page)).toBeVisible();
});

test("on a server, the bin that takes the card gets it", async ({ page }) => {
  await open(page);
  await pickUp(page);
  await expect(page.locator(".spar-drop-refused")).toHaveCount(4);
  const third = await center(bin(page, "Bin 3"));
  await page.mouse.move(third.x, third.y, { steps: 8 });
  await expect(bin(page, "Bin 3")).toContainText("Drop here");
  await page.mouse.up();
  await expect(bin(page, "Bin 3").locator("[data-spar-drag]")).toHaveText(["Card A"]);
  await expect(bin(page, "Bin 3")).toContainText("Idle");
});

test("on a server, the keyboard hears a bin's refusal and Enter on it drops nothing", async ({ page }) => {
  await open(page);
  await card(page).focus();
  await page.keyboard.press("Space");
  await expect(page.locator(".spar-drop-refused")).toHaveCount(4);
  await page.keyboard.press("ArrowDown");
  const live = page.locator("[aria-live=polite]");
  await expect(live).toHaveText("Bin 1, refused: Bin 1 is full, drop place 1 of 5");
  await page.keyboard.press("Enter");
  await expect(live).toHaveText("Not dropped. Bin 1, refused: Bin 1 is full.");
  await expect(bin(page, "Bin 1")).toContainText("Idle");
  await expect(bin(page, "Bin 1").locator("[data-spar-drag]")).toHaveCount(0);
  await expect(card(page)).toBeFocused();
});
