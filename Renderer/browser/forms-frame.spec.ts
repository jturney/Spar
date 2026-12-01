import { fileURLToPath } from "node:url";
import { expect, test } from "@playwright/test";
import { build } from "esbuild";
import { openRenderer } from "./harness.ts";

/**
 * A forms field in a frame that gives it a width: the input is never wider than the frame, and
 * keeps its 200 px when the frame has room. The markup is the runtime's for
 * `CurrencyField(...).frame(width:)`, whose frame and field `FormsTests` checks; a field is
 * not flexible, so a wider frame leaves it its own width and places it by the frame's alignment.
 */

async function formsPlugin(): Promise<string> {
  const result = await build({
    entryPoints: [fileURLToPath(new URL("../src/plugins/forms.ts", import.meta.url))],
    bundle: true,
    write: false,
    format: "esm",
    target: "es2022",
  });
  return result.outputFiles[0]?.text ?? "";
}

const fields = [
  { tag: "spar-forms-number", attributes: `format="currency" currency="USD" label="Amount"` },
  { tag: "spar-forms-number", attributes: `format="percent" decimals="2" label="Rate"` },
  { tag: "spar-forms-number", attributes: `format="decimal" label="Copies"` },
  { tag: "spar-forms-date", attributes: `label="Start"` },
];

for (const field of fields) {
  test(`${field.tag} ${field.attributes.split(" ").pop()} fits a narrower frame and keeps its width in a wider one`, async ({
    page,
  }) => {
    await openRenderer(page);
    await page.addScriptTag({ type: "module", content: await formsPlugin() });
    await page.evaluate(
      ({ tag, attributes }) => {
        const root = document.getElementById("root") as HTMLElement;
        root.style.width = "400px";
        root.innerHTML = `
          <div class="spar-hstack spar-align-top">
            <div class="spar-frame spar-frame-center spar-sized-h" id="narrow" style="width:140px"><${tag} ${attributes}></${tag}></div>
            <div class="spar-frame spar-frame-center spar-sized-h" id="wide" style="width:300px"><${tag} ${attributes}></${tag}></div>
            <div class="spar-frame spar-frame-center" id="bare"><${tag} ${attributes}></${tag}></div>
          </div>`;
      },
      field,
    );
    const widths = await page.evaluate(() => {
      const width = (selector: string) => {
        const frame = document.querySelector(selector) as HTMLElement;
        const input = frame.querySelector("input") as HTMLElement;
        const bounds = frame.getBoundingClientRect();
        const box = input.getBoundingClientRect();
        return {
          frame: Math.round(bounds.width),
          input: Math.round(box.width),
          inside: box.left >= bounds.left - 0.5 && box.right <= bounds.right + 0.5,
        };
      };
      return { narrow: width("#narrow"), wide: width("#wide"), bare: width("#bare") };
    });
    expect(widths.narrow).toEqual({ frame: 140, input: 140, inside: true });
    expect(widths.wide).toEqual({ frame: 300, input: 200, inside: true });
    expect(widths.bare.input).toBe(200);
  });
}
