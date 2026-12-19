import { existsSync, readFileSync } from "node:fs";
import { extname } from "node:path";
import { fileURLToPath } from "node:url";
import { expect, type Page, test } from "@playwright/test";
import { buildPlugins } from "../scripts/desktop-assets.ts";
import { FrameBuilder } from "../test/encode.ts";

/**
 * The Math and Diagrams plugins in a real browser, under the policy a Spar server sends: no
 * inline styles, so KaTeX must draw through the CSSOM and Mermaid's theme must be moved out of
 * its `style` attributes. The plugin files are the ones `npm run build` writes, served as the
 * server serves them, with their stylesheet, fonts and chunks.
 */

const dist = new URL("../dist/", import.meta.url);

/** The policy of `SparServer`'s page (`Supervisor.swift`, `contentSecurityPolicy`). */
const policy =
  "default-src 'none'; script-src 'self'; style-src 'self'; font-src 'self'; img-src 'self' data:; " +
  "connect-src 'self'; frame-src 'self' blob:; frame-ancestors 'none'; base-uri 'none'; form-action 'none'";

const types: Record<string, string> = {
  ".js": "text/javascript; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".woff2": "font/woff2",
};

const page = `<!doctype html>
<html><head><meta charset="utf-8"><link rel="stylesheet" href="/spar.css"></head>
<body>
  <main id="root" class="spar-root"></main>
  <script type="module" src="/page.js"></script>
</body></html>`;

/** The page's script, a file of its own because the policy allows no inline script. */
const pageScript = `
import { Renderer } from "/spar-renderer.js";
window.violations = [];
document.addEventListener("securitypolicyviolation", (event) => {
  window.violations.push(event.effectiveDirective + " " + event.blockedURI + " " + (event.sample || ""));
});
window.sent = [];
window.renderer = new Renderer({
  root: document.getElementById("root"),
  send: (message) => window.sent.push(JSON.parse(message)),
  plugins: { math: "/plugins/math.js", diagrams: "/plugins/diagrams.js" },
});
window.renderer.start();
`;

let built: Promise<Map<string, Uint8Array>> | undefined;
const plugins = (): Promise<Map<string, Uint8Array>> => (built ??= buildPlugins());

interface Opened {
  /** Every path the page has requested, kept up to date. */
  requested: string[];
  builder: FrameBuilder;
  /** The bytes of each plugin script and chunk the page has fetched, by path. */
  apply(build: (builder: FrameBuilder) => FrameBuilder): Promise<void>;
  violations(): Promise<string[]>;
  failures(): Promise<(string | undefined)[]>;
}

async function open(browserPage: Page, width = 800): Promise<Opened> {
  const files = await plugins();
  const requested: string[] = [];
  await browserPage.setViewportSize({ width, height: 700 });
  await browserPage.route("https://spar.test/**", async (route) => {
    const path = new URL(route.request().url()).pathname;
    requested.push(path);
    const headers = { "content-security-policy": policy };
    const plugin = files.get(path.slice(1));
    if (path === "/") {
      await route.fulfill({ contentType: "text/html", body: page, headers });
    } else if (path === "/page.js") {
      await route.fulfill({ contentType: types[".js"] ?? "", body: pageScript, headers });
    } else if (plugin !== undefined && path.startsWith("/plugins/")) {
      await route.fulfill({ contentType: types[extname(path)] ?? "text/plain", body: Buffer.from(plugin), headers });
    } else if (existsSync(fileURLToPath(new URL(`.${path}`, dist))) && types[extname(path)] !== undefined) {
      await route.fulfill({ contentType: types[extname(path)] ?? "", body: readFileSync(new URL(`.${path}`, dist)), headers });
    } else {
      await route.fulfill({ status: 404 });
    }
  });
  await browserPage.goto("https://spar.test/");
  await browserPage.waitForFunction(() => "renderer" in window);
  const builder = new FrameBuilder();
  return {
    requested,
    builder,
    apply: async (build) => {
      const frame = build(builder).frame();
      await browserPage.evaluate(
        (bytes) => (window as unknown as { renderer: { receive(frame: Uint8Array): unknown[] } }).renderer.receive(new Uint8Array(bytes)),
        [...frame],
      );
    },
    violations: () => browserPage.evaluate(() => (window as unknown as { violations: string[] }).violations),
    failures: () =>
      browserPage.evaluate(() =>
        (window as unknown as { sent: { t: string; kind?: string; value?: string }[] }).sent
          .filter((message) => message.t === "event" && message.kind === "failure")
          .map((message) => message.value),
      ),
  };
}

