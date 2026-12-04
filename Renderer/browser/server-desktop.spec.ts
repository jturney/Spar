import { expect, type Page, test } from "@playwright/test";

/**
 * A desktop app showing a server's app, as its page sees it: the page has the desktop app's
 * bridge, `window.sparDesktop`, which these tests stand in for, recording what the page passes
 * the desktop app and handing the page what the desktop app would. Run against the fixture server
 * (`Tests/ServerFixture`), whose Fixture menu changes a model every window shares and follows the
 * frontmost window, and whose main window opens note windows. Each page is one of the desktop
 * app's windows.
 */

const fixture = process.env["SPAR_FIXTURE_SERVER"] ?? "http://127.0.0.1:8770";

interface Bridge {
  platform: "macOS" | "linux" | "windows";
  menus: boolean;
  drawsBar?: boolean;
  join?: { session: string; window: string };
}

interface MenuItem {
  command?: string;
  standard?: string;
  separator?: boolean;
  title?: string;
  enabled?: boolean;
  shortcut?: { key: string; modifiers: string[] };
}

interface MenuBar {
  version: number;
  menus: { title: string; items: MenuItem[] }[];
}

/** Opens the fixture server's page as one of a desktop app's windows. */
async function openWindow(page: Page, bridge: Bridge): Promise<string[]> {
  const problems: string[] = [];
  page.on("console", (message) => {
    if (message.type() === "error" || message.type() === "warning") {
      problems.push(`${message.type()}: ${message.text()}`);
    }
  });
  page.on("pageerror", (error) => problems.push(`page error: ${error.message}`));
  await page.addInitScript((given: Bridge) => {
    const posted: unknown[] = [];
    (globalThis as { posted?: unknown[] }).posted = posted;
    (globalThis as { sparDesktop?: unknown }).sparDesktop = {
      version: 1,
      platform: given.platform,
      menus: given.menus,
      ...(given.drawsBar === undefined ? {} : { drawsBar: given.drawsBar }),
      windows: true,
      ...(given.join === undefined ? {} : { join: given.join }),
      post: (message: string) => posted.push(JSON.parse(message)),
    };
  }, bridge);
  await page.goto(`${fixture}/`);
  return problems;
}

/** What the page has passed its desktop app, oldest first. */
async function posted(page: Page): Promise<Record<string, unknown>[]> {
  return page.evaluate(() => (globalThis as unknown as { posted: Record<string, unknown>[] }).posted);
}

/** The menu bar the page passed its desktop app last. */
async function latestMenus(page: Page): Promise<MenuBar> {
  const bars = (await posted(page)).filter((message) => "menus" in message).map((message) => message["menus"] as MenuBar);
  const bar = bars.at(-1);
  if (bar === undefined) {
    throw new Error("the page passed no menus");
  }
  return bar;
}

/** A command's item in the latest menus, by its title's start. */
async function command(page: Page, title: string): Promise<MenuItem> {
  for (const menu of (await latestMenus(page)).menus) {
    const item = menu.items.find((entry) => entry.title?.startsWith(title));
    if (item !== undefined) {
      return item;
    }
  }
  throw new Error(`no command "${title}" in the menus`);
}

/** Hands the page a message from its desktop app. */
async function fromDesktop(page: Page, message: unknown): Promise<void> {
  await page.evaluate((sent) => {
    (globalThis as unknown as { sparDesktop: { receive: (message: unknown) => void } }).sparDesktop.receive(sent);
  }, message);
}

interface OpenedWindow {
  window: string;
  group: string;
  title: string;
  session: string;
}

/** The window the session asked the desktop app to open last, if it has asked for one. */
async function lastOpened(page: Page): Promise<OpenedWindow | undefined> {
  const opened = (await posted(page)).filter((message) => "openWindow" in message);
  return opened.at(-1)?.["openWindow"] as OpenedWindow | undefined;
}

/** The window the session asked the desktop app to open last. */
async function openedWindow(page: Page): Promise<OpenedWindow> {
  const opened = await lastOpened(page);
  if (opened === undefined) {
    throw new Error("the page asked for no window");
  }
  return opened;
}

test("the session sends a desktop app its menus, and runs the command it chooses", async ({ page }) => {
  const problems = await openWindow(page, { platform: "macOS", menus: true });
  await expect(page.getByText("Shared 0", { exact: true })).toBeVisible();
  // The desktop app draws the menu bar, so the page draws none.
  await expect(page.getByRole("menubar")).toHaveCount(0);
  await expect.poll(async () => (await command(page, "Add One")).shortcut).toEqual({ key: "k", modifiers: ["command", "shift"] });
  const bar = await latestMenus(page);
  // macOS's menus: the app menu first, with Quit, and the standard Edit commands.
  expect(bar.menus.map((menu) => menu.title)).toEqual(["Fixture", "File", "Edit", "Fixture", "Window"]);
  expect(bar.menus[0]?.items.at(-1)).toEqual({ standard: "quit", title: "Quit Fixture", shortcut: { key: "q", modifiers: ["command"] } });

  await fromDesktop(page, { command: (await command(page, "Add One")).command });
  await expect(page.getByText("Shared 1", { exact: true })).toBeVisible();
  expect(problems).toEqual([]);
});

