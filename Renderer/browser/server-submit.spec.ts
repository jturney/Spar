import { expect, type Page, test } from "@playwright/test";
import { emulatePlatform } from "./harness.ts";

/**
 * Submitting a text field on a server: a Return pressed at once after the typing reaches the
 * session after it, so the action hears the whole text. Run against the fixture server's
 * `--submit` page, which lists what each submit heard.
 */

const server = process.env["SPAR_SUBMIT_SERVER"] ?? "http://127.0.0.1:8776";

async function open(page: Page): Promise<void> {
  await emulatePlatform(page, "MacIntel");
  await page.goto(`${server}/`);
  await expect(page.getByText("Sent: nothing")).toBeVisible();
}

test("on a server, Return right after typing submits the whole text", async ({ page }) => {
  await open(page);
  const reply = page.getByRole("textbox", { name: "Reply", exact: true });
  await reply.focus();
  // No wait between the last key and Return: the messages go out one after the other.
  await page.keyboard.type("the full text, typed fast");
  await page.keyboard.press("Enter");
  await expect(page.getByText(/^Sent: /)).toHaveText("Sent: the full text, typed fast/0");
  await expect(reply).toHaveValue("the full text, typed fast");
});

test("on a server, a secure field submits and a text editor keeps Return", async ({ page }) => {
  await open(page);
  await page.getByLabel("Pass phrase", { exact: true }).pressSequentially("wxyz");
  await page.keyboard.press("Enter");
  await expect(page.getByText(/^Sent: /)).toHaveText("Sent: /4");
  const message = page.getByRole("textbox", { name: "Message", exact: true });
  await message.click();
  await page.keyboard.type("a");
  await page.keyboard.press("Enter");
  await page.keyboard.type("b");
  await expect(message).toHaveValue("a\nb");
  await expect(page.getByText(/^Sent: /)).toHaveText("Sent: /4");
});

test("on a server, a shortcut pressed right after the typing that enables its button runs once with the text", async ({ page }) => {
  await open(page);
  const reply = page.getByRole("textbox", { name: "Reply", exact: true });
  const kept = page.getByText(/^Kept: /);
  await reply.focus();
  await page.keyboard.press("Meta+k");
  await expect(kept).toHaveText("Kept: nothing");
  // The key follows the last character within the same task, so the session gets both messages
  // together, before its pass has rendered the button on.
  await reply.evaluate((field) => {
    const input = field as HTMLInputElement;
    input.value = "quick";
    input.dispatchEvent(new InputEvent("input", { bubbles: true }));
    input.dispatchEvent(new KeyboardEvent("keydown", { key: "k", metaKey: true, bubbles: true, cancelable: true }));
  });
  await expect(kept).toHaveText("Kept: quick");
  await reply.fill("");
  await page.keyboard.press("Meta+k");
  await expect(kept).toHaveText("Kept: quick");
});