const bool = (value: boolean) => ({ type: "bool", value }) as const;

/** A formula as Swift sends it: the element, its properties, and a listener for its failure. */
function formula(builder: FrameBuilder, node: number, tex: string, display = true, handler = node): FrameBuilder {
  // Display math takes the width it is offered, which the runtime marks with this class.
  if (display) {
    builder.create(node, "math/tex").push({ op: "setClass", node, classes: builder.sid("spar-fill-h") });
  } else {
    builder.create(node, "math/tex");
  }
  return builder
    .prop(node, ".tex", builder.str(tex))
    .prop(node, ".display", bool(display))
    .listen(node, "failure", handler)
    .insert(1, node);
}

function diagram(builder: FrameBuilder, node: number, source: string, handler = node): FrameBuilder {
  return builder
    .create(node, "diagrams/mermaid")
    .prop(node, ".source", builder.str(source))
    .listen(node, "failure", handler)
    .insert(1, node);
}

const FLOWCHART = "flowchart LR\n  A[Draft] --> B{Review}\n  B -->|yes| C[Done]\n  B -->|no| A";
const QUADRATIC = String.raw`x = \frac{-b \pm \sqrt{b^2 - 4ac}}{2a}`;

/** Waits for the fonts a drawing asked for. */
const settle = (browserPage: Page) => browserPage.evaluate(() => document.fonts.ready.then(() => undefined));

test("neither module is requested before its element appears, and each only for its own", async ({ page: browserPage }) => {
  const opened = await open(browserPage);
  await opened.apply((builder) => builder.create(2, "div").insert(1, 2));
  await browserPage.waitForTimeout(150);
  expect(opened.requested.filter((path) => path.startsWith("/plugins/"))).toEqual([]);

  await opened.apply((builder) => formula(builder, 3, QUADRATIC));
  await expect(browserPage.locator("spar-math-tex .katex")).toHaveCount(1);
  await settle(browserPage);
  const paths = opened.requested.filter((path) => path.startsWith("/plugins/"));
  expect(paths).toContain("/plugins/math.js");
  expect(paths).toContain("/plugins/math.css");
  // KaTeX's fonts load as glyphs need them: the main face, not all twenty.
  expect(paths.filter((path) => path.endsWith(".woff2")).length).toBeGreaterThan(0);
  expect(paths.filter((path) => path.endsWith(".woff2")).length).toBeLessThan(20);
  expect(paths.some((path) => path.includes("diagrams"))).toBe(false);
  expect(await opened.violations()).toEqual([]);

  await opened.apply((builder) => diagram(builder, 4, FLOWCHART));
  await expect(browserPage.locator("spar-diagrams-mermaid").first()).toBeVisible();
  await browserPage.waitForFunction(() => document.querySelector("spar-diagrams-mermaid")?.shadowRoot?.querySelector("svg") != null);
  expect(opened.requested.filter((path) => path.startsWith("/plugins/diagrams")).length).toBeGreaterThan(1);
  expect(await opened.violations()).toEqual([]);
});

