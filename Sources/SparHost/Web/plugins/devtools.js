// src/devtools/model.ts
var EMPTY_SNAPSHOT = { pass: 0, tree: [], types: [], log: [] };
function visibleRows(tree, collapsed) {
  const rows = [];
  const visit = (node, depth, parent) => {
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
function findNode(tree, id) {
  for (const node of tree) {
    if (node.id === id) {
      return node;
    }
    const found = findNode(node.children, id);
    if (found) {
      return found;
    }
  }
  return void 0;
}
function ancestorsOf(tree, id) {
  const path = [];
  const visit = (nodes) => {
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
function mostRendered(types, limit = 8) {
  const top = types.filter((type) => type.renders > 0).slice(0, limit);
  const most = top[0]?.renders ?? 0;
  return top.map((type) => ({ ...type, share: most === 0 ? 0 : type.renders / most }));
}
function parseSnapshot(text, previous) {
  try {
    const value = JSON.parse(text);
    if (typeof value.pass !== "number" || !Array.isArray(value.tree) || !Array.isArray(value.types) || !Array.isArray(value.log)) {
      return previous;
    }
    return value;
  } catch {
    return previous;
  }
}

// src/plugin.ts
var SparElement = class extends HTMLElement {
  /** Re-sets properties assigned before the element was defined, so the class's setters see them. */
  adoptProperties(...names) {
    for (const name of names) {
      if (Object.hasOwn(this, name)) {
        const value = this[name];
        delete this[name];
        this[name] = value;
      }
    }
  }
};

// src/plugins/devtools.ts
var Inspector = class extends SparElement {
  parsed = EMPTY_SNAPSHOT;
  snapshotText = "";
  collapsed = /* @__PURE__ */ new Set();
  selected = null;
  rows = [];
  counts;
  tree;
  details;
  log;
  constructor() {
    super();
    const document = this.ownerDocument;
    const make = (tag, className, text) => {
      const element = document.createElement(tag);
      element.className = className;
      if (text !== void 0) {
        element.textContent = text;
      }
      return element;
    };
    const header = make("div", "spar-devtools-header");
    const title = make("h2", "spar-devtools-title", "Graph inspector");
    const reset = make("button", "spar-button spar-button-cancel", "Reset counts");
    reset.type = "button";
    reset.addEventListener("click", () => this.dispatchEvent(new CustomEvent("spar-reset")));
    const close = make("button", "spar-button spar-button-cancel", "Close");
    close.type = "button";
    close.setAttribute("aria-label", "Close the graph inspector");
    close.addEventListener("click", () => this.dispatchEvent(new CustomEvent("spar-close")));
    header.append(title, reset, close);
    const section = (heading, body) => {
      const element = make("section", "spar-devtools-section");
      element.append(make("h3", "spar-devtools-heading", heading), body);
      return element;
    };
    this.counts = make("ol", "spar-devtools-counts");
    this.tree = make("div", "spar-devtools-tree");
    this.tree.setAttribute("role", "tree");
    this.tree.setAttribute("aria-label", "Views");
    this.tree.addEventListener("keydown", (event) => this.keydown(event));
    this.details = make("div", "spar-devtools-details");
    this.log = make("ol", "spar-devtools-log");
    this.append(
      header,
      section("Most rendered", this.counts),
      section("Views", this.tree),
      section("Selected", this.details),
      section("Recent renders", this.log)
    );
  }
  connectedCallback() {
    this.setAttribute("role", "complementary");
    this.setAttribute("aria-label", "Graph inspector");
    this.adoptProperties("snapshot");
  }
  get snapshot() {
    return this.snapshotText;
  }
  set snapshot(value) {
    this.snapshotText = String(value);
    this.parsed = parseSnapshot(this.snapshotText, this.parsed);
    this.draw();
  }
  draw() {
    const focusedInTree = this.tree.contains(this.ownerDocument.activeElement);
    if (this.selected !== null && findNode(this.parsed.tree, this.selected) === void 0) {
      this.selected = null;
    }
    this.selected ??= this.parsed.tree[0]?.id ?? null;
    this.drawCounts();
    this.drawTree();
    this.drawDetails();
    this.drawLog();
    if (focusedInTree) {
      this.rowElement(this.selected)?.focus();
    }
  }
  drawCounts() {
    const items = mostRendered(this.parsed.types).map((type) => {
      const item = this.ownerDocument.createElement("li");
      item.className = "spar-devtools-count";
      const name = this.ownerDocument.createElement("span");
      name.className = "spar-devtools-name";
      name.textContent = type.name;
      const bar = this.ownerDocument.createElement("span");
      bar.className = "spar-devtools-bar";
      bar.style.setProperty("--share", String(type.share));
      bar.setAttribute("aria-hidden", "true");
      const count = this.ownerDocument.createElement("span");
      count.className = "spar-devtools-number";
      count.textContent = String(type.renders);
      item.append(name, bar, count);
      return item;
    });
    if (items.length === 0) {
      const empty = this.ownerDocument.createElement("li");
      empty.className = "spar-devtools-empty";
      empty.textContent = "Nothing has re-rendered yet.";
      items.push(empty);
    }
    this.counts.replaceChildren(...items);
  }
  drawTree() {
    this.rows = visibleRows(this.parsed.tree, this.collapsed);
    const pass = this.parsed.pass;
    this.tree.replaceChildren(
      ...this.rows.map((row) => {
        const { node } = row;
        const item = this.ownerDocument.createElement("div");
        item.className = `spar-devtools-row spar-devtools-${node.kind}`;
        if (node.renders > 0 && node.lastPass === pass) {
          item.classList.add("spar-devtools-flash");
        }
        item.setAttribute("role", "treeitem");
        item.setAttribute("aria-level", String(row.depth));
        item.setAttribute("aria-selected", String(node.id === this.selected));
        if (node.children.length > 0) {
          item.setAttribute("aria-expanded", String(row.expanded));
        }
        item.dataset["id"] = node.id;
        item.tabIndex = node.id === this.selected ? 0 : -1;
        item.style.setProperty("--depth", String(row.depth - 1));
        const disclosure = this.ownerDocument.createElement("span");
        disclosure.className = "spar-devtools-disclosure";
        disclosure.setAttribute("aria-hidden", "true");
        disclosure.textContent = node.children.length === 0 ? "" : row.expanded ? "\u25BE" : "\u25B8";
        disclosure.addEventListener("click", (event) => {
          event.stopPropagation();
          this.toggle(node.id);
        });
        const name = this.ownerDocument.createElement("span");
        name.className = "spar-devtools-name";
        name.textContent = node.kind === "modifier" ? `.modifier(${node.name})` : node.name;
        const count = this.ownerDocument.createElement("span");
        count.className = "spar-devtools-number";
        count.textContent = node.kind === "element" ? "" : String(node.renders);
        if (node.kind !== "element") {
          count.setAttribute("aria-label", `${node.renders} re-renders`);
        }
        item.append(disclosure, name, count);
        item.addEventListener("click", () => this.select(node.id, true));
        return item;
      })
    );
  }
  drawDetails() {
    const node = this.selected === null ? void 0 : findNode(this.parsed.tree, this.selected);
    if (!node) {
      this.details.replaceChildren(this.paragraph("Select a view to see what it reads and why it rendered."));
      return;
    }
    const list = this.ownerDocument.createElement("dl");
    const entry = (term, values) => {
      const dt = this.ownerDocument.createElement("dt");
      dt.textContent = term;
      list.append(dt);
      for (const value of values.length > 0 ? values : ["None"]) {
        const dd = this.ownerDocument.createElement("dd");
        dd.textContent = value;
        list.append(dd);
      }
    };
    entry("Name", [node.kind === "modifier" ? `.modifier(${node.name})` : node.name]);
    if (node.element !== void 0) {
      entry("Element", [`node ${node.element}`]);
    }
    if (node.kind !== "element") {
      entry("Re-renders", [node.lastPass > 0 ? `${node.renders}, last in pass ${node.lastPass}` : String(node.renders)]);
      entry("Why it last rendered", node.reasons);
    }
    entry("Reads", [...node.states.map((state) => `@State ${state}`), ...node.environment.map((key) => `environment ${key}`)]);
    this.details.replaceChildren(list);
  }
  drawLog() {
    const items = this.parsed.log.map((record) => {
      const item = this.ownerDocument.createElement("li");
      item.textContent = `pass ${record.pass} \xB7 ${record.view}: ${record.reasons.join("; ")}`;
      return item;
    });
    this.log.replaceChildren(...items);
  }
  paragraph(text) {
    const element = this.ownerDocument.createElement("p");
    element.className = "spar-devtools-empty";
    element.textContent = text;
    return element;
  }
  rowElement(id) {
    if (id === null) {
      return null;
    }
    return [...this.tree.children].find((row) => row.dataset["id"] === id) ?? null;
  }
  select(id, focus) {
    this.selected = id;
    for (const ancestor of ancestorsOf(this.parsed.tree, id)) {
      this.collapsed.delete(ancestor);
    }
    this.drawTree();
    this.drawDetails();
    if (focus) {
      this.rowElement(id)?.focus();
    }
  }
  toggle(id) {
    if (this.collapsed.has(id)) {
      this.collapsed.delete(id);
    } else {
      this.collapsed.add(id);
    }
    this.drawTree();
    this.rowElement(this.selected)?.focus();
  }
  /** The tree's keys, as the ARIA tree pattern has them. */
  keydown(event) {
    const index = this.rows.findIndex((row2) => row2.node.id === this.selected);
    const row = this.rows[index];
    if (!row) {
      return;
    }
    const move = (to) => {
      const target = this.rows[Math.max(0, Math.min(this.rows.length - 1, to))];
      if (target) {
        this.select(target.node.id, true);
      }
    };
    switch (event.key) {
      case "ArrowDown":
        move(index + 1);
        break;
      case "ArrowUp":
        move(index - 1);
        break;
      case "Home":
        move(0);
        break;
      case "End":
        move(this.rows.length - 1);
        break;
      case "ArrowRight":
        if (row.node.children.length > 0 && !row.expanded) {
          this.toggle(row.node.id);
        } else if (row.expanded) {
          move(index + 1);
        }
        break;
      case "ArrowLeft":
        if (row.expanded) {
          this.toggle(row.node.id);
        } else if (row.parent !== null) {
          this.select(row.parent, true);
        }
        break;
      default:
        return;
    }
    event.preventDefault();
  }
};
customElements.define("spar-devtools-inspector", Inspector);
