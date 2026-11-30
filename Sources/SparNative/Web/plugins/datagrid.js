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

// src/windowing.ts
function visibleRows(scrollTop, viewportHeight, rowHeight, headerHeight = 0) {
  const first = Math.floor(scrollTop / rowHeight);
  const end = Math.ceil((scrollTop + viewportHeight - headerHeight) / rowHeight);
  return { first, end: Math.max(first + 1, end) };
}
function nextRange(visible, rendered, lastReported) {
  const { first, end, count } = rendered;
  const margin = Math.max(10, visible.end - visible.first);
  const wanted = {
    first: Math.max(0, visible.first - margin),
    end: Math.min(count, visible.end + margin)
  };
  const nearTop = first > 0 && visible.first < first + margin / 2;
  const nearBottom = end < count && visible.end > end - margin / 2;
  const outside = first > Math.min(visible.first, Math.max(0, count - 1)) || end < Math.min(visible.end, count);
  const tooMany = end - first > wanted.end - wanted.first + margin;
  if (!nearTop && !nearBottom && !outside && !tooMany) {
    return void 0;
  }
  if (rangeKey(wanted) === lastReported || wanted.first === first && wanted.end === end) {
    return void 0;
  }
  return wanted;
}
function rangeKey(range) {
  return `${range.first},${range.end}`;
}
function revealScrollTop(top, rowHeight, scrollTop, viewportHeight) {
  if (top < scrollTop) {
    return top;
  }
  if (top + rowHeight > scrollTop + viewportHeight) {
    return top + rowHeight - viewportHeight;
  }
  return scrollTop;
}

// src/selection.ts
function clickMode(event, multiple) {
  if (!multiple) {
    return "replace";
  }
  return event.metaKey || event.ctrlKey ? "toggle" : event.shiftKey ? "extend" : "replace";
}
function moveMode(shift, multiple) {
  return multiple ? shift ? "extend" : void 0 : "replace";
}
function spaceMode(multiple) {
  return multiple ? "toggle" : "replace";
}
function requestSelect(row, mode) {
  if (row.hasAttribute("aria-selected")) {
    row.dispatchEvent(new CustomEvent("spar-select", { detail: mode }));
  }
}
function holdTextSelection(event, row) {
  if (event.shiftKey) {
    event.preventDefault();
    row?.focus({ preventScroll: true });
  }
}

