import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { ancestorsOf, type DevNode, EMPTY_SNAPSHOT, findNode, mostRendered, parseSnapshot, visibleRows } from "../src/devtools/model.ts";

function node(id: string, children: DevNode[] = [], renders = 0): DevNode {
  return { id, name: id, kind: "view", renders, lastPass: 0, reasons: [], states: [], environment: [], children };
}

const tree = [node("app", [node("list", [node("row1"), node("row2")]), node("footer")])];

describe("graph inspector", () => {
  test("the tree shows every node whose ancestors are open, at its depth", () => {
    const rows = visibleRows(tree, new Set());
    assert.deepEqual(rows.map((row) => [row.node.id, row.depth, row.parent]), [
      ["app", 1, null],
      ["list", 2, "app"],
      ["row1", 3, "list"],
      ["row2", 3, "list"],
      ["footer", 2, "app"],
    ]);
    assert.deepEqual(visibleRows(tree, new Set(["list"])).map((row) => row.node.id), ["app", "list", "footer"]);
    assert.equal(visibleRows(tree, new Set(["list"]))[1]?.expanded, false);
  });

  test("a node is found anywhere, with its ancestors outermost first", () => {
    assert.equal(findNode(tree, "row2")?.id, "row2");
    assert.equal(findNode(tree, "missing"), undefined);
    assert.deepEqual(ancestorsOf(tree, "row2"), ["app", "list"]);
    assert.deepEqual(ancestorsOf(tree, "app"), []);
  });

  test("the most rendered types have bars as shares of the most", () => {
    const types = [{ name: "Row", renders: 40 }, { name: "List", renders: 10 }, { name: "Footer", renders: 0 }];
    assert.deepEqual(mostRendered(types), [
      { name: "Row", renders: 40, share: 1 },
      { name: "List", renders: 10, share: 0.25 },
    ]);
    assert.equal(mostRendered(types, 1).length, 1);
  });

  test("text that isn't a snapshot keeps the last one", () => {
    const snapshot = { pass: 3, tree, types: [], log: [] };
    assert.deepEqual(parseSnapshot(JSON.stringify(snapshot), EMPTY_SNAPSHOT), snapshot);
    assert.equal(parseSnapshot("{", snapshot), snapshot);
    assert.equal(parseSnapshot(JSON.stringify({ pass: "x" }), snapshot), snapshot);
  });
});
