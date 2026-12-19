import { createHash } from "node:crypto";
import { existsSync, readFileSync } from "node:fs";
import { extname } from "node:path";
import { fileURLToPath } from "node:url";
import { expect, type Page, test } from "@playwright/test";

/**
 * The `spar-web` command as another package uses it: `Tests/WebDownstream` depends on Spar, and
 * its Greeter app shows a card from its Badges extension. Build it first:
 *
 *   cd Tests/WebDownstream
 *   swift package --swift-sdk <Wasm SDK> --allow-writing-to-package-directory \
 *     spar-web --product Greeter --extension Badges=badges
 */

const page = new URL("../../Tests/WebDownstream/.build/spar-web/Greeter/", import.meta.url);

const types: Record<string, string> = {
  ".html": "text/html; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".wasm": "application/wasm",
  ".woff2": "font/woff2",
  ".json": "application/json",
};

/** Serves the page from disk over HTTPS, a secure context, and returns the problems it logs. */
async function open(browserPage: Page): Promise<string[]> {
  if (!existsSync(fileURLToPath(new URL("index.html", page)))) {
    throw new Error("Tests/WebDownstream isn't built with spar-web; see this file's comment");
  }
  const problems: string[] = [];
  browserPage.on("console", (message) => {
    if (message.type() === "error" || message.type() === "warning") {
      problems.push(`${message.type()}: ${message.text()}`);
    }
  });
  browserPage.on("pageerror", (error) => problems.push(`page error: ${error.message}`));
  await browserPage.route("https://spar.test/**", async (route) => {
    const path = new URL(route.request().url()).pathname;
    const file = new URL(`.${path === "/" ? "/index.html" : path}`, page);
    const type = types[extname(file.pathname)];
    if (type === undefined || !existsSync(fileURLToPath(file))) {
      await route.fulfill({ status: 404 });
      return;
    }
    await route.fulfill({ contentType: type, body: readFileSync(fileURLToPath(file)) });
  });
  await browserPage.goto("https://spar.test/");
  return problems;
}

test("an app from another package runs, with its stylesheet, font and extension", async ({ page: browserPage }) => {
  const problems = await open(browserPage);
  await expect(browserPage.getByText("Hello from a package that depends on Spar", { exact: true })).toBeVisible();
  await expect(browserPage).toHaveTitle("Greeter");
  // The stylesheet and its font loaded: the page's text is in Inter, so its face is loaded.
  const inter = await browserPage.evaluate(async () => {
    await document.fonts.ready;
    return [...document.fonts].filter((face) => face.family.replaceAll('"', "") === "Inter Variable").map((face) => face.status);
  });
  expect(inter).toContain("loaded");

  // The extension's card loads, once its hash checks out, and its events reach the app.
  await expect(browserPage.getByText("Badge for Greeter", { exact: true })).toBeVisible();
  await expect(browserPage.getByText("No badge yet", { exact: true })).toBeVisible();
  await browserPage.getByRole("button", { name: "Award" }).click();
  await expect(browserPage.getByText("Awarded to Greeter", { exact: true })).toBeVisible();
  expect(problems).toEqual([]);
});

test("the extension index lists each module with its SHA-256", () => {
  const index = JSON.parse(readFileSync(fileURLToPath(new URL("extensions.json", page)), "utf8")) as Record<
    string,
    { module: string; sha256: string }
  >;
  expect(Object.keys(index)).toEqual(["badges"]);
  expect(index["badges"]?.module).toBe("extensions/badges/Badges.wasm");
  const module = readFileSync(fileURLToPath(new URL("extensions/badges/Badges.wasm", page)));
  expect(index["badges"]?.sha256).toBe(createHash("sha256").update(module).digest("hex"));
});

test("a debug page offers the development tools' renderer", () => {
  const html = readFileSync(fileURLToPath(new URL("index.html", page)), "utf8");
  const settings = /<script type="application\/json" id="spar-page">(.*)<\/script>/.exec(html)?.[1];
  expect(settings).toBeDefined();
  const parsed = JSON.parse(settings ?? "{}") as { module: string; plugins: Record<string, string> };
  expect(parsed.module).toBe("Greeter.wasm");
  expect(Object.keys(parsed.plugins).sort()).toEqual(["charts", "datagrid", "devtools", "diagrams", "forms", "math"]);
});

test("a setting the app keeps with AppStorage is still there after a reload, in localStorage", async ({ page: browserPage }) => {
  const problems = await open(browserPage);
  await expect(browserPage.getByText("Greeted 0 times", { exact: true })).toBeVisible();
  await browserPage.getByRole("button", { name: "Greet" }).click();
  await browserPage.getByRole("button", { name: "Greet" }).click();
  await expect(browserPage.getByText("Greeted 2 times", { exact: true })).toBeVisible();
  // Kept under the app's name, so other apps on the origin don't collide.
  expect(await browserPage.evaluate(() => localStorage.getItem("spar:Greeter:greetings"))).toBe("2");

  await browserPage.reload();
  await expect(browserPage.getByText("Greeted 2 times", { exact: true })).toBeVisible();

  // A value of another type, as another version of the app might have left, reads as the default.
  await browserPage.evaluate(() => localStorage.setItem("spar:Greeter:greetings", '"many"'));
  await browserPage.reload();
  await expect(browserPage.getByText("Greeted 0 times", { exact: true })).toBeVisible();
  expect(problems).toEqual([]);
});

test("an app still runs, and keeps its settings for the page's life, where localStorage throws", async ({ page: browserPage }) => {
  // As a browser with blocked site data does: reading the property throws.
  await browserPage.addInitScript(() => {
    Object.defineProperty(window, "localStorage", {
      get() {
        throw new DOMException("blocked", "SecurityError");
      },
    });
  });
  await open(browserPage);
  await expect(browserPage.getByText("Greeted 0 times", { exact: true })).toBeVisible();
  await browserPage.getByRole("button", { name: "Greet" }).click();
  await expect(browserPage.getByText("Greeted 1 times", { exact: true })).toBeVisible();
});