test("a formula draws under the server's policy with no violation, its TeX is what a copy gives, and a failure is reported once", async ({
  page: browserPage,
}) => {
  const opened = await open(browserPage);
  await opened.apply((builder) => formula(builder, 2, QUADRATIC));
  const math = browserPage.locator("spar-math-tex");
  await expect(math.locator(".katex-display .katex")).toHaveCount(1);
  await settle(browserPage);
  expect(await opened.violations()).toEqual([]);
  // The stylesheet is in: the fraction rule is a drawn line.
  const rule = await math.locator(".frac-line").first().evaluate((line) => getComputedStyle(line).borderBottomWidth);
  expect(parseFloat(rule)).toBeGreaterThan(0);
  // KaTeX's copy handler puts the TeX on the clipboard.
  const copied = await browserPage.evaluate(() => {
    const selection = window.getSelection();
    selection?.selectAllChildren(document.querySelector("spar-math-tex") as Node);
    let text = "";
    const event = new ClipboardEvent("copy", { clipboardData: new DataTransfer(), bubbles: true, cancelable: true });
    document.dispatchEvent(event);
    text = event.clipboardData?.getData("text/plain") ?? "";
    return text;
  });
  expect(copied).toBe(`$$${QUADRATIC}$$`);

  // A parse error shows nothing and is reported once, however often it is set again.
  await opened.apply((builder) => formula(builder, 3, String.raw`\frac{`));
  await expect.poll(opened.failures).toHaveLength(1);
  expect((await opened.failures())[0]).toMatch(/KaTeX parse error/);
  await expect(browserPage.locator("spar-math-tex").nth(1)).toBeEmpty();
  await opened.apply((builder) => builder.prop(3, ".tex", builder.str(String.raw`\frac{`)).prop(3, ".display", bool(false)));
  await browserPage.waitForTimeout(100);
  expect(await opened.failures()).toHaveLength(1);
  // A change of the TeX draws it again, and a new failure is a new report.
  await opened.apply((builder) => builder.prop(3, ".tex", builder.str("x^2")));
  await expect(browserPage.locator("spar-math-tex").nth(1).locator(".katex")).toHaveCount(1);
  await opened.apply((builder) => builder.prop(3, ".tex", builder.str(String.raw`\undefinedcommand`)));
  await expect.poll(opened.failures).toHaveLength(2);
  expect(await opened.violations()).toEqual([]);
});

test("display math wider than the page scrolls inside its own box and never widens the page", async ({ page: browserPage }) => {
  const opened = await open(browserPage, 320);
  const wide = Array.from({ length: 40 }, (_, index) => `a_{${index}}`).join(" + ");
  await opened.apply((builder) => formula(builder, 2, wide));
  const math = browserPage.locator("spar-math-tex");
  await expect(math.locator(".katex")).toHaveCount(1);
  await settle(browserPage);
  const sizes = await math.evaluate((element) => ({
    client: element.clientWidth,
    scroll: element.scrollWidth,
    page: document.documentElement.scrollWidth,
    view: document.documentElement.clientWidth,
  }));
  expect(sizes.client).toBeLessThanOrEqual(320);
  expect(sizes.scroll).toBeGreaterThan(sizes.client);
  expect(sizes.page).toBe(sizes.view);
  expect(await math.evaluate((element) => getComputedStyle(element).overflowX)).toBe("auto");
  expect(await opened.violations()).toEqual([]);
});

test("short display math is centred in the space it has, and text style sits at the start", async ({ page: browserPage }) => {
  const opened = await open(browserPage, 500);
  await opened.apply((builder) => formula(builder, 2, "x^2 + y^2 = z^2").create(4, "div").insert(1, 4));
  await opened.apply((builder) => formula(builder, 3, "x^2 + y^2 = z^2", false));
  const math = browserPage.locator("spar-math-tex");
  await expect(math.locator(".katex")).toHaveCount(2);
  await settle(browserPage);
  // The space between the box's edges and the drawn formula, which is what centring splits.
  const place = (index: number) =>
    math.nth(index).evaluate((element) => {
      const host = element.getBoundingClientRect();
      const bases = [...element.querySelectorAll(".katex-html > .katex-base")].map((base) => base.getBoundingClientRect());
      return {
        left: Math.min(...bases.map((box) => box.left)) - host.left,
        right: host.right - Math.max(...bases.map((box) => box.right)),
        width: host.width,
      };
    });
  const display = await place(0);
  expect(display.width).toBeGreaterThan(400);
  expect(display.left).toBeGreaterThan(100);
  expect(Math.abs(display.left - display.right)).toBeLessThan(2);
  const text = await place(1);
  expect(text.left).toBeLessThan(2);
  expect(text.width).toBeLessThan(150);
});

