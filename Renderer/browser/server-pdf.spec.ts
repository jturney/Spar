import { expect, type Page, test } from "@playwright/test";
import { emulatePlatform } from "./harness.ts";

/**
 * A PDF viewer on a server: Swift reads the file on the server's disk and sends its bytes to the
 * page in chunks, and the page shows them in a frame from a blob URL. Run against the fixture
 * server's `--pdf` page. The tests check what the page made, its type and its bytes, and the
 * frame's address, not how the engine draws a PDF, which a headless browser may not.
 */

const server = process.env["SPAR_PDF_SERVER"] ?? "http://127.0.0.1:8778";

interface Spy {
  made: { url: string; blob: Blob }[];
  revoked: string[];
  violations: string[];
}

async function open(page: Page): Promise<void> {
  await emulatePlatform(page, "MacIntel");
  // Keeps the blobs the page makes, so a test reads their bytes without a fetch, which the page's
  // content security policy would refuse; and what the policy refused.
  await page.addInitScript(() => {
    const spy: Spy = { made: [], revoked: [], violations: [] };
    const create = URL.createObjectURL.bind(URL);
    const revoke = URL.revokeObjectURL.bind(URL);
    URL.createObjectURL = (blob) => {
      const url = create(blob);
      spy.made.push({ url, blob: blob as Blob });
      return url;
    };
    URL.revokeObjectURL = (url) => {
      spy.revoked.push(url);
      revoke(url);
    };
    document.addEventListener("securitypolicyviolation", (event) => spy.violations.push(event.violatedDirective));
    Object.assign(window, { spy });
  });
  await page.goto(`${server}/`);
  await expect(page.getByText("Told: nothing")).toBeVisible();
}

const spy = <T>(page: Page, read: (spy: Spy) => T | Promise<T>): Promise<T> =>
  page.evaluate(`(${read.toString()})(window.spy)`) as Promise<T>;

test("on a server, a file on the server's disk is shown in a frame from a blob typed as a PDF", async ({ page }) => {
  await open(page);
  const frame = page.locator(".spar-pdf > iframe");
  await expect(frame).toHaveCount(1);
  await expect(frame).toHaveAttribute("src", /^blob:http:\/\/127\.0\.0\.1:\d+\/[0-9a-f-]+#page=1$/);
  const made = await spy(page, async (spy) =>
    Promise.all(spy.made.map(async ({ url, blob }) => ({ url, type: blob.type, text: await blob.text() }))),
  );
  expect(made).toHaveLength(1);
  expect(made[0]?.type).toBe("application/pdf");
  expect(made[0]?.text.startsWith("%PDF-1.4\n")).toBe(true);
  expect(made[0]?.text).toContain("/Count 3");
  expect(await frame.getAttribute("src")).toBe(`${made[0]?.url}#page=1`);
  // The page's policy lets it frame what it made, and nothing else changed.
  expect(await spy(page, (spy) => spy.violations)).toEqual([]);
  // The viewer fills the space it is offered: the frame is the element, which is 300 tall.
  const box = await page.locator(".spar-pdf").boundingBox();
  expect(box?.height).toBe(300);
  expect(await frame.boundingBox()).toEqual(box);
});

test("on a server, a page change moves the frame and sends no bytes again", async ({ page }) => {
  await open(page);
  const frame = page.locator(".spar-pdf > iframe");
  await expect(frame).toHaveCount(1);
  const url = ((await frame.getAttribute("src")) ?? "").replace(/#.*$/, "");
  await page.getByRole("button", { name: "Next page" }).click();
  await expect(page.getByText("Page 2", { exact: true })).toBeVisible();
  await expect(frame).toHaveAttribute("src", `${url}#page=2`);
  await page.getByRole("button", { name: "Next page" }).click();
  await expect(frame).toHaveAttribute("src", `${url}#page=3`);
  await expect(frame).toHaveCount(1);
  expect(await spy(page, (spy) => spy.made.map((made) => made.url))).toEqual([url]);
  expect(await spy(page, (spy) => spy.revoked)).toEqual([]);
});

test("on a server, other bytes replace the document and the old URL is revoked", async ({ page }) => {
  await open(page);
  const frame = page.locator(".spar-pdf > iframe");
  await expect(frame).toHaveCount(1);
  const first = ((await frame.getAttribute("src")) ?? "").replace(/#.*$/, "");
  await page.getByRole("button", { name: "Bytes", exact: true }).click();
  await expect.poll(() => spy(page, (spy) => spy.made.length)).toBe(2);
  const second = await spy(page, (spy) => spy.made[1]?.url);
  expect(second).not.toBe(first);
  await expect(frame).toHaveAttribute("src", `${second}#page=1`);
  expect(await spy(page, (spy) => spy.revoked)).toEqual([first]);
  expect(await spy(page, (spy) => spy.violations)).toEqual([]);
});

test("on a server, a file that can't be shown empties the viewer and tells the app, once each", async ({ page }) => {
  await open(page);
  const frame = page.locator(".spar-pdf > iframe");
  await expect(frame).toHaveCount(1);
  await page.getByRole("button", { name: "Missing file" }).click();
  await expect(page.getByText("Told: unreadable", { exact: true })).toBeVisible();
  await expect(frame).toHaveCount(0);
  expect(await spy(page, (spy) => spy.revoked.length)).toBe(1);
  // A page change with nothing shown tells the app nothing more.
  await page.getByRole("button", { name: "Next page" }).click();
  await expect(page.getByText("Page 2", { exact: true })).toBeVisible();
  await expect(page.getByText("Told: unreadable", { exact: true })).toBeVisible();
  await page.getByRole("button", { name: "Not a PDF" }).click();
  await expect(page.getByText("Told: unreadable, notAPDF", { exact: true })).toBeVisible();
  await expect(frame).toHaveCount(0);
  // The document shows again when the app means it.
  await page.getByRole("button", { name: "File", exact: true }).click();
  await expect(frame).toHaveCount(1);
  await expect(frame).toHaveAttribute("src", /#page=2$/);
  expect(await spy(page, (spy) => spy.made.length)).toBe(2);
});
