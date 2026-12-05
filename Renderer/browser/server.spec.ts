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
  await expect(page.locator(".spar-split-sidebar").getByRole("option")).toHaveText(["Basalt Gap"]);

  await line.cut();
  await expect(reconnecting(page)).toBeVisible();
  // The click waits in the page while the connection is down.
  await page.getByRole("option", { name: "Basalt Gap", exact: true }).click();
  line.restore();

  await expect(page.getByText("1440 hourly readings")).toBeVisible(backAgain);
  await expect(reconnecting(page)).toBeHidden();
  // The session kept its state: the search is as the user left it.
  await expect(search).toHaveValue("gap");
  await expect(page.locator(".spar-split-sidebar").getByRole("option")).toHaveText(["Basalt Gap"]);
  expect(problems).toEqual([]);
});

test("Workspace on a server: frames the page missed when the connection dropped are sent again", async ({ page }) => {
  const line = await Line.on(page);
  const problems = await openExample(page, "Workspace", "Choose a station");
  // The click reaches the server, but the screen it opens doesn't reach the page.
  line.holdingFrames = true;
  await page.getByRole("option", { name: "Basalt Gap", exact: true }).click();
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
  await expect(page.locator(".spar-split-sidebar").getByRole("option")).toHaveText(["Basalt Gap"]);

  await line.cut();
  // Longer than the server's reconnect window of 6 seconds.
  await page.waitForTimeout(7000);
  line.restore();

  // The page reloads into a new session, whose search is empty.
  await expect(page.locator(".spar-split-sidebar").getByRole("option")).toHaveCount(12, backAgain);
  await expect(search).toHaveValue("");
  await expect(reconnecting(page)).toBeHidden();
  expect(problems).toEqual([]);
});

/** The fixture server with a sign-in (`--sign-in`), where the cookie `fixture-user` admits a client. */
const signInServer = process.env["SPAR_SIGNIN_SERVER"] ?? "http://127.0.0.1:8771";

test("a tab that isn't signed in is sent to the sign-in page, signs in there, and comes back to the page it asked for", async ({
  page,
}) => {
  await page.goto(`${signInServer}/?from=tab`);
  // The page's own request was refused: the sign-in page, told where the tab was going.
  await expect(page.getByText("Ready to sign in")).toBeVisible();
  expect(new URL(page.url()).pathname).toBe("/sign-in");
  expect(new URL(page.url()).searchParams.get("return")).toBe("/?from=tab");
  await page.getByRole("button", { name: "Sign in" }).click();
  await expect(page.getByText("Signed in as Ada")).toBeVisible();
  expect(new URL(page.url()).search).toBe("?from=tab");
});

test("a session that sends its tab to a path leaves, and the tab lands on the path", async ({ page, context }) => {
  await context.addCookies([{ name: "fixture-user", value: "ada", url: signInServer }]);
  await page.goto(`${signInServer}/`);
  await expect(page.getByText("Signed in as Ada")).toBeVisible();
  const entries = await page.evaluate(() => window.history.length);
  await page.getByRole("button", { name: "Leave for sign-out" }).click();
  // The route cleared the cookie the session can't touch, and sent the tab to the sign-in page.
  await expect(page.getByRole("heading", { name: "Sign in to the fixture" })).toBeVisible();
  expect(new URL(page.url()).pathname).toBe("/sign-in");
  expect((await context.cookies()).filter((cookie) => cookie.name === "fixture-user")).toEqual([]);
  // The tab replaced the app's page: Back doesn't return to it.
  expect(await page.evaluate(() => window.history.length)).toBe(entries);
});

test("a path that isn't on the server's origin leaves the tab where it is", async ({ page, context }) => {
  await context.addCookies([{ name: "fixture-user", value: "ada", url: signInServer }]);
  await page.goto(`${signInServer}/`);
  await expect(page.getByText("Signed in as Ada")).toBeVisible();
  await page.getByRole("button", { name: "Leave for a bad path" }).click();
  await page.getByRole("button", { name: "Count" }).click();
  await expect(page.getByText("Count 1")).toBeVisible();
  expect(new URL(page.url()).pathname).toBe("/");
});

/** The nodes of the app in the page: everything in its root but the icon sprite the renderer keeps there. */
const appNodes = (page: Page) =>
  page.evaluate(() => document.querySelectorAll("#app > :not(svg)").length + (document.getElementById("app")?.textContent ?? "").trim().length);