test("a flowchart draws under the policy with its theme, loads part of Mermaid, and the diagram's text can be selected", async ({
  page: browserPage,
}) => {
  const files = await plugins();
  const opened = await open(browserPage);
  await opened.apply((builder) => diagram(builder, 2, FLOWCHART));
  const host = browserPage.locator("spar-diagrams-mermaid");
  await browserPage.waitForFunction(() => document.querySelector("spar-diagrams-mermaid")?.shadowRoot?.querySelector("svg .node") != null);
  expect(await opened.violations()).toEqual([]);
  const look = await host.evaluate((element) => {
    const svg = element.shadowRoot?.querySelector("svg") as SVGSVGElement;
    const node = svg.querySelector(".node rect, .node polygon, .node path") as SVGElement;
    return {
      fill: getComputedStyle(node).fill,
      label: svg.textContent,
      styleAttributes: svg.querySelectorAll("[style]").length,
    };
  });
  // The default theme's node fill, not the black a refused style leaves.
  expect(look.fill).not.toBe("rgb(0, 0, 0)");
  expect(look.fill).not.toBe("none");
  expect(look.label).toContain("Review");
  const chunks = opened.requested.filter((path) => path.startsWith("/plugins/diagrams/"));
  const sent = chunks.reduce((sum, path) => sum + (files.get(path.slice(1))?.length ?? 0), 0);
  const all = [...files].filter(([name]) => name.startsWith("plugins/diagrams/")).reduce((sum, [, bytes]) => sum + bytes.length, 0);
  expect(chunks.length).toBeGreaterThan(0);
  expect(chunks.length).toBeLessThan(files.size / 2);
  expect(sent).toBeLessThan(all / 2);
  console.log(`flowchart: ${chunks.length} chunks, ${sent} bytes of ${all} (${files.get("plugins/diagrams.js")?.length} in diagrams.js)`);
});

test("a diagram is set in the design system's font, whether its element appears before or after the module loads", async ({ page: browserPage }) => {
  const opened = await open(browserPage);
  await opened.apply((builder) => diagram(builder, 2, FLOWCHART));
  await browserPage.waitForFunction(() => document.querySelector("spar-diagrams-mermaid")?.shadowRoot?.querySelector("svg .node") != null);
  // The module has loaded; this element is created, given its source and only then put in the page.
  await opened.apply((builder) => diagram(builder, 3, "flowchart LR\n  X[Second] --> Y[Diagram]"));
  await browserPage.waitForFunction(() =>
    [...document.querySelectorAll("spar-diagrams-mermaid")].every((element) => element.shadowRoot?.querySelector("svg .node") != null),
  );
  const families = await browserPage.locator("spar-diagrams-mermaid").evaluateAll((elements) =>
    elements.map((element) => {
      const label = element.shadowRoot?.querySelector("svg .nodeLabel, svg text") as Element;
      return getComputedStyle(label).fontFamily;
    }),
  );
  expect(families).toHaveLength(2);
  for (const family of families) {
    expect(family).toContain("Inter Variable");
  }
  expect(await opened.violations()).toEqual([]);
});

test("a diagram is as wide as it draws up to its column, and a wider one scales down to the column", async ({ page: browserPage }) => {
  const opened = await open(browserPage, 900);
  const wide = `flowchart LR\n${Array.from({ length: 8 }, (_, index) => `  N${index}[Step number ${index} of the process] --> N${index + 1}[Step number ${index + 1} of the process]`).join("\n")}`;
  await opened.apply((builder) => diagram(builder, 2, wide).create(4, "div").insert(1, 4));
  await opened.apply((builder) => diagram(builder, 3, "flowchart LR\n  A --> B"));
  await browserPage.waitForFunction(() =>
    document.querySelectorAll("spar-diagrams-mermaid").length === 2 &&
    [...document.querySelectorAll("spar-diagrams-mermaid")].every((element) => element.shadowRoot?.querySelector("svg") != null),
  );
  const measure = (index: number) =>
    browserPage.locator("spar-diagrams-mermaid").nth(index).evaluate((element) => {
      const svg = element.shadowRoot?.querySelector("svg") as SVGSVGElement;
      return {
        column: element.parentElement?.clientWidth ?? 0,
        svg: svg.getBoundingClientRect().width,
        height: svg.getBoundingClientRect().height,
        natural: svg.viewBox.baseVal.width,
        page: document.documentElement.scrollWidth,
        view: document.documentElement.clientWidth,
      };
    });
  // In a column that holds the narrow diagram, it keeps its natural size; the wide one is scaled.
  const small = await measure(1);
  expect(small.natural).toBeLessThan(small.column);
  expect(Math.abs(small.svg - small.natural)).toBeLessThan(1);
  const wideHere = await measure(0);
  expect(wideHere.natural).toBeGreaterThan(wideHere.column);
  expect(Math.abs(wideHere.svg - wideHere.column)).toBeLessThan(1);

  // In a column narrower than both, both scale down to it and keep their proportions.
  await browserPage.setViewportSize({ width: 220, height: 700 });
  await expect.poll(async () => (await measure(1)).svg).toBeLessThanOrEqual(220);
  for (const index of [0, 1]) {
    const scaled = await measure(index);
    expect(scaled.svg).toBeLessThanOrEqual(scaled.column);
    expect(scaled.svg).toBeGreaterThan(scaled.column - 2);
    expect(scaled.page).toBe(scaled.view);
  }
  const before = { ...small };
  const after = await measure(1);
  expect(Math.abs(after.height / after.svg - before.height / before.svg)).toBeLessThan(0.01);
  expect(await opened.violations()).toEqual([]);
});

