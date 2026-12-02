import { readdirSync, readFileSync } from "node:fs";
import { expect, test } from "@playwright/test";
import { applyFrame, openRenderer } from "./harness.ts";

/**
 * Applies each frame in `Tests/LayoutFixtures/` with the built renderer and stylesheet, and
 * checks every layout element's rectangle against the one `docs/layout.md` gives.
 */

const fixtures = new URL("../../Tests/LayoutFixtures/", import.meta.url);

interface Rect {
  element: string;
  x: number;
  y: number;
  width: number;
  height: number;
}

interface LayoutCase {
  description: string;
  container: { width: number; height: number };
  rects: Rect[];
}

/** The first classes of the elements a case measures; the Swift fixture test uses the same. */
const measured = ["spar-vstack", "spar-hstack", "spar-spacer", "spar-padding", "spar-frame", "spar-measured", "spar-scroll", "spar-scroll-content", "spar-zstack", "spar-layers", "spar-layer", "spar-grid", "spar-progress", "spar-slider", "spar-textfield", "spar-picker-button", "spar-search", "spar-fixed-size"];

const names = readdirSync(fixtures)
  .filter((file) => file.endsWith(".json"))
  .map((file) => file.slice(0, -".json".length))
  .sort();

test.beforeEach(async ({ page }) => {
  await openRenderer(page);
});

test("the layout fixtures are all here", () => {
  expect(names.length).toBe(46);
});

for (const name of names) {
  test(name, async ({ page: browserPage }) => {
    const layoutCase = JSON.parse(
      readFileSync(new URL(`${name}.json`, fixtures), "utf8"),
    ) as LayoutCase;
    const frame = readFileSync(new URL(`${name}.bin`, fixtures));

    const messages = await applyFrame(browserPage, frame, layoutCase.container);
    const rects = await browserPage.evaluate((measured) => {
      const root = document.getElementById("root") as HTMLElement;
      const origin = root.getBoundingClientRect();
      const round = (value: number) => Math.round(value * 100) / 100;
      return [...root.querySelectorAll("*")]
        .filter((element) => measured.includes(element.classList[0] ?? ""))
        .map((element) => {
          const rect = element.getBoundingClientRect();
          return {
            element: element.classList[0] ?? "",
            x: round(rect.x - origin.x),
            y: round(rect.y - origin.y),
            width: round(rect.width),
            height: round(rect.height),
          };
        });
    }, measured);

    expect(messages, "the renderer reported no errors").toEqual([]);
    expect(rects, layoutCase.description).toEqual(layoutCase.rects);
  });
}
