import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { DiagramModel, type DiagramSurface, type Scheme, failureMessage } from "../src/diagrams/model.ts";
import { fittedWidth, MINIMUM_SCALE } from "../src/diagrams/fit.ts";
import { movedStyleName, renameStyleAttributes } from "../src/diagrams/svg.ts";

/** A surface whose drawings finish when the test says. */
function surface() {
  const log: string[] = [];
  const failures: string[] = [];
  const pending: { source: string; scheme: Scheme; finish: (markup: string) => void; fail: (error: unknown) => void }[] = [];
  let scheme: Scheme = "light";
  const target: DiagramSurface = {
    scheme: () => scheme,
    render: (source, drawnIn) =>
      new Promise((resolve, reject) => pending.push({ source, scheme: drawnIn, finish: resolve, fail: reject })),
    show: (markup) => log.push(`show ${markup}`),
    clear: () => log.push("clear"),
    fail: (message) => failures.push(message),
  };
  const model = new DiagramModel(target);
  return {
    log,
    failures,
    pending,
    model,
    setScheme(value: Scheme) {
      scheme = value;
      model.schemeChanged();
    },
  };
}

const flush = () => new Promise((resolve) => setTimeout(resolve, 0));

describe("a diagram's model", () => {
  test("a source is drawn in the page's scheme and shown when it is ready", async () => {
    const { model, pending, log } = surface();
    model.setSource("a");
    assert.deepEqual(pending.map((draw) => [draw.source, draw.scheme]), [["a", "light"]]);
    pending[0]?.finish("<svg a>");
    await flush();
    assert.deepEqual(log, ["show <svg a>"]);
  });

  test("a changed source is drawn again and the same source is not", () => {
    const { model, pending } = surface();
    model.setSource("a");
    model.setSource("a");
    model.setSource("b");
    assert.deepEqual(pending.map((draw) => draw.source), ["a", "b"]);
  });

  test("a scheme change draws the source again in the new scheme, once", async () => {
    const { model, pending, log, setScheme } = surface();
    model.setSource("a");
    pending[0]?.finish("<light>");
    await flush();
    setScheme("light");
    assert.equal(pending.length, 1, "the scheme is the one it was drawn in");
    setScheme("dark");
    setScheme("dark");
    assert.deepEqual(pending.map((draw) => draw.scheme), ["light", "dark"]);
    pending[1]?.finish("<dark>");
    await flush();
    assert.deepEqual(log, ["show <light>", "show <dark>"]);
  });

  test("a drawing that a newer one has overtaken is never shown", async () => {
    const { model, pending, log } = surface();
    model.setSource("a");
    model.setSource("b");
    pending[1]?.finish("<b>");
    pending[0]?.finish("<a>");
    await flush();
    assert.deepEqual(log, ["show <b>"]);
  });

  test("a source that fails shows nothing and is reported once, whatever draws it again", async () => {
    const { model, pending, log, failures, setScheme } = surface();
    model.setSource("bad");
    pending[0]?.fail(new Error("Parse error on line 1:\nbad"));
    await flush();
    setScheme("dark");
    pending[1]?.fail(new Error("Parse error on line 1:\nbad"));
    await flush();
    assert.deepEqual(log, ["clear", "clear"]);
    assert.deepEqual(failures, ["Parse error on line 1:\nbad"]);
    model.setSource("fixed");
    pending[2]?.finish("<ok>");
    model.setSource("bad");
    pending[3]?.fail(new Error("again"));
    await flush();
    assert.deepEqual(failures, ["Parse error on line 1:\nbad", "again"]);
  });

  test("any rejection is a failure to tell Swift about, once, with the error's message or else its text", async () => {
    const { model, pending, failures, log } = surface();
    model.setSource("a");
    pending[0]?.fail(new Error("the chunk didn't load"));
    await flush();
    model.setSource("b");
    pending[1]?.fail("a plain string");
    await flush();
    model.setSource("c");
    pending[2]?.fail(new Error(""));
    await flush();
    assert.deepEqual(failures, ["the chunk didn't load", "a plain string", "Error"]);
    assert.deepEqual(log, ["clear", "clear", "clear"]);
    assert.equal(failureMessage({ toString: () => "odd" }), "odd");
  });

  test("the developer's advice at the end of Mermaid's unknown-type message is dropped, and nothing else is", async () => {
    const { model, pending, failures } = surface();
    const advice = "To use a plugin's diagram, register it with registerPlugins.";
    model.setSource("a");
    pending[0]?.fail(new Error(`No diagram type detected matching given configuration for text: grph TD\n${advice}`));
    await flush();
    model.setSource("b");
    pending[1]?.fail(new Error("Error at line 2: expected a name\nTo use a plugin, say so."));
    await flush();
    model.setSource("c");
    pending[2]?.fail(new Error(`${advice} is what it says first, then more`));
    await flush();
    assert.deepEqual(failures, [
      "No diagram type detected matching given configuration for text: grph TD",
      "Error at line 2: expected a name\nTo use a plugin, say so.",
      `${advice} is what it says first, then more`,
    ]);
  });

  test("markup that can't be shown is a failure too, reported once", async () => {
    const log: string[] = [];
    const failures: string[] = [];
    const model = new DiagramModel({
      scheme: () => "light",
      render: () => Promise.resolve("<not svg>"),
      show: () => {
        throw new Error("Mermaid's markup is not an SVG document");
      },
      clear: () => log.push("clear"),
      fail: (message) => failures.push(message),
    });
    await model.draw();
    model.setSource("a");
    await flush();
    await model.draw();
    assert.deepEqual(failures, ["Mermaid's markup is not an SVG document"]);
  });

  test("an empty source shows nothing", async () => {
    const { model, pending, log } = surface();
    model.setSource("a");
    pending[0]?.finish("<a>");
    await flush();
    model.setSource("");
    assert.deepEqual(log, ["show <a>", "clear"]);
  });
});