test("a diagram that doesn't parse shows nothing and is reported once with Mermaid's message; a new source draws", async ({
  page: browserPage,
}) => {
  const opened = await open(browserPage);
  await opened.apply((builder) => diagram(builder, 2, "flowchart LR\n  A --> \n  B[[["));
  await expect.poll(opened.failures).toHaveLength(1);
  const message = (await opened.failures())[0] ?? "";
  expect(message.split("\n").length).toBeGreaterThan(1);
  expect(await browserPage.locator("spar-diagrams-mermaid").evaluate((element) => element.shadowRoot?.childElementCount)).toBe(0);
  // The same source again, and a scheme change that draws it again, are not new failures.
  await browserPage.emulateMedia({ colorScheme: "dark" });
  await browserPage.waitForTimeout(300);
  expect(await opened.failures()).toHaveLength(1);
  await opened.apply((builder) => builder.prop(2, ".source", builder.str("flowchart LR\n  A --> B")));
  await browserPage.waitForFunction(() => document.querySelector("spar-diagrams-mermaid")?.shadowRoot?.querySelector("svg") != null);
  expect(await opened.failures()).toHaveLength(1);
  expect(await opened.violations()).toEqual([]);
  // No error drawing is left in the page.
  expect(await browserPage.evaluate(() => document.querySelectorAll("body > [id^='dspar-mermaid'], body > svg[id^='spar-mermaid']").length)).toBe(0);
});

test("an unknown diagram type and a syntax error in another type are each reported with Mermaid's message", async ({ page: browserPage }) => {
  const opened = await open(browserPage);
  await opened.apply((builder) => diagram(builder, 2, "grph TD; A-->B"));
  await expect.poll(opened.failures).toHaveLength(1);
  expect((await opened.failures())[0]).toContain("No diagram type detected");
  await opened.apply((builder) => diagram(builder, 3, "sequenceDiagram\n  A->>B\n  A-->>>>B: x"));
  await expect.poll(opened.failures).toHaveLength(2);
  expect((await opened.failures())[1]).toMatch(/line 2/);
  for (const index of [0, 1]) {
    expect(await browserPage.locator("spar-diagrams-mermaid").nth(index).evaluate((element) => element.shadowRoot?.childElementCount)).toBe(0);
  }
  expect(await opened.violations()).toEqual([]);
});

test("the diagram is drawn again, in the dark theme, when the colour scheme changes", async ({ page: browserPage }) => {
  await browserPage.emulateMedia({ colorScheme: "light" });
  const opened = await open(browserPage);
  await opened.apply((builder) => diagram(builder, 2, FLOWCHART));
  const fill = () =>
    browserPage.locator("spar-diagrams-mermaid").evaluate((element) => {
      const node = element.shadowRoot?.querySelector("svg .node rect, svg .node polygon, svg .node path");
      return node === null || node === undefined ? "" : getComputedStyle(node).fill;
    });
  await expect.poll(fill).not.toBe("");
  const light = await fill();
  await browserPage.emulateMedia({ colorScheme: "dark" });
  await expect.poll(fill).not.toBe(light);
  expect(await opened.violations()).toEqual([]);
});
