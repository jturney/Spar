import { expect, test, type Page } from "@playwright/test";
import { applyFrame, fixture, openRenderer } from "./harness.ts";

/**
 * The small visual modifiers and the accessibility modifiers, from
 * `Tests/VisualFixtures/modifiers.bin`: screenshots in light and dark, what the modifiers do to
 * geometry and paint, and what assistive technology is told.
 */

async function open(page: Page): Promise<void> {
  await openRenderer(page);
  expect(await applyFrame(page, fixture("VisualFixtures/modifiers.bin"), { width: "auto", height: "auto" })).toEqual([]);
  await page.evaluate(() => document.fonts.ready);
  expect(await page.evaluate(() => document.fonts.check("14px 'Inter Variable'"))).toBe(true);
}

/** A token's color, as the browser computes it, for comparing with an element's. */
function tokenColor(page: Page, token: string): Promise<string> {
  return page.evaluate((name) => {
    const probe = document.createElement("div");
    probe.style.color = `var(${name})`;
    document.body.append(probe);
    const value = getComputedStyle(probe).color;
    probe.remove();
    return value;
  }, token);
}

for (const scheme of ["light", "dark"] as const) {
  test.describe(scheme, () => {
    test.use({ colorScheme: scheme, viewport: { width: 560, height: 900 } });

    test.beforeEach(async ({ page }) => open(page));

    test("every modifier", async ({ page }) => {
      await expect(page.locator("#root")).toHaveScreenshot(`modifiers-${scheme}.png`);
    });

    test("keyboard focus on a bordered button", async ({ page }) => {
      await page.keyboard.press("Shift");
      const button = page.getByRole("button", { name: "Bordered button" });
      await button.focus();
      await expect(button).toBeFocused();
      await expect(page.locator("#root")).toHaveScreenshot(`modifiers-focus-${scheme}.png`);
    });
  });
}

