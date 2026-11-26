/**
 * The graph inspector's data, as Swift sends it in the panel's `snapshot` property, and what
 * the panel derives from it, apart from the DOM so it can be tested exactly. `docs/devtools.md`
 * describes the snapshot.
 */

/** A view, custom modifier or element in the view tree. */
export interface DevNode {
  id: string;
  name: string;
  kind: "view" | "modifier" | "element";
  /** The element's node id, for an element. */
  element?: number;
  /** Re-renders since the counts last started. */
  renders: number;
  /** The update pass it last rendered in, or 0. */
  lastPass: number;
  /** Why it last rendered. */
  reasons: string[];
  /** The `@State` it reads, as `Owner.property`. */
  states: string[];
  /** The environment values it reads. */
  environment: string[];
  children: DevNode[];
}

export interface Snapshot {
  /** The latest update pass. */
  pass: number;
  tree: DevNode[];
  /** Renders by view type, most first. */
  types: { name: string; renders: number }[];
  /** The latest renders, newest first. */
  log: { pass: number; view: string; node: string | null; reasons: string[] }[];
}

export const EMPTY_SNAPSHOT: Snapshot = { pass: 0, tree: [], types: [], log: [] };

/** A row of the tree as shown: the node, how deep it is, and whether it's open. */
export interface TreeRow {
  node: DevNode;
  depth: number;
  parent: string | null;
  expanded: boolean;
}

/** The rows the tree shows: every node whose ancestors are all open. */
export function visibleRows(tree: readonly DevNode[], collapsed: ReadonlySet<string>): TreeRow[] {
  const rows: TreeRow[] = [];
  const visit = (node: DevNode, depth: number, parent: string | null) => {
    const expanded = node.children.length > 0 && !collapsed.has(node.id);
    rows.push({ node, depth, parent, expanded });
    if (expanded) {
      for (const child of node.children) {
        visit(child, depth + 1, node.id);
      }
    }
  };
  for (const node of tree) {
    visit(node, 1, null);
  }
  return rows;
}

/** A node by id, anywhere in the tree. */
export function findNode(tree: readonly DevNode[], id: string): DevNode | undefined {
  for (const node of tree) {
    if (node.id === id) {
      return node;
    }
    const found = findNode(node.children, id);
    if (found) {
      return found;
    }
  }
  return undefined;
}

/** The ids of a node's ancestors, outermost first. */
export function ancestorsOf(tree: readonly DevNode[], id: string): string[] {
  const path: string[] = [];
  const visit = (nodes: readonly DevNode[]): boolean => {
    for (const node of nodes) {
      if (node.id === id) {
        return true;
      }
      path.push(node.id);
      if (visit(node.children)) {
        return true;
      }
      path.pop();
    }
    return false;
  };
  return visit(tree) ? path : [];
}

/**
 * The view types that render most, with each one's share of the most: the bars of "Most
 * rendered".
 */
export function mostRendered(types: Snapshot["types"], limit = 8): { name: string; renders: number; share: number }[] {
  const top = types.filter((type) => type.renders > 0).slice(0, limit);
  const most = top[0]?.renders ?? 0;
  return top.map((type) => ({ ...type, share: most === 0 ? 0 : type.renders / most }));
}

/** Parses a snapshot, keeping the panel's last one when the text isn't a snapshot. */
export function parseSnapshot(text: string, previous: Snapshot): Snapshot {
  try {
    const value = JSON.parse(text) as Partial<Snapshot>;
    if (typeof value.pass !== "number" || !Array.isArray(value.tree) || !Array.isArray(value.types) || !Array.isArray(value.log)) {
      return previous;
    }
    return value as Snapshot;
  } catch {
    return previous;
  }
}
