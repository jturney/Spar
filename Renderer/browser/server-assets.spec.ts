import { expect, test } from "@playwright/test";

/**
 * The app's images on a Spar server: `Image("fixture-mark.png")` asks the server for
 * `assets/fixture-mark.png`, which it serves from the fixture's Assets folder, under a policy that
 * allows only the server itself (docs/server.md, "Images"). Run against the fixture server
 * (`Tests/ServerFixture`).
 */

const fixture = process.env["SPAR_FIXTURE_SERVER"] ?? "http://127.0.0.1:8770";

test("an asset image loads from the server at the size in its header", async ({ page }) => {
  const problems: string[] = [];
  page.on("console", (message) => {
    if (message.type() === "error" || message.type() === "warning") {
      problems.push(`${message.type()}: ${message.text()}`);
    }
  });
  page.on("pageerror", (error) => problems.push(`page error: ${error.message}`));
  const requested: string[] = [];
  page.on("request", (request) => {
    if (request.url().includes("/assets/")) {
      requested.push(new URL(request.url()).pathname);
    }
  });
  await page.goto(`${fixture}/`);
  const mark = page.getByRole("img", { name: "Fixture mark" });
  await expect(mark).toBeVisible();
  // 96 pixels at 2x, known from the header before the picture decodes.
  await expect(mark).toHaveAttribute("width", "48");
  await expect(mark).toHaveAttribute("src", "assets/fixture-mark.png");
  expect(await mark.evaluate((image: HTMLImageElement) => image.decode().then(() => image.naturalWidth))).toBe(96);
  expect(requested).toEqual(["/assets/fixture-mark.png"]);
  expect(problems).toEqual([]);
});

test("a remote picture is blocked by the policy, not fetched", async ({ page, browserName }) => {
  // The server config has WebKit bypass the policy, which it would otherwise refuse to draw under.
  test.skip(browserName === "webkit", "WebKit runs with the policy bypassed");
  await page.goto(`${fixture}/`);
  await expect(page.getByRole("img", { name: "Fixture mark" })).toBeVisible();
  const violation = await page.evaluate(
    () =>
      new Promise<string>((resolve) => {
        document.addEventListener("securitypolicyviolation", (event) => resolve(event.violatedDirective), { once: true });
        const image = new Image();
        image.src = "https://remote.example/mark.png";
      }),
  );
  expect(violation).toBe("img-src");
});