test("a locked session hides the app behind the lock page, and unlocking brings it back as it was", async ({ page, context }) => {
  await context.addCookies([{ name: "fixture-user", value: "ada", url: signInServer }]);
  await page.goto(`${signInServer}/`);
  await expect(page.getByText("Signed in as Ada")).toBeVisible();
  expect(await appNodes(page)).toBeGreaterThan(0);
  const draft = page.getByRole("textbox", { name: "Draft" });
  await draft.fill("unsaved words");
  await page.getByRole("button", { name: "Count 0" }).click();
  await expect(page.getByRole("button", { name: "Count 1" })).toBeVisible();

  await page.getByRole("button", { name: "Lock", exact: true }).click();
  const lock = page.frameLocator("iframe.spar-suspended");
  await expect(lock.getByRole("heading", { name: "The fixture is locked" })).toBeVisible();
  // Nothing of the app is in the page: not its text, not its nodes.
  await expect(page.getByText("Signed in as Ada")).toHaveCount(0);
  expect(await appNodes(page)).toBe(0);
  expect(await page.evaluate(() => document.body.innerText.includes("unsaved words"))).toBe(false);
  await expect(page).toHaveTitle("Locked");
  expect(await page.evaluate(() => document.querySelector("iframe.spar-suspended")?.getAttribute("src"))).toBe("/lock");
  // The lock page fills the window, under the server's own style policy, which allows no inline style.
  const box = await page.evaluate(() => {
    const frame = document.querySelector("iframe.spar-suspended");
    const rect = frame?.getBoundingClientRect();
    return { position: frame ? getComputedStyle(frame).position : "", x: rect?.x, y: rect?.y, width: rect?.width, height: rect?.height, viewport: [innerWidth, innerHeight] };
  });
  expect(box).toEqual({ position: "fixed", x: 0, y: 0, width: box.viewport[0], height: box.viewport[1], viewport: box.viewport });

  // The hook refuses a resume until the page has been unlocked, and the lock page says so.
  await lock.getByRole("button", { name: "Try without unlocking" }).click();
  await expect(lock.getByText("Refused: You're not signed in.")).toBeVisible();
  expect(await appNodes(page)).toBe(0);

  await lock.getByRole("button", { name: "Unlock", exact: true }).click();
  await expect(page.getByRole("button", { name: "Count 1" })).toBeVisible();
  await expect(page.getByText("Suspended no")).toBeVisible();
  await expect(draft).toHaveValue("unsaved words");
  await expect(page.locator("iframe.spar-suspended")).toHaveCount(0);
  // The window works again.
  await page.getByRole("button", { name: "Count 1" }).click();
  await expect(page.getByRole("button", { name: "Count 2" })).toBeVisible();
});

test("reloading a locked page starts a new session", async ({ page, context }) => {
  await context.addCookies([{ name: "fixture-user", value: "ada", url: signInServer }]);
  await page.goto(`${signInServer}/`);
  await expect(page.getByText("Signed in as Ada")).toBeVisible();
  await page.getByRole("button", { name: "Count 0" }).click();
  await page.getByRole("button", { name: "Lock", exact: true }).click();
  await expect(page.frameLocator("iframe.spar-suspended").getByRole("heading", { name: "The fixture is locked" })).toBeVisible();
  await page.reload();
  await expect(page.getByRole("button", { name: "Count 0" })).toBeVisible();
  await expect(page.locator("iframe.spar-suspended")).toHaveCount(0);
});

/** Answers the page's session with a refusal, as a server does for a session it no longer admits. */
async function refuseSession(page: Page, signIn: string): Promise<void> {
  await page.routeWebSocket(/\/session/, (route) => {
    route.onMessage(() => {});
    route.send(JSON.stringify({ refused: "You're not signed in.", signIn }));
  });
}

test("a session refused as not signed in sends the tab to the sign-in page, with where it was as a same-origin return", async ({
  page,
  context,
}) => {
  await context.addCookies([{ name: "fixture-user", value: "ada", url: signInServer }]);
  await refuseSession(page, "/sign-in");
  await page.goto(`${signInServer}/?room=7`);
  await expect(page.getByText("Ready to sign in")).toBeVisible();
  expect(new URL(page.url()).pathname).toBe("/sign-in");
  expect(new URL(page.url()).searchParams.get("return")).toBe("/?room=7");
});

for (const offOrigin of ["https://evil.example/sign-in", "//evil.example/sign-in", "/\\evil.example/sign-in"]) {
  test(`a refusal naming ${offOrigin} doesn't take the tab there`, async ({ page, context }) => {
    await context.addCookies([{ name: "fixture-user", value: "ada", url: signInServer }]);
    await context.route("https://evil.example/**", (route) => route.fulfill({ body: "evil" }));
    await refuseSession(page, offOrigin);
    await page.goto(`${signInServer}/`);
    await expect(page.getByRole("status").filter({ hasText: "You're not signed in." })).toBeVisible();
    await page.waitForTimeout(500);
    expect(new URL(page.url()).origin).toBe(signInServer);
    expect(new URL(page.url()).pathname).toBe("/");
  });
}
