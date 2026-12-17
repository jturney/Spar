import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import { describe, test } from "node:test";

/**
 * The theme's two guarantees: stylesheets read only tokens, and every color pair used for text
 * or for a control's outline has enough contrast.
 */

const cssDirectory = new URL("../css/", import.meta.url);
const tokensFile = "tokens.css";

function read(file: string): string {
  return readFileSync(new URL(file, cssDirectory), "utf8");
}

function withoutComments(css: string): string {
  return css.replace(/\/\*[\s\S]*?\*\//g, "");
}

/** Every `property: value` declaration, with its line number. */
function declarations(css: string): { property: string; value: string; line: number }[] {
  const found: { property: string; value: string; line: number }[] = [];
  const text = withoutComments(css);
  const pattern = /([-\w]+)\s*:\s*([^;{}]+);/g;
  for (const match of text.matchAll(pattern)) {
    const line = text.slice(0, match.index).split("\n").length;
    found.push({ property: match[1] ?? "", value: (match[2] ?? "").trim(), line });
  }
  return found;
}

/** What a declaration outside the token file may not contain, with why. */
const forbidden: [RegExp, string][] = [
  [/#[0-9a-f]{3,8}\b/i, "a hex color"],
  [/\b(?:rgba?|hsla?|hwb|lab|lch|oklab|oklch|color)\(/i, "a color function"],
  [/(?<![\w-])-?\d*\.?\d+(?:px|r?em|ex|ch|vh|vw|vmin|vmax|pt|pc|cm|mm|in|q|ms|s)\b/i, "a length or duration"],
  [
    /(?<![\w-])(?:black|white|red|green|blue|gray|grey|silver|orange|yellow|purple|navy|teal|maroon)(?![\w-])/i,
    "a named color",
  ],
];

/** Properties whose value names a font or a weight, which must come from tokens. */
const fontProperties = new Set(["font-family", "font-weight", "font-size", "line-height", "letter-spacing"]);

describe("stylesheets read only tokens", () => {
  const files = readdirSync(cssDirectory).filter((file) => file.endsWith(".css") && file !== tokensFile);

  test("there are stylesheets to check", () => {
    assert.ok(files.includes("layout.css") && files.includes("components.css"));
  });

  for (const file of files) {
    test(file, () => {
      const problems: string[] = [];
      for (const { property, value, line } of declarations(read(file))) {
        for (const [pattern, what] of forbidden) {
          if (pattern.test(value)) {
            problems.push(`${file}:${line} ${property}: ${value} has ${what}`);
          }
        }
        if (fontProperties.has(property) && !/^(?:var\(--spar-[\w-]+\)|inherit|normal)$/.test(value)) {
          problems.push(`${file}:${line} ${property}: ${value} is not a token`);
        }
      }
      assert.deepEqual(problems, []);
    });
  }

  test("the scanner catches each kind of literal", () => {
    const sample = [
      "a { color: #fff; }",
      "a { color: rgb(0 0 0); }",
      "a { padding: 3px; }",
      "a { transition: color 120ms; }",
      "a { color: white; }",
      "a { font-weight: 600; }",
      "a { font-family: Helvetica; }",
    ].join("\n");
    const caught = declarations(sample).filter(
      ({ property, value }) =>
        forbidden.some(([pattern]) => pattern.test(value)) ||
        (fontProperties.has(property) && !/^var\(--spar-/.test(value)),
    );
    assert.equal(caught.length, 7);
    const allowed = "a { width: 100%; flex: 1 0 var(--spar-space-2); margin: 0; border: 0; }";
    assert.equal(
      declarations(allowed).filter(({ value }) => forbidden.some(([pattern]) => pattern.test(value))).length,
      0,
    );
  });
});

/** The color tokens in a block: the light set at the top of `:root`, the dark set in the media query. */
function colorTokens(css: string, scheme: "light" | "dark"): Map<string, string> {
  const text = withoutComments(css);
  const darkStart = text.indexOf("@media (prefers-color-scheme: dark)");
  assert.ok(darkStart > 0, "tokens.css has a dark color set");
  const block = scheme === "light" ? text.slice(0, darkStart) : text.slice(darkStart);
  const colors = new Map<string, string>();
  for (const match of block.matchAll(/--spar-color-([\w-]+)\s*:\s*(#[0-9a-f]{6})\s*;/gi)) {
    colors.set(match[1] ?? "", (match[2] ?? "").toLowerCase());
  }
  return colors;
}

/** WCAG 2.2 relative luminance and contrast ratio. */
function luminance(hex: string): number {
  const channel = (offset: number) => {
    const value = Number.parseInt(hex.slice(offset, offset + 2), 16) / 255;
    return value <= 0.04045 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4;
  };
  return 0.2126 * channel(1) + 0.7152 * channel(3) + 0.0722 * channel(5);
}

function contrast(a: string, b: string): number {
  const [light, dark] = [luminance(a), luminance(b)].sort((x, y) => y - x) as [number, number];
  return (light + 0.05) / (dark + 0.05);
}

/** Text on a background: WCAG AA for normal text, 4.5:1. */
const textPairs: [string, string][] = [
  ["text", "bg"],
  ["text", "surface"],
  ["text", "field"],
  ["text", "control"],
  ["text", "control-hover"],
  ["text-secondary", "bg"],
  ["text-secondary", "surface"],
  ["text-secondary", "control"],
  ["text-placeholder", "field"],
  ["text-on-accent", "accent"],
  ["text-on-category-1", "category-1"],
  ["text-on-category-2", "category-2"],
  ["text-on-category-3", "category-3"],
  ["text-on-category-4", "category-4"],
  ["text-on-category-5", "category-5"],
  ["text-on-category-6", "category-6"],
  ["text-on-accent", "accent-hover"],
  ["text-on-accent", "accent-pressed"],
  ["text", "elevated"],
  ["text-secondary", "elevated"],
  ["text-on-destructive", "destructive"],
  ["text-on-destructive", "destructive-hover"],
  ["text-on-destructive", "destructive-pressed"],
  ["text-destructive", "bg"],
  ["text-destructive", "surface"],
  ["text-destructive", "elevated"],
  ["text-positive", "bg"],
  ["text-positive", "surface"],
  ["text-positive", "elevated"],
  ["text-negative", "bg"],
  ["text-negative", "surface"],
  ["text-negative", "elevated"],
  ["text", "selection"],
  ["text-accent", "bg"],
  ["text-accent", "surface"],
  ["text-accent", "elevated"],
  ["text-accent", "selection"],
  ["overlay-label-text", "overlay-label"],
  // A foreground style colors the label of a bordered or borderless button, on the control color
  // or, while hovered or pressed, the control hover color.
  ...["text-secondary", "text-positive", "text-negative", "text-accent", "text-destructive"].flatMap(
    (text): [string, string][] => [
      [text, "control"],
      [text, "control-hover"],
    ],
  ),
];

/** A control's boundary or state against what is next to it: WCAG 1.4.11, 3:1. */
const outlinePairs: [string, string][] = [
  ["border-field", "field"],
  ["border-field", "bg"],
  ["destructive", "field"],
  ["focus-ring", "selection"],
  ["chart-1", "bg"],
  ["chart-2", "bg"],
  ["chart-3", "bg"],
  ["chart-4", "bg"],
  ["chart-5", "bg"],
  ["chart-6", "bg"],
  ["focus-ring", "bg"],
  ["focus-ring", "surface"],
  ["focus-ring", "elevated"],
  ["border-field", "elevated"],
  ["switch-off", "bg"],
  ["switch-on", "bg"],
  ["switch-thumb", "switch-off"],
  ["switch-thumb", "switch-on"],
  // A progress bar's fill against its track; the track's boundary against the page is
  // `border-field` on `bg`, above.
  ["switch-on", "control"],
  // A radio's dot against the field color it is drawn on.
  ["switch-on", "field"],
  // `.border(.accent)`, `.border(.destructive)` and a tinted switch, on the backgrounds they sit on.
  ["accent", "bg"],
  ["accent", "surface"],
  ["accent", "elevated"],
  ["destructive", "bg"],
  ["destructive", "surface"],
  ["destructive", "elevated"],
];

/** Colors that are neither text nor an outline, so have no pair. */
const unpaired = new Set(["shadow", "divider", "backdrop", "overlay-outline", "overlay-highlight"]);

describe("every color pair has enough contrast", () => {
  const css = read(tokensFile);
  for (const scheme of ["light", "dark"] as const) {
    const colors = colorTokens(css, scheme);

    test(`${scheme}: every color token is in a pair`, () => {
      const paired = new Set([...textPairs, ...outlinePairs].flat());
      const declared = [...colors.keys()];
      assert.deepEqual(declared.filter((name) => !paired.has(name) && !unpaired.has(name)), []);
      assert.deepEqual([...paired].filter((name) => !colors.has(name)), [], "every paired token is declared");
    });

    for (const [pairs, minimum] of [
      [textPairs, 4.5],
      [outlinePairs, 3],
    ] as const) {
      for (const [foreground, background] of pairs) {
        test(`${scheme}: ${foreground} on ${background} is at least ${minimum}:1`, () => {
          const ratio = contrast(colors.get(foreground) ?? "", colors.get(background) ?? "");
          assert.ok(ratio >= minimum, `${ratio.toFixed(2)}:1`);
        });
      }
    }
  }

  test("the contrast formula matches WCAG's own examples", () => {
    assert.equal(contrast("#000000", "#ffffff").toFixed(2), "21.00");
    assert.equal(contrast("#777777", "#ffffff").toFixed(2), "4.48");
  });
});

describe("tint", () => {
  /** The properties `.tint` remaps for the subtree: the accent family and the switch. */
  const tinted = [
    "--spar-color-accent",
    "--spar-color-accent-hover",
    "--spar-color-accent-pressed",
    "--spar-color-text-on-accent",
    "--spar-color-switch-on",
  ];

  for (const name of ["accent", "destructive"]) {
    test(`.spar-tint-${name} sets exactly the accent family`, () => {
      const css = withoutComments(read("components.css"));
      const rule = new RegExp(`\\.spar-tint-${name}\\s*\\{([^}]*)\\}`).exec(css);
      assert.ok(rule, `a rule for .spar-tint-${name}`);
      const set = [...(rule[1] ?? "").matchAll(/(--?[\w-]+)\s*:/g)].map((match) => match[1] ?? "");
      assert.deepEqual(set.sort(), [...tinted].sort());
    });
  }

  test("a tint's text color is paired with the background it sits on", () => {
    const css = read(tokensFile);
    for (const scheme of ["light", "dark"] as const) {
      const colors = colorTokens(css, scheme);
      assert.ok(contrast(colors.get("text-on-destructive") ?? "", colors.get("destructive") ?? "") >= 4.5);
      assert.ok(contrast(colors.get("switch-thumb") ?? "", colors.get("destructive") ?? "") >= 3);
    }
  });

  test("the accent tint restores the root's values, which are kept under other names", () => {
    const css = withoutComments(read(tokensFile));
    for (const name of ["accent", "accent-hover", "accent-pressed", "text-on-accent", "switch-on"]) {
      assert.match(css, new RegExp(`--spar-tint-base-${name}:\\s*var\\(--spar-color-${name}\\)`));
    }
  });
});

/** The selector of each rule that has a `:hover` in it, with the at-rule preludes it sits inside. */
function hoverRules(css: string): { selector: string; inside: string[]; line: number }[] {
  const text = withoutComments(css);
  const found: { selector: string; inside: string[]; line: number }[] = [];
  const open: string[] = [];
  let start = 0;
  for (let index = 0; index < text.length; index += 1) {
    const character = text[index];
    if (character === "{") {
      const prelude = text.slice(start, index).trim();
      open.push(prelude.startsWith("@") ? prelude : "");
      if (!prelude.startsWith("@") && /:hover\b/.test(prelude)) {
        found.push({
          selector: prelude,
          inside: open.filter((entry) => entry !== ""),
          line: text.slice(0, index).split("\n").length,
        });
      }
      start = index + 1;
    } else if (character === "}") {
      open.pop();
      start = index + 1;
    } else if (character === ";") {
      start = index + 1;
    }
  }
  return found;
}

describe("hover rules apply only where a pointer can hover", () => {
  const gate = "@media (hover: hover) and (pointer: fine)";
  const files = readdirSync(cssDirectory).filter((file) => file.endsWith(".css"));

  test("there are hover rules to check", () => {
    const total = files.reduce((sum, file) => sum + hoverRules(read(file)).length, 0);
    assert.ok(total >= 14, `found ${total}`);
  });

  for (const file of files) {
    test(file, () => {
      const loose = hoverRules(read(file))
        .filter(({ inside }) => !inside.includes(gate))
        .map(({ selector, line }) => `${file}:${line} ${selector}`);
      assert.deepEqual(loose, []);
    });
  }

  test("the scanner finds a rule outside the gate and accepts one inside it", () => {
    const sample = [
      "a:hover { color: red; }",
      `${gate} { b:hover, c:hover { color: red; } }`,
      "@media (prefers-reduced-motion: reduce) { d:hover { color: red; } }",
    ].join("\n");
    const rules = hoverRules(sample);
    assert.equal(rules.length, 3);
    assert.deepEqual(
      rules.map(({ inside }) => inside.includes(gate)),
      [false, true, false],
    );
  });

  test("the hover classes of .hoverEffect are in the gate, and a hover rule never carries focus along", () => {
    const rules = hoverRules(read("components.css"));
    for (const name of ["spar-hover-highlight", "spar-hover-lift"]) {
      const own = rules.filter(({ selector }) => selector.includes(`.${name}:hover`));
      assert.equal(own.length, 1, name);
      assert.ok(own[0]?.inside.includes(gate), name);
    }
    // Gating a rule that also matched `:focus` would take the keyboard's look away on touch.
    for (const { selector, line } of rules) {
      assert.doesNotMatch(selector, /:focus/, `components.css:${line} ${selector}`);
    }
  });
});
