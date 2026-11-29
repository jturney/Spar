import { expect, type Page, test } from "@playwright/test";

/**
 * Files on a Spar server: the session opens and saves them through its page, in the browser or in
 * the desktop app the page is in (docs/server.md, "Files"). Run against the fixture server
 * (`Tests/ServerFixture`), whose Files section reads a file 4 bytes at a time and saves notes in
 * three pieces.
 */

const fixture = process.env["SPAR_FIXTURE_SERVER"] ?? "http://127.0.0.1:8770";
const notes = "Station log\nAlder Point, 12 degrees\n";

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
  await expect(page.getByText("Nothing opened")).toBeVisible();
  return problems;
}

/** Opens `notes` as log.txt through the browser's chooser. */
async function chooseNotes(page: Page): Promise<void> {
  const chooser = page.waitForEvent("filechooser");
  await page.getByRole("button", { name: "Open file" }).click();
  await (await chooser).setFiles({ name: "log.txt", mimeType: "text/plain", buffer: Buffer.from(notes) });
}

test("a file opens through the browser's chooser, and the session reads it a chunk at a time", async ({ page }) => {
  const problems = await openFixture(page);
  await chooseNotes(page);
  await expect(page.getByText(`Opened log.txt: ${notes}`)).toBeVisible();
  expect(problems).toEqual([]);
});

test("a read whose answer a dropped connection lost is asked for again", async ({ page }) => {
  let reads = 0;
  let connections = 0;
  await page.routeWebSocket(/\/session/, (route) => {
    connections += 1;
    const server = route.connectToServer();
    route.onMessage((message) => {
      // The third read's answer is lost as the connection drops under it.
      if (typeof message === "string" && message.startsWith('{"fileRead":') && ++reads === 3) {
        void server.close({ code: 4000, reason: "connection lost" });
        void route.close({ code: 4000, reason: "connection lost" });
        return;
      }
      server.send(message);
    });
  });
  const problems = await openFixture(page);
  await chooseNotes(page);
  await expect(page.getByText(`Opened log.txt: ${notes}`)).toBeVisible({ timeout: 10_000 });
  expect(connections).toBe(2);
  expect(problems).toEqual([]);
});

test("a save is written a chunk at a time to the file the user picks", async ({ page }) => {
  // The browser's save picker, which a test can't answer, stands in for by one that records
  // each write.
  await page.addInitScript(() => {
    const record: { name?: string; writes: string[]; closed: boolean } = { writes: [], closed: false };
    (globalThis as { saved?: typeof record }).saved = record;
    (globalThis as { showSaveFilePicker?: unknown }).showSaveFilePicker = async (options: { suggestedName: string }) => {
      record.name = options.suggestedName;
      return {
        name: "Field notes.txt",
        createWritable: async () => ({
          write: async (data: Uint8Array) => {
            record.writes.push(new TextDecoder().decode(data));
          },
          close: async () => {
            record.closed = true;
          },
          abort: async () => {},
        }),
      };
    };
  });
  const problems = await openFixture(page);
  await page.getByRole("button", { name: "Save file" }).click();
  await expect(page.getByText("Saved Field notes.txt")).toBeVisible();
  const saved = await page.evaluate(() => (globalThis as unknown as { saved: unknown }).saved);
  expect(saved).toEqual({ name: "Notes.txt", writes: ["one ", "two ", "three"], closed: true });
  expect(problems).toEqual([]);
});

test("in a desktop app, the page hands it the file calls, and its panels and files answer", async ({ page }) => {
  // The desktop app's bridge, answering as its panels and files would: the user picks a.txt to
  // open, and Desk notes.txt to save to.
  await page.addInitScript((content: string) => {
    const calls: { method: string; args: unknown[] }[] = [];
    const written: { offset: number; text: string }[] = [];
    (globalThis as { fileCalls?: unknown }).fileCalls = calls;
    (globalThis as { written?: unknown }).written = written;
    const bytes = new TextEncoder().encode(content);
    const bridge = {
      version: 1,
      platform: "macOS",
      menus: false,
      windows: true,
      files: true,
      receive: undefined as ((message: unknown) => void) | undefined,
      post: (text: string) => {
        const message = JSON.parse(text) as { files?: { method: string; args: unknown[] } };
        const call = message.files;
        if (call === undefined) {
          return;
        }
        calls.push(call);
        const [id] = call.args as number[];
        const answer = (fileAnswer: object) => setTimeout(() => bridge.receive?.({ fileAnswer }), 0);
        switch (call.method) {
          case "chooseFiles":
            answer({ id, files: [{ file: 1, name: "a.txt", size: bytes.length }] });
            break;
          case "readFile": {
            const [, , offset, length] = call.args as number[];
            const slice = bytes.subarray(offset, (offset ?? 0) + (length ?? 0));
            answer({ id, bytes: btoa(String.fromCharCode(...slice)) });
            break;
          }
          case "saveFile":
            answer({ id, name: "Desk notes.txt" });
            break;
          case "writeFile": {
            const [, , offset, chunk] = call.args as [number, number, number, string];
            written.push({ offset, text: atob(chunk) });
            answer({ id });
            break;
          }
          case "finishFile":
            answer({ id });
            break;
        }
      },
    };
    (globalThis as { sparDesktop?: unknown }).sparDesktop = bridge;
  }, notes);
  const problems = await openFixture(page);
  // No chooser of the browser's: the desktop app's panel answers.
  page.on("filechooser", () => problems.push("the browser's chooser opened"));
  await page.getByRole("button", { name: "Open file" }).click();
  await expect(page.getByText(`Opened a.txt: ${notes}`)).toBeVisible();
  await page.getByRole("button", { name: "Save file" }).click();
  await expect(page.getByText("Saved Desk notes.txt")).toBeVisible();

  const written = await page.evaluate(() => (globalThis as unknown as { written: unknown }).written);
  expect(written).toEqual([
    { offset: 0, text: "one " },
    { offset: 4, text: "two " },
    { offset: 8, text: "three" },
  ]);
  const methods = await page.evaluate(() =>
    (globalThis as unknown as { fileCalls: { method: string }[] }).fileCalls.map((call) => call.method),
  );
  expect(methods.filter((method) => method === "readFile").length).toBe(Math.ceil(notes.length / 4) + 1);
  expect(problems).toEqual([]);
});
