import { expect, test, type Page } from "@playwright/test";
import { openRenderer } from "./harness.ts";

/**
 * A flexible view under the anchor of a context menu or a popover fills its parent's space as
 * it does without one. The anchor takes no box, so the view is the stack's child in layout. The
 * markup is the runtime's for `frame(maxWidth: .infinity)` and `frame(maxHeight: .infinity)`.
 */

test.use({ colorScheme: "light", viewport: { width: 400, height: 600 } });

const anchors = ["spar-contextmenu-anchor", "spar-popover-anchor", "none"] as const;

/** Lays out `markup` in a root of the given size and returns the boxes of `#probe` and `#parent`. */
async function measure(page: Page, markup: string, size: { width: number; height: number }) {
  await openRenderer(page);
  return page.evaluate(
    ({ markup, size }) => {
      const root = document.getElementById("root") as HTMLElement;
      root.style.width = `${size.width}px`;
      root.style.height = `${size.height}px`;
      root.innerHTML = markup;
      const box = (id: string) => {
        const rect = (document.getElementById(id) as HTMLElement).getBoundingClientRect();
        return { width: Math.round(rect.width), height: Math.round(rect.height) };
      };
      return { probe: box("probe"), parent: box("parent") };
    },
    { markup, size },
  );
}

function wrap(anchor: (typeof anchors)[number], inner: string): string {
  return anchor === "none" ? inner : `<div class="${anchor}">${inner}</div>`;
}

for (const anchor of anchors) {
  test(`a view flexible across a column fills it under ${anchor}`, async ({ page }) => {
    const probe = `<div id="probe" class="spar-frame spar-frame-top-leading spar-fill-h"><div class="spar-text">short</div></div>`;
    const { probe: box, parent } = await measure(
      page,
      `<div id="parent" class="spar-vstack spar-align-leading">${wrap(anchor, probe)}</div>`,
      { width: 280, height: 300 },
    );
    expect(parent.width).toBe(280);
    expect(box.width).toBe(280);
  });

  test(`a view flexible along a row grows to fill it under ${anchor}`, async ({ page }) => {
    const probe = `<div id="probe" class="spar-frame spar-frame-top-leading spar-fill-h"><div class="spar-text">short</div></div>`;
    const { probe: box, parent } = await measure(
      page,
      `<div id="parent" class="spar-hstack spar-align-top spar-fill-h">${wrap(anchor, probe)}<div class="spar-text">tail</div></div>`,
      { width: 280, height: 300 },
    );
    expect(parent.width).toBe(280);
    expect(box.width).toBeGreaterThan(200);
  });

  test(`a view flexible across a row fills it under ${anchor}`, async ({ page }) => {
    const probe = `<div id="probe" class="spar-frame spar-frame-top-leading spar-fill-v"><div class="spar-text">short</div></div>`;
    const { probe: box, parent } = await measure(
      page,
      `<div id="parent" class="spar-hstack spar-align-top spar-sized-v" style="height:120px">${wrap(anchor, probe)}</div>`,
      { width: 280, height: 300 },
    );
    expect(parent.height).toBe(120);
    expect(box.height).toBe(120);
  });

  test(`a view flexible along a column grows to fill it under ${anchor}`, async ({ page }) => {
    const probe = `<div id="probe" class="spar-frame spar-frame-top-leading spar-fill-v"><div class="spar-text">short</div></div>`;
    const { probe: box, parent } = await measure(
      page,
      `<div id="parent" class="spar-vstack spar-align-leading spar-fill-v" style="height:300px">${wrap(anchor, probe)}<div class="spar-text">tail</div></div>`,
      { width: 280, height: 300 },
    );
    expect(parent.height).toBe(300);
    expect(box.height).toBeGreaterThan(200);
  });

  test(`a capped view fills its column up to the cap under ${anchor}`, async ({ page }) => {
    const probe = `<div id="probe" class="spar-frame spar-frame-top-leading spar-capped-h" style="max-width:200px"><div class="spar-text">short</div></div>`;
    const { probe: box } = await measure(
      page,
      `<div id="parent" class="spar-vstack spar-align-leading">${wrap(anchor, probe)}</div>`,
      { width: 280, height: 300 },
    );
    expect(box.width).toBe(200);
  });
}