test("a window the session opens joins it, shares its models, and closes on its own", async ({ browser }) => {
  const context = await browser.newContext();
  const main = await context.newPage();
  const problems = await openWindow(main, { platform: "macOS", menus: true });
  await expect(main.getByText("Shared 0", { exact: true })).toBeVisible();

  await main.getByRole("button", { name: "Open note 1" }).click();
  await expect.poll(async () => (await lastOpened(main))?.window).toBe("2");
  const opened = await openedWindow(main);
  expect(opened.group).toBe("Int");
  expect(opened.title).toBe("Note");

  // The desktop app opens a window whose page joins the session as window 2.
  const note = await context.newPage();
  const noteProblems = await openWindow(note, {
    platform: "macOS",
    menus: true,
    join: { session: opened.session, window: opened.window },
  });
  await expect(note.getByText("Note 1", { exact: true })).toBeVisible();
  // A window that joins gets the menus the others have.
  await expect.poll(async () => (await command(note, "Add One")).command).toBeDefined();

  // Both windows show the model they share.
  await fromDesktop(note, { command: (await command(note, "Add One")).command });
  await expect(note.getByText("Shared 1", { exact: true })).toBeVisible();
  await expect(main.getByText("Shared 1", { exact: true })).toBeVisible();

  // Asking again for the note that's open asks for the same window, to bring it to the front.
  await main.getByRole("button", { name: "Open note 1" }).click();
  await expect.poll(async () => (await posted(main)).filter((message) => "openWindow" in message).length).toBe(2);
  expect((await openedWindow(main)).window).toBe("2");

  // The note closes itself: the session asks the desktop app, which closes the window, and the
  // page leaves; the main window carries on.
  await note.getByRole("button", { name: "Close note" }).click();
  await expect.poll(async () => (await posted(note)).filter((message) => "closeWindow" in message)).toEqual([{ closeWindow: "2" }]);
  await fromDesktop(note, { leaving: true });
  await note.close();
  await main.getByRole("button", { name: "Count 0" }).click();
  await expect(main.getByRole("button", { name: "Count 1" })).toBeVisible();
  // A note opened again is a new window.
  await main.getByRole("button", { name: "Open note 1" }).click();
  await expect.poll(async () => (await lastOpened(main))?.window).toBe("3");
  expect(problems).toEqual([]);
  expect(noteProblems).toEqual([]);
  await context.close();
});

test("the menus follow the frontmost window", async ({ browser }) => {
  const context = await browser.newContext();
  const main = await context.newPage();
  await openWindow(main, { platform: "macOS", menus: true });
  await expect(main.getByText("Shared 0", { exact: true })).toBeVisible();
  // No window is key yet, so the command that reads the frontmost window's value is off.
  await expect.poll(async () => (await command(main, "Frontmost")).title).toBe("Frontmost: none");
  expect((await command(main, "Frontmost")).enabled).toBe(false);

  await fromDesktop(main, { key: true });
  await expect.poll(async () => (await command(main, "Frontmost")).title).toBe("Frontmost: Main");
  expect((await command(main, "Frontmost")).enabled).toBe(true);

  await main.getByRole("button", { name: "Open note 2" }).click();
  await expect.poll(async () => (await posted(main)).some((message) => "openWindow" in message)).toBe(true);
  const opened = await openedWindow(main);
  const note = await context.newPage();
  await openWindow(note, { platform: "macOS", menus: true, join: { session: opened.session, window: opened.window } });
  await expect(note.getByText("Note 2", { exact: true })).toBeVisible();

  // The note comes to the front.
  await fromDesktop(main, { key: false });
  await fromDesktop(note, { key: true });
  await expect.poll(async () => (await command(main, "Frontmost")).title).toBe("Frontmost: Note 2");
  // A command from a bar the session has replaced does nothing.
  await fromDesktop(main, { command: "1.0" });
  await expect(main.getByText("Shared 0", { exact: true })).toBeVisible();
  await context.close();
});