test.describe("geometry and paint", () => {
  test.use({ colorScheme: "light", viewport: { width: 560, height: 900 } });
  test.beforeEach(async ({ page }) => open(page));

  test("a border does not change the size of what it surrounds", async ({ page }) => {
    const field = page.getByText("Field", { exact: true }).locator("..");
    const before = await field.boundingBox();
    expect(before).not.toBeNull();
    const style = await field.evaluate((element) => {
      const computed = getComputedStyle(element);
      return {
        border: computed.borderTopWidth,
        outline: computed.outlineWidth,
        offset: computed.outlineOffset,
        outlineStyle: computed.outlineStyle,
      };
    });
    expect(style).toEqual({ border: "0px", outline: "1px", offset: "-1px", outlineStyle: "solid" });
    await field.evaluate((element) => element.classList.remove("spar-border-field"));
    expect(await field.boundingBox()).toEqual(before);
  });

  test("a clip rounds and clips the box, whatever is inside", async ({ page }) => {
    const large = page.getByText("Large", { exact: true }).locator("..");
    const style = await large.evaluate((element) => {
      const computed = getComputedStyle(element);
      return { radius: computed.borderTopLeftRadius, overflow: computed.overflowX };
    });
    expect(style.radius).toBe("10px");
    expect(["clip", "hidden"]).toContain(style.overflow);
    const circle = page.getByText("Circle", { exact: true }).locator("..");
    expect(await circle.evaluate((element) => getComputedStyle(element).borderTopLeftRadius)).toBe("50%");
    const button = page.getByRole("button", { name: "Clipped" });
    expect(await button.evaluate((element) => getComputedStyle(element).borderTopLeftRadius)).toBe("10px");
  });

  test("opacity fades the element and leaves it in the accessibility tree", async ({ page }) => {
    const button = page.getByRole("button", { name: "30%" });
    expect(await button.evaluate((element) => getComputedStyle(element).opacity)).toBe("0.3");
    await expect(button).toBeVisible();
  });

  test("a tint remaps the accent for its button and switch only", async ({ page }) => {
    const background = (name: string) =>
      page.getByRole("button", { name, exact: true }).evaluate((element) => getComputedStyle(element).backgroundColor);
    const accent = await tokenColor(page, "--spar-color-accent");
    const destructive = await tokenColor(page, "--spar-color-destructive");
    expect(await background("Default")).toBe(accent);
    expect(await background("Destructive")).toBe(destructive);
    // `.tint(.accent)` inside `.tint(.destructive)` is the accent again.
    expect(await background("Back to accent")).toBe(accent);
    const destructiveText = await page
      .getByRole("button", { name: "Destructive", exact: true })
      .evaluate((element) => getComputedStyle(element).color);
    expect(destructiveText).toBe(await tokenColor(page, "--spar-color-text-on-destructive"));
    const track = (name: string) =>
      page.getByRole("switch", { name }).evaluate((element) => getComputedStyle(element, "::after").backgroundColor);
    expect(await track("Tinted")).toBe(destructive);
    expect(await track("Plain")).toBe(await tokenColor(page, "--spar-color-switch-on"));
  });

  test("a tint between a prominent button style and its button applies", async ({ page }) => {
    // The classes `.buttonStyle(.borderedProminent)` and `.tint(.destructive)` put on the
    // elements they modify, with the tint below the style.
    const colors = await page.evaluate(() => {
      const style = document.createElement("div");
      style.className = "spar-button-style-bordered-prominent";
      const tint = document.createElement("div");
      tint.className = "spar-tint-destructive";
      const button = document.createElement("button");
      button.className = "spar-button";
      button.textContent = "Delete";
      tint.append(button);
      style.append(tint);
      document.body.append(style);
      const computed = getComputedStyle(button);
      const result = { background: computed.backgroundColor, text: computed.color };
      style.remove();
      return result;
    });
    expect(colors.background).toBe(await tokenColor(page, "--spar-color-destructive"));
    expect(colors.text).toBe(await tokenColor(page, "--spar-color-text-on-destructive"));
  });

  /**
   * A button's colors with the classes the modifiers put on the elements they modify, outside in:
   * each entry is the classes of one nested element, and the last is the button's own.
   */
  async function buttonColors(page: Page, chain: string[], role?: "destructive") {
    return page.evaluate(
      ({ chain, role }) => {
        const outer = document.createElement("div");
        let parent: HTMLElement = outer;
        for (const classes of chain.slice(0, -1)) {
          const element = document.createElement("div");
          element.className = classes;
          parent.append(element);
          parent = element;
        }
        const button = document.createElement("button");
        button.className = ["spar-button", role ? "spar-button-destructive" : "", chain[chain.length - 1]]
          .filter(Boolean)
          .join(" ");
        button.textContent = "Delete";
        parent.append(button);
        document.body.append(outer);
        const computed = getComputedStyle(button);
        const result = { background: computed.backgroundColor, text: computed.color };
        outer.remove();
        return result;
      },
      { chain, role },
    );
  }

  test("a destructive button keeps the fill of its style", async ({ page }) => {
    const destructive = await tokenColor(page, "--spar-color-destructive");
    const onDestructive = await tokenColor(page, "--spar-color-text-on-destructive");
    const textDestructive = await tokenColor(page, "--spar-color-text-destructive");
    const control = await tokenColor(page, "--spar-color-control");
    // The default style and the prominent style fill with the destructive color.
    for (const chain of [[""], ["spar-button-style-bordered-prominent", ""]]) {
      expect(await buttonColors(page, chain, "destructive")).toEqual({ background: destructive, text: onDestructive });
    }
    // The bordered style keeps its background and takes the destructive text color.
    for (const chain of [["spar-button-style-bordered", ""], ["", "spar-button-style-bordered"]]) {
      expect(await buttonColors(page, chain, "destructive")).toEqual({ background: control, text: textDestructive });
    }
    expect(await buttonColors(page, ["spar-button-style-borderless", ""], "destructive")).toEqual({
      background: "rgba(0, 0, 0, 0)",
      text: textDestructive,
    });
    // The nearest style wins.
    expect(
      await buttonColors(page, ["spar-button-style-bordered", "spar-button-style-bordered-prominent", ""], "destructive"),
    ).toEqual({ background: destructive, text: onDestructive });
  });

  test("a destructive button's hover and pressed colors follow its style", async ({ page }) => {
    const background = async (style: string, state: "rest" | "hover" | "pressed") => {
      await page.evaluate((style) => {
        document.body.innerHTML = `<div class="${style}"><button class="spar-button spar-button-destructive" id="probe">Delete</button></div>`;
      }, style);
      const probe = page.locator("#probe");
      if (state !== "rest") await probe.hover();
      if (state === "pressed") await page.mouse.down();
      // The color transition is short; wait it out.
      await page.waitForTimeout(300);
      const value = await probe.evaluate((element) => getComputedStyle(element).backgroundColor);
      if (state === "pressed") await page.mouse.up();
      return value;
    };
    expect(await background("spar-button-style-bordered", "hover")).toBe(
      await tokenColor(page, "--spar-color-control-hover"),
    );
    expect(await background("spar-button-style-bordered", "pressed")).toBe(
      await tokenColor(page, "--spar-color-control-hover"),
    );
    expect(await background("spar-button-style-borderless", "hover")).toBe(
      await tokenColor(page, "--spar-color-control-hover"),
    );
    expect(await background("spar-button-style-borderless", "pressed")).toBe(await tokenColor(page, "--spar-color-control"));
    expect(await background("", "hover")).toBe(await tokenColor(page, "--spar-color-destructive-hover"));
    expect(await background("spar-button-style-bordered-prominent", "pressed")).toBe(
      await tokenColor(page, "--spar-color-destructive-pressed"),
    );
  });

  test("a foreground style colors the label of a bordered or borderless button", async ({ page }) => {
    const textDestructive = await tokenColor(page, "--spar-color-text-destructive");
    const text = await tokenColor(page, "--spar-color-text");
    const onAccent = await tokenColor(page, "--spar-color-text-on-accent");
    const fg = "spar-foreground-destructive";
    for (const style of ["spar-button-style-bordered", "spar-button-style-borderless"]) {
      // On the button, on a container around it, in either order against the style, and on the
      // element that has the style.
      expect((await buttonColors(page, [`${style} ${fg}`])).text).toBe(textDestructive);
      expect((await buttonColors(page, [style, fg])).text).toBe(textDestructive);
      expect((await buttonColors(page, [fg, style])).text).toBe(textDestructive);
      expect((await buttonColors(page, [fg, style, ""])).text).toBe(textDestructive);
      expect((await buttonColors(page, [`${style} ${fg}`, ""])).text).toBe(textDestructive);
      // Without one, the text color.
      expect((await buttonColors(page, [style, ""])).text).toBe(text);
    }
    // The nearest foreground style wins.
    expect((await buttonColors(page, ["spar-button-style-bordered", fg, "spar-foreground-accent"])).text).toBe(
      await tokenColor(page, "--spar-color-text-accent"),
    );
    // A background sets a foreground for its labels, but not for a bordered button's.
    expect((await buttonColors(page, ["spar-bg-accent", "spar-button-style-bordered"])).text).toBe(text);
    // A filled button, which the text tokens are not made for, keeps its own.
    for (const chain of [
      [fg],
      [`spar-button-style-bordered-prominent ${fg}`],
      [fg, "spar-button-style-bordered-prominent", ""],
      ["spar-button-style-bordered", fg, "spar-button-style-bordered-prominent"],
      ["spar-button-style-bordered-prominent", fg],
    ]) {
      expect((await buttonColors(page, chain)).text).toBe(onAccent);
    }
    // Nor does a destructive fill take one.
    const onDestructive = await tokenColor(page, "--spar-color-text-on-destructive");
    expect((await buttonColors(page, [fg, "spar-foreground-accent"], "destructive")).text).toBe(onDestructive);
    expect(
      (await buttonColors(page, ["spar-foreground-accent", "spar-button-style-bordered-prominent"], "destructive")).text,
    ).toBe(onDestructive);
  });

  test("foreground styles use the text tokens", async ({ page }) => {
    const text = (style: string) =>
      page.locator(`.spar-foreground-${style}`).evaluate((element) => getComputedStyle(element).color);
    expect(await text("accent")).toBe(await tokenColor(page, "--spar-color-text-accent"));
    expect(await text("destructive")).toBe(await tokenColor(page, "--spar-color-text-destructive"));
  });
});

