import { expect, type Page, test } from "@playwright/test";

/**
 * Submitting a text field on a server: a Return pressed at once after the typing reaches the
 * session after it, so the action hears the whole text. Run against the fixture server's
 * `--submit` page, which lists what each submit heard.
 */

const server = process.env["SPAR_SUBMIT_SERVER"] ?? "http://127.0.0.1:8776";

async function open(page: Page): Promise<void> {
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