describe("moving style attributes out of Mermaid's markup", () => {
  const rename = (markup: string) => renameStyleAttributes(markup, "data-moved");

  test("every style attribute is renamed, on the root and on nested elements, in either quote", () => {
    assert.equal(
      rename(`<svg style="max-width: 10px; background-color: white;" id="a"><g style='fill: red'/><rect  style = "x:y"/></svg>`),
      `<svg data-moved="max-width: 10px; background-color: white;" id="a"><g data-moved='fill: red'/><rect  data-moved = "x:y"/></svg>`,
    );
  });

  test("the word in text, comments, CDATA and other attributes' values is left alone", () => {
    const markup =
      `<svg><title>a style="b" c</title><!-- <g style="x"> --><![CDATA[ <g style="y"> ]]>` +
      `<text title="style=z" data-style="q" xlink:style="r" restyle="s">style="t"</text><?pi style="u"?></svg>`;
    assert.equal(rename(markup), markup);
  });

  test("a style attribute after text that looks like markup is still found", () => {
    assert.equal(
      rename(`<svg><text>1 &lt; 2 &gt; style="x"</text><g style="fill: red"/></svg>`),
      `<svg><text>1 &lt; 2 &gt; style="x"</text><g data-moved="fill: red"/></svg>`,
    );
  });

  test("a value that holds a > or the other quote doesn't end the tag early", () => {
    assert.equal(
      rename(`<a title="x > style='y'" style="fill:red"><b title='say "style=1"' style="c:d"/></a>`),
      `<a title="x > style='y'" data-moved="fill:red"><b title='say "style=1"' data-moved="c:d"/></a>`,
    );
  });

  test("a style element's text is untouched, as is markup with no style", () => {
    const markup = `<svg><style>#a .node{ style: x } rect[style]{fill:red}</style><g class="node"/></svg>`;
    assert.equal(rename(markup), markup);
  });

  test("markup an XML parser would refuse is refused", () => {
    assert.throws(() => rename(`<svg style="never ends>`), SyntaxError);
    assert.throws(() => rename(`<svg style=unquoted>`), SyntaxError);
    assert.throws(() => rename(`<svg <!-- no end`), SyntaxError);
  });

  test("the name the attribute moves to is different each time, and plain", () => {
    const names = new Set(Array.from({ length: 20 }, () => movedStyleName()));
    assert.equal(names.size, 20);
    for (const name of names) {
      assert.match(name, /^data-spar-style-[0-9a-z]+$/);
    }
  });
});

describe("how wide a diagram is drawn", () => {
  test("a diagram that fits keeps its natural width", () => {
    assert.equal(fittedWidth(400, 589), 400);
    assert.equal(fittedWidth(400, 400), 400);
  });

  test("one wider than the column is scaled to the column, down to three quarters", () => {
    assert.equal(fittedWidth(600, 589), 589);
    assert.equal(fittedWidth(800, 600), 600);
    assert.equal(fittedWidth(800, 800 * MINIMUM_SCALE), 600);
  });

  test("one that would need less than three quarters is drawn at three quarters and scrolls", () => {
    assert.equal(fittedWidth(1380, 589), 1380 * 0.75);
    assert.equal(fittedWidth(1000, 100), 750);
  });

  test("a column that isn't known leaves the natural width", () => {
    assert.equal(fittedWidth(500, 0), 500);
    assert.equal(fittedWidth(0, 500), 0);
  });
});