test.describe("accessibility", () => {
  test.use({ colorScheme: "light", viewport: { width: 560, height: 900 } });
  test.beforeEach(async ({ page }) => open(page));

  test("the snapshot names the labelled and hidden elements", async ({ page }) => {
    const snapshot = await page.locator("#root").ariaSnapshot();
    expect(snapshot).toContain('img "Four out of five stars"');
    expect(snapshot).toContain('button "Run"');
    // Hidden decoration is not in the tree.
    expect(snapshot).not.toContain("Decoration");
  });

  test("the accessible description comes from aria-description", async ({ page }) => {
    const run = page.getByRole("button", { name: "Run" });
    expect(await run.getAttribute("aria-description")).toBe("Starts the nightly run");
    await expect(run).toHaveAccessibleDescription("Starts the nightly run");
  });
});

test.describe("accessibility tree", () => {
  test.use({ colorScheme: "light", viewport: { width: 560, height: 900 } });

  test("the engine's own accessibility tree carries the description", async ({ page, browserName }) => {
    // Only Chromium has a protocol for the engine's tree. Playwright's own name and description
    // computation, used by `toHaveAccessibleDescription`, is not the engine's.
    test.skip(browserName !== "chromium", "the engine's accessibility tree is only reachable in Chromium");
    await open(page);
    const session = await page.context().newCDPSession(page);
    const { nodes } = (await session.send("Accessibility.getFullAXTree")) as {
      nodes: { role?: { value: string }; name?: { value: string }; description?: { value: string } }[];
    };
    const run = nodes.find((node) => node.role?.value === "button" && node.name?.value === "Run");
    expect(run?.description?.value).toBe("Starts the nightly run");
    const stars = nodes.find((node) => node.role?.value === "image" && node.name?.value === "Four out of five stars");
    expect(stars).toBeDefined();
  });
});