// src/plugins/datagrid.ts
var CELL = '[role="gridcell"], [role="columnheader"]';
function numberAttribute(element, name, fallback = 0) {
  const value = Number(element.getAttribute(name));
  return Number.isFinite(value) ? value : fallback;
}
var Table = class extends SparElement {
  static observedAttributes = ["columns", "row-height"];
  /** The cell that takes the Tab key: its row's and column's 1-based indices. */
  active = { row: 2, column: 1 };
  /** A cell to focus once Swift renders its row. */
  pending;
  lastReported = "";
  frameRequested = false;
  observer;
  resizeObserver;
  constructor() {
    super();
    this.addEventListener("scroll", () => this.scheduleCheck(), { passive: true });
    this.addEventListener("keydown", (event) => this.onKey(event));
    this.addEventListener("click", (event) => this.onClick(event));
    this.addEventListener(
      "mousedown",
      (event) => holdTextSelection(event, event.target?.closest?.(CELL))
    );
    this.addEventListener("focusin", (event) => this.onFocus(event));
    this.addEventListener("pointerover", (event) => this.showFullText(event));
    this.observer = new MutationObserver(() => {
      this.updateTabStops();
      this.focusPending();
      this.scheduleCheck();
    });
  }
  connectedCallback() {
    this.applyAttributes();
    this.observer.observe(this, {
      childList: true,
      subtree: true,
      attributes: true,
      attributeFilter: ["first", "end", "count"]
    });
    const Observer = this.ownerDocument.defaultView?.ResizeObserver;
    if (Observer !== void 0) {
      this.resizeObserver = new Observer(() => this.scheduleCheck());
      this.resizeObserver.observe(this);
    }
    this.updateTabStops();
    this.scheduleCheck();
  }
  disconnectedCallback() {
    this.observer.disconnect();
    this.resizeObserver?.disconnect();
  }
  attributeChangedCallback() {
    this.applyAttributes();
    this.scheduleCheck();
  }
  applyAttributes() {
    this.style.setProperty("--datagrid-columns", this.getAttribute("columns") ?? "1fr");
    const height = this.getAttribute("row-height");
    if (height === null) {
      this.style.removeProperty("--datagrid-row-height");
    } else {
      this.style.setProperty("--datagrid-row-height", `${height}px`);
    }
  }
  get body() {
    return this.querySelector(":scope > spar-datagrid-body");
  }
  get header() {
    return this.querySelector(":scope > spar-datagrid-row[header]");
  }
  rowHeight() {
    const value = parseFloat(getComputedStyle(this).getPropertyValue("--datagrid-row-height"));
    return value > 0 ? value : 32;
  }
  columnCount() {
    return numberAttribute(this, "aria-colcount", 1);
  }
  rowCount() {
    return numberAttribute(this, "aria-rowcount", 1);
  }
  // MARK: The range
  scheduleCheck() {
    if (this.frameRequested) {
      return;
    }
    this.frameRequested = true;
    requestAnimationFrame(() => {
      this.frameRequested = false;
      this.checkRange();
    });
  }
  /** The data rows in view: the first, and one past the last, by index from 0. */
  visibleRows() {
    return visibleRows(this.scrollTop, this.clientHeight, this.rowHeight(), this.header?.offsetHeight ?? 0);
  }
  /**
   * Asks Swift for a new range when the rows in view come within half a margin of the edge of
   * the rows rendered, or past it, or when far more rows are rendered than needed (`windowing.ts`).
   */
  checkRange() {
    const body = this.body;
    if (body === null || !this.isConnected) {
      return;
    }
    const wanted = nextRange(
      this.visibleRows(),
      { first: numberAttribute(body, "first"), end: numberAttribute(body, "end"), count: numberAttribute(body, "count") },
      this.lastReported
    );
    if (wanted === void 0) {
      return;
    }
    this.lastReported = rangeKey(wanted);
    this.dispatchEvent(new CustomEvent("spar-range", { detail: this.lastReported }));
  }
  // MARK: Clipped text
  /** The cells whose title the grid set to their clipped text. */
  titled = /* @__PURE__ */ new WeakSet();
  /**
   * Gives a cell under the pointer whose text ends in an ellipsis its full text as its title, so
   * hovering shows it; a cell whose text fits loses a title the grid gave it.
   */
  showFullText(event) {
    const cell = event.target?.closest?.(CELL);
    if (cell === null || cell === void 0 || !this.contains(cell)) {
      return;
    }
    const text = cell.querySelector(":scope > .spar-text");
    if (text !== null && text.scrollWidth > text.clientWidth) {
      cell.title = text.textContent ?? "";
      this.titled.add(cell);
    } else if (this.titled.has(cell)) {
      cell.removeAttribute("title");
      this.titled.delete(cell);
    }
  }
  // MARK: The focus
  cellAt(row, column) {
    return this.querySelector(
      `[role="row"][aria-rowindex="${row}"] > [aria-colindex="${column}"]`
    );
  }
  /** Gives the active cell the Tab stop, and every other cell none. */
  updateTabStops() {
    let found = false;
    for (const cell of this.querySelectorAll(CELL)) {
      const row = numberAttribute(cell.closest('[role="row"]') ?? cell, "aria-rowindex");
      const column = numberAttribute(cell, "aria-colindex");
      const isActive = row === this.active.row && column === this.active.column;
      found ||= isActive;
      const tabIndex = isActive ? "0" : "-1";
      if (cell.getAttribute("tabindex") !== tabIndex) {
        cell.setAttribute("tabindex", tabIndex);
      }
    }
    if (!found) {
      this.querySelector(CELL)?.setAttribute("tabindex", "0");
    }
  }
  onFocus(event) {
    const cell = event.target?.closest?.(CELL);
    if (cell === null || cell === void 0 || !this.contains(cell)) {
      return;
    }
    this.active = {
      row: numberAttribute(cell.closest('[role="row"]') ?? cell, "aria-rowindex"),
      column: numberAttribute(cell, "aria-colindex")
    };
    this.updateTabStops();
  }
  /** Focuses a cell, scrolling its row into view, and waiting for Swift to render it. */
  focusCell(row, column) {
    this.active = { row, column };
    if (row >= 2) {
      const height = this.rowHeight();
      const headerHeight = this.header?.offsetHeight ?? 0;
      this.scrollTop = revealScrollTop((row - 2) * height, height, this.scrollTop, this.clientHeight - headerHeight);
    }
    const cell = this.cellAt(row, column);
    if (cell === null) {
      this.pending = { row, column };
      this.checkRange();
      return;
    }
    this.pending = void 0;
    this.updateTabStops();
    cell.focus({ preventScroll: true });
  }
  focusPending() {
    if (this.pending !== void 0 && this.cellAt(this.pending.row, this.pending.column) !== null) {
      const { row, column } = this.pending;
      this.focusCell(row, column);
    }
  }
  onKey(event) {
    const cell = event.target?.closest?.(CELL);
    if (cell === null || cell === void 0 || event.altKey) {
      return;
    }
    const rowElement = cell.closest('[role="row"]');
    let row = numberAttribute(rowElement ?? cell, "aria-rowindex");
    let column = numberAttribute(cell, "aria-colindex");
    const page = Math.max(1, this.visibleRows().end - this.visibleRows().first - 1);
    const control = event.ctrlKey || event.metaKey;
    switch (event.key) {
      case "ArrowUp":
        row -= 1;
        break;
      case "ArrowDown":
        row += 1;
        break;
      case "ArrowLeft":
        column -= 1;
        break;
      case "ArrowRight":
        column += 1;
        break;
      case "PageUp":
        row -= page;
        break;
      case "PageDown":
        row += page;
        break;
      case "Home":
        column = 1;
        if (control) row = 1;
        break;
      case "End":
        column = this.columnCount();
        if (control) row = this.rowCount();
        break;
      case " ":
      case "Enter":
        if (cell.getAttribute("role") === "columnheader") {
          event.preventDefault();
          cell.click();
        } else if (event.key === " " && rowElement !== null) {
          event.preventDefault();
          this.select(rowElement, spaceMode(this.isMultiselectable()));
        }
        return;
      default:
        return;
    }
    event.preventDefault();
    row = Math.min(Math.max(row, 1), this.rowCount());
    column = Math.min(Math.max(column, 1), this.columnCount());
    const movedRow = row !== numberAttribute(rowElement ?? cell, "aria-rowindex");
    this.focusCell(row, column);
    if (movedRow && row >= 2) {
      const mode = moveMode(event.shiftKey, this.isMultiselectable());
      if (mode !== void 0) {
        this.whenRendered(row, (target) => this.select(target, mode));
      }
    }
  }
  whenRendered(row, action) {
    const target = this.querySelector(`[role="row"][aria-rowindex="${row}"]`);
    if (target !== null) {
      action(target);
      return;
    }
    const observer = new MutationObserver(() => {
      const rendered = this.querySelector(`[role="row"][aria-rowindex="${row}"]`);
      if (rendered !== null) {
        observer.disconnect();
        action(rendered);
      }
    });
    observer.observe(this, { childList: true, subtree: true });
  }
  // MARK: Selection
  isMultiselectable() {
    return this.getAttribute("aria-multiselectable") === "true";
  }
  /** Asks Swift to select a row: `replace`, `toggle`, or `extend` from the last row selected. */
  select(row, mode) {
    requestSelect(row, mode);
  }
  onClick(event) {
    const row = event.target?.closest?.('[role="row"]');
    if (row === null || row === void 0 || row.hasAttribute("header")) {
      return;
    }
    this.select(row, clickMode(event, this.isMultiselectable()));
  }
};
var Body = class extends SparElement {
  static observedAttributes = ["first", "count"];
  connectedCallback() {
    this.apply();
  }
  attributeChangedCallback() {
    this.apply();
  }
  apply() {
    this.style.setProperty("--datagrid-first", String(numberAttribute(this, "first")));
    this.style.setProperty("--datagrid-count", String(numberAttribute(this, "count")));
  }
};
var Plain = class extends SparElement {
};
customElements.define("spar-datagrid-table", Table);
customElements.define("spar-datagrid-body", Body);
customElements.define("spar-datagrid-row", class extends Plain {
});
customElements.define("spar-datagrid-header", class extends Plain {
});
customElements.define("spar-datagrid-cell", class extends Plain {
});
