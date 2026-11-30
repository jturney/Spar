import { expect, test, type Page } from "@playwright/test";
import { applyFrame, fixture, openRenderer } from "./harness.ts";

/**
 * Secure fields, from `Tests/VisualFixtures/securefields.bin`: the attributes the page gets, what
 * typing does to the DOM and to the messages sent, and screenshots with the text masked.
 */

const secret = "page-CANARY-3318";

async function open(page: Page): Promise<string[]> {
  await openRenderer(page);
  const messages = await applyFrame(page, fixture("VisualFixtures/securefields.bin"), { width: "auto", height: "auto" });
  expect(messages).toEqual([]);
  await page.evaluate(() => document.fonts.ready);
  expect(await page.evaluate(() => document.fonts.check("14px 'Inter Variable'"))).toBe(true);
  return messages;
}

test.describe("attributes", () => {
  test.use({ viewport: { width: 480, height: 400 } });

  test("a secure field is a single password input with autofill hints", async ({ page }) => {
    await open(page);
    const field = page.getByLabel("Password", { exact: true });
    expect(await field.evaluate((element) => element.tagName)).toBe("INPUT");
    for (const [name, value] of [
      ["type", "password"],
      ["autocomplete", "current-password"],
      ["spellcheck", "false"],
      ["autocapitalize", "off"],
      ["autocorrect", "off"],
      ["placeholder", "Password"],
    ]) {
      await expect(field).toHaveAttribute(name as string, value as string);
    }
    await expect(page.getByLabel("New password")).toHaveAttribute("autocomplete", "new-password");
    await expect(page.getByLabel("Username")).toHaveAttribute("autocomplete", "username");
    await expect(page.getByLabel("Locked")).toBeDisabled();
  });

  test("typing is reported but never written into the markup", async ({ page }) => {
    await page.goto("about:blank");
    await openRenderer(page);
    const sent: string[] = [];
    await page.exposeFunction("sparSent", (message: string) => sent.push(message));
    await page.evaluate((frame) => {
      const root = document.getElementById("root") as HTMLElement;
      const Renderer = (window as unknown as { SparRenderer: new (options: object) => { receive(frame: Uint8Array): unknown[] } }).SparRenderer;
      new Renderer({ root, send: (message: string) => void (window as unknown as { sparSent(m: string): void }).sparSent(message) }).receive(new Uint8Array(frame));
    }, [...fixture("VisualFixtures/securefields.bin")]);
    const field = page.getByLabel("Password", { exact: true });
    await field.focus();
    await page.keyboard.type(secret);
    expect(await field.inputValue()).toBe(secret);
    expect(await page.evaluate(() => document.documentElement.outerHTML)).not.toContain(secret);
    await expect.poll(() => sent.some((message) => message.includes(secret))).toBe(true);
  });
});

for (const scheme of ["light", "dark"] as const) {
  test.describe(scheme, () => {
    test.use({ colorScheme: scheme, viewport: { width: 480, height: 400 } });

    test("secure fields", async ({ page }) => {
      await open(page);
      await expect(page.locator("#root")).toHaveScreenshot(`securefields-${scheme}.png`);
    });

    test("a secure field with text typed shows dots", async ({ page }) => {
      await open(page);
      const field = page.getByLabel("Password", { exact: true });
      await page.keyboard.press("Shift");
      await field.focus();
      await page.keyboard.type(secret);
      await expect(page.locator("#root")).toHaveScreenshot(`securefields-typed-${scheme}.png`);
    });
  });
}