test("on Windows, the page draws the menu bar, and the desktop app carries out its standard commands", async ({ page }) => {
  const problems = await openWindow(page, { platform: "windows", menus: false });
  await expect(page.getByText("Shared 0", { exact: true })).toBeVisible();
  const bar = page.getByRole("menubar");
  // Windows' menus, with Debug in a debug build.
  await expect(bar.getByRole("button")).toHaveText(["File", "Edit", "Fixture", "Debug", "Help"]);
  // No menus are sent: the page has them.
  expect((await posted(page)).filter((message) => "menus" in message)).toEqual([]);

  await bar.getByRole("button", { name: "File" }).click();
  await page.getByRole("menu").getByRole("menuitem", { name: /^Exit/ }).click();
  await expect.poll(async () => (await posted(page)).filter((message) => "perform" in message)).toEqual([{ perform: "quit" }]);
  expect(problems).toEqual([]);
});

/** The session's menus with an app item of the desktop app's own added before the last menu, as the desktop app merges them. */
function merged(bar: MenuBar, version: number, title: string): MenuBar {
  const tools = {
    title: "Tools",
    items: [{ command: "app:1.0", title, enabled: true, checked: false, shortcut: { key: "l", modifiers: ["command", "shift"] } }],
  };
  return { version, menus: [...bar.menus.slice(0, -1), tools, ...bar.menus.slice(-1)] };
}

test("on Windows, a desktop app that draws the bar gets the menus and has the page draw the bar it merges", async ({ page }) => {
  const problems = await openWindow(page, { platform: "windows", menus: false, drawsBar: true });
  await expect(page.getByText("Shared 0", { exact: true })).toBeVisible();
  // The session sends its menus, as to a native bar, and the page draws the session's own until the desktop app's arrives.
  await expect.poll(async () => (await command(page, "Add One")).command).toBeDefined();
  const bar = page.getByRole("menubar");
  await expect(bar.getByRole("button", { name: "Tools" })).toHaveCount(0);
  await expect(bar.getByRole("button", { name: "File" })).toBeVisible();

  const session = await latestMenus(page);
  await fromDesktop(page, { bar: merged(session, session.version, "Local Tool") });
  await expect(bar.getByRole("button", { name: "Tools" })).toBeVisible();

  // The session's items run in the session, and the app's are asked of the desktop app.
  await bar.getByRole("button", { name: "Fixture" }).click();
  await page.getByRole("menu").getByRole("menuitem", { name: /^Add One/ }).click();
  await expect(page.getByText("Shared 1", { exact: true })).toBeVisible();
  await bar.getByRole("button", { name: "Tools" }).click();
  await page.getByRole("menu").getByRole("menuitem", { name: /^Local Tool/ }).click();
  await expect.poll(async () => (await posted(page)).filter((message) => "appCommand" in message)).toEqual([{ appCommand: "app:1.0" }]);
  expect((await posted(page)).filter((message) => "command" in message || "perform" in message)).toEqual([]);

  // A bar merged from older menus than the session's latest is dropped; the page keeps the one it has.
  await fromDesktop(page, { bar: merged(session, session.version - 1, "Stale Tool") });
  await bar.getByRole("button", { name: "Tools" }).click();
  await expect(page.getByRole("menu").getByRole("menuitem", { name: /^Local Tool/ })).toBeVisible();
  await expect(page.getByRole("menuitem", { name: /^Stale Tool/ })).toHaveCount(0);
  expect(problems).toEqual([]);
});

test("a browser without a desktop app keeps one window", async ({ page }) => {
  await page.goto(`${fixture}/`);
  await expect(page.getByText("Shared 0", { exact: true })).toBeVisible();
  await page.getByRole("button", { name: "Open note 1" }).click();
  // The page stays as it was, and the session still answers.
  await page.getByRole("button", { name: "Count 0" }).click();
  await expect(page.getByRole("button", { name: "Count 1" })).toBeVisible();
  await expect(page.getByText("Note 1", { exact: true })).toHaveCount(0);
});

test("a desktop window that is locked comes back with its tree, its state and its menus", async ({ page }) => {
  await openWindow(page, { platform: "linux", menus: true });
  await expect(page.getByText("Signed in as anonymous")).toBeVisible();
  await page.getByRole("button", { name: "Count 0" }).click();
  await expect(page.getByRole("button", { name: "Count 1" })).toBeVisible();
  await page.getByRole("button", { name: "Lock", exact: true }).click();
  const lock = page.frameLocator("iframe.spar-suspended");
  await expect(lock.getByRole("heading", { name: "The fixture is locked" })).toBeVisible();
  await expect(page.getByText("Signed in as anonymous")).toHaveCount(0);
  await lock.getByRole("button", { name: "Unlock", exact: true }).click();
  await expect(page.getByText("Suspended no")).toBeVisible();
  await expect(page.getByRole("button", { name: "Count 1" })).toBeVisible();
  await expect(page.locator("iframe.spar-suspended")).toHaveCount(0);
  await page.getByRole("button", { name: "Count 1" }).click();
  await expect(page.getByRole("button", { name: "Count 2" })).toBeVisible();
});
