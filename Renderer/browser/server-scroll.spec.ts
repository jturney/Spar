import { expect, type Page, test } from "@playwright/test";
import { emulatePlatform } from "./harness.ts";

/**
 * A scroll view's position on a server: the page works out the chapter at the top while the user
 * scrolls and sends the server one message for each change, Swift's binding follows it, and
 * setting the binding on the server scrolls the page. Run against the fixture server's `--scroll`
 * page.
 */

const server = process.env["SPAR_SCROLL_SERVER"] ?? "http://127.0.0.1:8779";

/** What the page sent the server, by event name. */
async function open(page: Page): Promise<string[]> {
  await emulatePlatform(page, "MacIntel");
  const sent: string[] = [];
  page.on("websocket", (socket) => {
    socket.on("framesent", (frame) => {
      const text = typeof frame.payload === "string" ? frame.payload : frame.payload.toString();
      const kind = /"kind":"(spar-scrollposition)"/.exec(text);
      if (kind !== null) {
        sent.push(text);
      }
    });
  });
  await page.goto(`${server}/`);
  // The page reports where it is once after mounting.
  await expect(page.getByText("At chapter 1", { exact: true })).toBeVisible();
  return sent;
}

const frames = (page: Page) =>
  page.evaluate(() => new Promise<void>((done) => requestAnimationFrame(() => requestAnimationFrame(() => done()))));

test("on a server, scrolling reports the chapter at the top once for each change", async ({ page }) => {
  const sent = await open(page);
  const scroller = page.locator(".spar-scroll[data-spar-scroll-position]");
  expect(sent).toHaveLength(1);

  for (const top of [10, 40, 90]) {
    await scroller.evaluate((element, top) => (element.scrollTop = top), top);
    await frames(page);
  }
  expect(sent).toHaveLength(1);

  await scroller.evaluate((element) => {
    for (const top of [100, 130, 160]) {
      element.scrollTop = top;
    }
  });
  await expect(page.getByText("At chapter 2", { exact: true })).toBeVisible();
  expect(sent).toHaveLength(2);
  await scroller.evaluate((element) => (element.scrollTop = 300));
  await expect(page.getByText("At chapter 3", { exact: true })).toBeVisible();
  expect(sent).toHaveLength(3);

  // The value the server was told does not scroll the page back.
  await frames(page);
  expect(await scroller.evaluate((element) => element.scrollTop)).toBe(300);
  expect(sent).toHaveLength(3);
});

test("on a server, setting the binding scrolls the chapter to the top", async ({ page }) => {
  await open(page);
  const scroller = page.locator(".spar-scroll[data-spar-scroll-position]");
  await page.getByRole("button", { name: "Go to chapter 4" }).click();
  await expect(page.getByText("At chapter 4", { exact: true })).toBeVisible();
  await expect
    .poll(() =>
      scroller.evaluate((element) => {
        const chapter = [...element.querySelectorAll("[data-spar-scroll-target]")].find((each) => each.textContent === "Chapter 4");
        return Math.round((chapter?.getBoundingClientRect().top ?? 1e9) - element.getBoundingClientRect().top);
      }),
    )
    .toBeLessThanOrEqual(1);
});
