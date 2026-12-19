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

async function open(browserPage: Page, width = 800, gate?: Promise<void>): Promise<Opened> {
  const files = await plugins();
  const requested: string[] = [];
  await browserPage.setViewportSize({ width, height: 700 });
  await browserPage.route("https://spar.test/**", async (route) => {
    const path = new URL(route.request().url()).pathname;
    requested.push(path);
    const headers = { "content-security-policy": policy };
    const plugin = files.get(path.slice(1));
    if (gate !== undefined && path.startsWith("/plugins/")) {
      await gate;
    }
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
  return placeholder(builder, node, tex)
    .prop(node, ".tex", builder.str(tex))
    .prop(node, ".display", bool(display))
    .listen(node, "failure", handler)
    .insert(1, node);
}

/** A diagram as Swift sends it: it takes the width it is offered, and holds its source as muted text until it is drawn. */
function diagram(builder: FrameBuilder, node: number, source: string, handler = node): FrameBuilder {
  builder.create(node, "diagrams/mermaid").push({ op: "setClass", node, classes: builder.sid("spar-fill-h") });
  return placeholder(builder, node, source)
    .prop(node, ".source", builder.str(source))
    .listen(node, "failure", handler)
    .insert(1, node);
}

/** The text Swift puts in a formula or diagram until the page draws it: a Text child, which keeps line breaks. */
function placeholder(builder: FrameBuilder, node: number, source: string): FrameBuilder {
  const text = node + 1000;
  return builder
    .create(text, "span")
    .push({ op: "setClass", node: text, classes: builder.sid("spar-text spar-text-pre") })
    .text(text + 1000, source)
    .insert(text, text + 1000)
    .insert(node, text);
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

/** A diagram's natural width, its column, and the width its svg is drawn at, with its box's scroll width. */
const measureDiagram = (browserPage: Page, index = 0) =>
  browserPage.locator("spar-diagrams-mermaid").nth(index).evaluate((element) => {
    const svg = element.shadowRoot?.querySelector("svg") as SVGSVGElement;
    const box = element.getBoundingClientRect();
    return {
      column: element.clientWidth,
      box: box.width,
      svg: svg.getBoundingClientRect().width,
      height: svg.getBoundingClientRect().height,
      natural: svg.viewBox.baseVal.width,
      scrolls: element.scrollWidth > element.clientWidth + 1,
      page: document.documentElement.scrollWidth,
      view: document.documentElement.clientWidth,
    };
  });

const drawnDiagrams = (browserPage: Page, count: number) =>
  browserPage.waitForFunction(
    (count) =>
      document.querySelectorAll("spar-diagrams-mermaid").length === count &&
      [...document.querySelectorAll("spar-diagrams-mermaid")].every((element) => element.shadowRoot?.querySelector("svg") != null),
    count,
  );

test("a diagram keeps its natural size in a wide column, fits a column down to three quarters, and is drawn at three quarters and scrolls below that", async ({
  page: browserPage,
}) => {
  const opened = await open(browserPage, 1400);
  await opened.apply((builder) => diagram(builder, 2, FLOWCHART));
  await drawnDiagrams(browserPage, 1);
  const wide = await measureDiagram(browserPage);
  const natural = wide.natural;
  expect(natural).toBeGreaterThan(200);

  // A column wider than the diagram: it keeps its natural size.
  expect(wide.column).toBeGreaterThan(natural);
  expect(Math.abs(wide.svg - natural)).toBeLessThan(1);
  expect(wide.scrolls).toBe(false);

  // Moderately narrower, but needing at least three quarters: the diagram fits the column exactly.
  await browserPage.setViewportSize({ width: Math.round(natural * 0.85) + 16, height: 700 });
  await expect.poll(async () => (await measureDiagram(browserPage)).column).toBeLessThan(natural);
  await expect.poll(async () => { const m = await measureDiagram(browserPage); return Math.abs(m.svg - m.column); }).toBeLessThan(1);
  const fitted = await measureDiagram(browserPage);
  expect(fitted.column / natural).toBeGreaterThan(0.75);
  expect(Math.abs(fitted.svg - fitted.column)).toBeLessThan(1);
  expect(fitted.scrolls).toBe(false);
  expect(Math.abs(fitted.height / fitted.svg - wide.height / wide.svg)).toBeLessThan(0.005);

  // Much narrower: three quarters of its natural width, scrolling in its own box, the page unchanged.
  await browserPage.setViewportSize({ width: Math.round(natural * 0.5) + 16, height: 700 });
  await expect.poll(async () => Math.abs((await measureDiagram(browserPage)).svg - natural * 0.75)).toBeLessThan(1);
  const scrolled = await measureDiagram(browserPage);
  expect(Math.abs(scrolled.svg - natural * 0.75)).toBeLessThan(1);
  expect(scrolled.scrolls).toBe(true);
  expect(scrolled.box).toBeLessThanOrEqual(scrolled.view);
  expect(scrolled.page).toBe(scrolled.view);
  expect(Math.abs(scrolled.height / scrolled.svg - wide.height / wide.svg)).toBeLessThan(0.005);

  // And back: the drawing follows the column as it resizes.
  await browserPage.setViewportSize({ width: 1400, height: 700 });
  await expect.poll(async () => Math.abs((await measureDiagram(browserPage)).svg - natural)).toBeLessThan(1);
  expect((await measureDiagram(browserPage)).scrolls).toBe(false);
  expect(await opened.violations()).toEqual([]);
});

test("until it is drawn a formula or diagram shows its source, muted and monospaced with its line breaks, and the drawing replaces it", async ({
  page: browserPage,
}) => {
  let release: () => void = () => undefined;
  const gate = new Promise<void>((resolve) => (release = resolve));
  const opened = await open(browserPage, 800, gate);
  const source = "flowchart LR\n  A[Draft] --> B[Done]";
  await opened.apply((builder) => formula(builder, 2, QUADRATIC));
  await opened.apply((builder) => diagram(builder, 3, source));
  const math = browserPage.locator("spar-math-tex");
  const mermaid = browserPage.locator("spar-diagrams-mermaid");
  await browserPage.waitForTimeout(200);
  expect(opened.requested.filter((path) => path.startsWith("/plugins/")).length).toBeGreaterThan(0);

  // The modules haven't arrived: the space shows the source.
  await expect(math.locator(".spar-text")).toBeVisible();
  await expect(math.locator(".spar-text")).toHaveText(QUADRATIC);
  await expect(mermaid.locator(".spar-text")).toBeVisible();
  const look = await mermaid.locator(".spar-text").evaluate((text) => {
    const style = getComputedStyle(text);
    return { whiteSpace: style.whiteSpace, height: text.getBoundingClientRect().height, lineHeight: parseFloat(style.lineHeight) };
  });
  // The line break is kept: two lines tall. (The color and family are Swift's, checked in server-math.spec.ts.)
  expect(look.whiteSpace).toBe("pre-wrap");
  expect(look.height).toBeGreaterThan(look.lineHeight * 1.5);
  // Selecting the placeholder gives the source.
  const selected = await browserPage.evaluate(() => {
    const text = document.querySelector("spar-diagrams-mermaid .spar-text") as Node;
    window.getSelection()?.selectAllChildren(text);
    return window.getSelection()?.toString();
  });
  expect(selected).toBe(source);

  release();
  await expect(math.locator(".katex")).toHaveCount(1);
  await drawnDiagrams(browserPage, 1);
  // The drawing replaced the source: neither is left showing it.
  await expect(math.locator(".spar-text")).toBeHidden();
  await expect(mermaid.locator(".spar-text")).toBeHidden();
  expect(await mermaid.evaluate((element) => element.shadowRoot?.querySelector("slot") ?? null)).toBeNull();

  // A new source keeps the old drawing until the new one is ready: it never goes back to the source.
  await opened.apply((builder) => builder.prop(3, ".source", builder.str("flowchart LR\n  A[Draft] --> B[Reviewed]")));
  await expect(mermaid.locator(".spar-text")).toBeHidden();
  await expect.poll(() => mermaid.evaluate((element) => element.shadowRoot?.textContent?.includes("Reviewed") ?? false)).toBe(true);
  expect(await opened.violations()).toEqual([]);
});

test("a source the page can't read leaves nothing where its placeholder was", async ({ page: browserPage }) => {
  let release: () => void = () => undefined;
  const gate = new Promise<void>((resolve) => (release = resolve));
  const opened = await open(browserPage, 800, gate);
  await opened.apply((builder) => formula(builder, 2, String.raw`\frac{`));
  await opened.apply((builder) => diagram(builder, 3, "grph TD; A-->B"));
  await expect(browserPage.locator("spar-math-tex .spar-text")).toBeVisible();
  release();
  await expect.poll(opened.failures).toHaveLength(2);
  await expect(browserPage.locator("spar-math-tex .spar-text")).toBeHidden();
  await expect(browserPage.locator("spar-diagrams-mermaid .spar-text")).toBeHidden();
  expect(await browserPage.locator("spar-diagrams-mermaid").evaluate((element) => element.shadowRoot?.childElementCount)).toBe(0);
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
  expect((await opened.failures())[0]).not.toContain("registerPlugins");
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
