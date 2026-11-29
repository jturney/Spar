import { expect, type Page, type WebSocketRoute, test } from "@playwright/test";
import { openExample } from "./harness.ts";

/**
 * Workspace on a Spar server when its connection drops: the session waits for the page, which
 * reconnects and carries on where it was, and a page that comes back too late starts over. Run
 * by `npm run test:server`, against a server whose reconnect window is a few seconds.
 */

/** Lets a test cut the page's connection to its session, and keep it from reconnecting. */
class Line {
  private routes: { page: WebSocketRoute; server: WebSocketRoute }[] = [];
  /** Whether the server's frames are held back from the page, as on a connection that's dying. */
  holdingFrames = false;
  /** Whether attempts to reconnect fail. */
  isDown = false;

  static async on(page: Page): Promise<Line> {
    const line = new Line();
    await page.routeWebSocket(/\/session/, (route) => {
      if (line.isDown) {
        void route.close();
        return;
      }
      const server = route.connectToServer();
      server.onMessage((message) => {
        if (!line.holdingFrames) {
          route.send(message);
        }
      });
      line.routes.push({ page: route, server });
    });
    return line;
  }

  /** Drops the connection, and keeps it down until `restore`. */
  async cut(): Promise<void> {
    this.isDown = true;
    for (const { page, server } of this.routes.splice(0)) {
      // Not 1000 or 1001, which a page sends when it leaves on purpose.
      await server.close({ code: 4000, reason: "connection lost" });
      await page.close({ code: 4000, reason: "connection lost" });
    }
  }

  restore(): void {
    this.isDown = false;
    this.holdingFrames = false;
  }
}

const reconnecting = (page: Page) => page.getByRole("status").filter({ hasText: "Reconnecting…" });

/**
 * How long a page may take to come back once its connection does: it tries again less often the
 * longer it's been down, up to every 4 seconds, so its next try can be that far off.
 *
 * While the line is down, the page tries 0.25, 0.75, 1.75 and 3.75 seconds after it dropped. A
 * test that keeps it down past 1.75 s (as a slow browser can, waiting for the reconnecting status
 * and the click) is next tried at 3.75 s, which the server's reconnect window must outlast.
 */
const backAgain = { timeout: 10_000 };

test("Workspace on a server: what the user does while the connection is down happens when it's back", async ({ page }) => {
  const line = await Line.on(page);
  const problems = await openExample(page, "Workspace", "Choose a station");
  const search = page.locator(".spar-split-sidebar").getByRole("textbox", { name: "Search stations" });
  await search.fill("gap");
  await expect(page.locator(".spar-split-sidebar").getByRole("button")).toHaveText(["Basalt Gap"]);

  await line.cut();
  await expect(reconnecting(page)).toBeVisible();
  // The click waits in the page while the connection is down.
  await page.getByRole("button", { name: "Basalt Gap", exact: true }).click();
  line.restore();

  await expect(page.getByText("1440 hourly readings")).toBeVisible(backAgain);
  await expect(reconnecting(page)).toBeHidden();
  // The session kept its state: the search is as the user left it.
  await expect(search).toHaveValue("gap");
  await expect(page.locator(".spar-split-sidebar").getByRole("button")).toHaveText(["Basalt Gap"]);
  expect(problems).toEqual([]);
});

test("Workspace on a server: frames the page missed when the connection dropped are sent again", async ({ page }) => {
  const line = await Line.on(page);
  const problems = await openExample(page, "Workspace", "Choose a station");
  // The click reaches the server, but the screen it opens doesn't reach the page.
  line.holdingFrames = true;
  await page.getByRole("button", { name: "Basalt Gap", exact: true }).click();
  await expect(page.getByText("1440 hourly readings")).toBeHidden();
  await line.cut();
  line.restore();

  await expect(page.getByText("1440 hourly readings")).toBeVisible(backAgain);
  // One screen, not two: nothing was applied twice.
  await expect(page.getByText("1440 hourly readings")).toHaveCount(1);
  expect(problems).toEqual([]);
});

test("Workspace on a server: a page that comes back after its session ended starts a new one", async ({ page }) => {
  const line = await Line.on(page);
  const problems = await openExample(page, "Workspace", "Choose a station");
  const search = page.locator(".spar-split-sidebar").getByRole("textbox", { name: "Search stations" });
  await search.fill("gap");
  await expect(page.locator(".spar-split-sidebar").getByRole("button")).toHaveText(["Basalt Gap"]);

  await line.cut();
  // Longer than the server's reconnect window of 6 seconds.
  await page.waitForTimeout(7000);
  line.restore();

  // The page reloads into a new session, whose search is empty.
  await expect(page.locator(".spar-split-sidebar").getByRole("button")).toHaveCount(12, backAgain);
  await expect(search).toHaveValue("");
  await expect(reconnecting(page)).toBeHidden();
  expect(problems).toEqual([]);
});
