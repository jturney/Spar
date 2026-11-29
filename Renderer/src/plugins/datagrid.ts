/**
 * The DataGrid plugin's renderer: a grid whose rows Swift renders only in the range in view.
 *
 * `datagrid/table` scrolls. It works out which rows are in view from the scroll position and
 * the one row height, and asks Swift for a new range, with a margin, as the view nears the
 * edge of the rows rendered; `datagrid/body` offsets the rendered rows so each sits where it
 * would if every row were there. The table also moves the focus between cells with the
 * keyboard, scrolling a row into range first when it isn't rendered, and turns clicks and keys
 * into selection events for Swift. `docs/datagrid.md` describes the grid.
 */
import { SparElement } from "../plugin.ts";

const CELL = '[role="gridcell"], [role="columnheader"]';

function numberAttribute(element: Element, name: string, fallback = 0): number {
  const value = Number(element.getAttribute(name));
  return Number.isFinite(value) ? value : fallback;
}

class Table extends SparElement {
  static readonly observedAttributes = ["columns", "row-height"];
  /** The cell that takes the Tab key: its row's and column's 1-based indices. */
  private active = { row: 2, column: 1 };
  /** A cell to focus once Swift renders its row. */
  private pending: { row: number; column: number } | undefined;
  private lastReported = "";
  private frameRequested = false;
  private readonly observer: MutationObserver;
  private resizeObserver: ResizeObserver | undefined;

  constructor() {
    super();
    this.addEventListener("scroll", () => this.scheduleCheck(), { passive: true });
    this.addEventListener("keydown", (event) => this.onKey(event));
    this.addEventListener("click", (event) => this.onClick(event));
    // Shift-click extends the row selection; without this it would also select the text
    // between the two clicks. The cell still takes the focus.
    this.addEventListener("mousedown", (event) => {
      if (event.shiftKey) {
        event.preventDefault();
        (event.target as Element | null)?.closest?.<HTMLElement>(CELL)?.focus({ preventScroll: true });
      }
    });
    this.addEventListener("focusin", (event) => this.onFocus(event));
    this.addEventListener("pointerover", (event) => this.showFullText(event));
    this.observer = new MutationObserver(() => {
      this.updateTabStops();
      this.focusPending();
      this.scheduleCheck();
    });
  }

  connectedCallback(): void {
    this.applyAttributes();
    this.observer.observe(this, {
      childList: true,
      subtree: true,
      attributes: true,
      attributeFilter: ["first", "end", "count"],
    });
    const Observer = this.ownerDocument.defaultView?.ResizeObserver;
    if (Observer !== undefined) {
      this.resizeObserver = new Observer(() => this.scheduleCheck());
      this.resizeObserver.observe(this);
    }
    this.updateTabStops();
    this.scheduleCheck();
  }

  disconnectedCallback(): void {
    this.observer.disconnect();
    this.resizeObserver?.disconnect();
  }

  attributeChangedCallback(): void {
    this.applyAttributes();
    this.scheduleCheck();
  }

  private applyAttributes(): void {
    this.style.setProperty("--datagrid-columns", this.getAttribute("columns") ?? "1fr");
    const height = this.getAttribute("row-height");
    if (height === null) {
      this.style.removeProperty("--datagrid-row-height");
    } else {
      this.style.setProperty("--datagrid-row-height", `${height}px`);
    }
  }

  private get body(): Element | null {
    return this.querySelector(":scope > spar-datagrid-body");
  }

  private get header(): HTMLElement | null {
    return this.querySelector(':scope > spar-datagrid-row[header]');
  }

  private rowHeight(): number {
    const value = parseFloat(getComputedStyle(this).getPropertyValue("--datagrid-row-height"));
    return value > 0 ? value : 32;
  }

  private columnCount(): number {
    return numberAttribute(this, "aria-colcount", 1);
  }

  private rowCount(): number {
    return numberAttribute(this, "aria-rowcount", 1);
  }

  // MARK: The range

  private scheduleCheck(): void {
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
  private visibleRows(): { first: number; end: number } {
    const height = this.rowHeight();
    const headerHeight = this.header?.offsetHeight ?? 0;
    const first = Math.floor(this.scrollTop / height);
    const end = Math.ceil((this.scrollTop + this.clientHeight - headerHeight) / height);
    return { first, end: Math.max(first + 1, end) };
  }

  /**
   * Asks Swift for a new range when the rows in view come within half a margin of the edge of
   * the rows rendered, or past it, or when far more rows are rendered than needed. The margin is
   * a screen of rows on each side.
   */
  private checkRange(): void {
    const body = this.body;
    if (body === null || !this.isConnected) {
      return;
    }
    const count = numberAttribute(body, "count");
    const first = numberAttribute(body, "first");
    const end = numberAttribute(body, "end");
    const visible = this.visibleRows();
    const margin = Math.max(10, visible.end - visible.first);
    const wanted = {
      first: Math.max(0, visible.first - margin),
      end: Math.min(count, visible.end + margin),
    };
    const nearTop = first > 0 && visible.first < first + margin / 2;
    const nearBottom = end < count && visible.end > end - margin / 2;
    const outside = first > Math.min(visible.first, Math.max(0, count - 1)) || end < Math.min(visible.end, count);
    // Far more rendered than the view and its margins need, as before the first report.
    const tooMany = end - first > wanted.end - wanted.first + margin;
    if (!nearTop && !nearBottom && !outside && !tooMany) {
      return;
    }
    const range = `${wanted.first},${wanted.end}`;
    if (range === this.lastReported || (wanted.first === first && wanted.end === end)) {
      return;
    }
    this.lastReported = range;
    this.dispatchEvent(new CustomEvent("spar-range", { detail: range }));
  }

  // MARK: Clipped text

  /** The cells whose title the grid set to their clipped text. */
  private readonly titled = new WeakSet<Element>();

  /**
   * Gives a cell under the pointer whose text ends in an ellipsis its full text as its title, so
   * hovering shows it; a cell whose text fits loses a title the grid gave it.
   */
  private showFullText(event: Event): void {
    const cell = (event.target as Element | null)?.closest?.<HTMLElement>(CELL);
    if (cell === null || cell === undefined || !this.contains(cell)) {
      return;
    }
    const text = cell.querySelector<HTMLElement>(":scope > .spar-text");
    if (text !== null && text.scrollWidth > text.clientWidth) {
      cell.title = text.textContent ?? "";
      this.titled.add(cell);
    } else if (this.titled.has(cell)) {
      cell.removeAttribute("title");
      this.titled.delete(cell);
    }
  }

  // MARK: The focus

  private cellAt(row: number, column: number): HTMLElement | null {
    return this.querySelector(
      `[role="row"][aria-rowindex="${row}"] > [aria-colindex="${column}"]`,
    );
  }

  /** Gives the active cell the Tab stop, and every other cell none. */
  private updateTabStops(): void {
    let found = false;
    for (const cell of this.querySelectorAll<HTMLElement>(CELL)) {
      const row = numberAttribute(cell.closest('[role="row"]') ?? cell, "aria-rowindex");
      const column = numberAttribute(cell, "aria-colindex");
      const isActive = row === this.active.row && column === this.active.column;
      found ||= isActive;
      const tabIndex = isActive ? "0" : "-1";
      if (cell.getAttribute("tabindex") !== tabIndex) {
        cell.setAttribute("tabindex", tabIndex);
      }
    }
    // When the active cell's row isn't rendered, the first cell keeps the grid reachable.
    if (!found) {
      this.querySelector<HTMLElement>(CELL)?.setAttribute("tabindex", "0");
    }
  }

  private onFocus(event: FocusEvent): void {
    const cell = (event.target as Element | null)?.closest?.(CELL);
    if (cell === null || cell === undefined || !this.contains(cell)) {
      return;
    }
    this.active = {
      row: numberAttribute(cell.closest('[role="row"]') ?? cell, "aria-rowindex"),
      column: numberAttribute(cell, "aria-colindex"),
    };
    this.updateTabStops();
  }

  /** Focuses a cell, scrolling its row into view, and waiting for Swift to render it. */
  private focusCell(row: number, column: number): void {
    this.active = { row, column };
    if (row >= 2) {
      const height = this.rowHeight();
      const headerHeight = this.header?.offsetHeight ?? 0;
      const top = (row - 2) * height;
      if (top < this.scrollTop) {
        this.scrollTop = top;
      } else if (top + height > this.scrollTop + this.clientHeight - headerHeight) {
        this.scrollTop = top + height - (this.clientHeight - headerHeight);
      }
    }
    const cell = this.cellAt(row, column);
    if (cell === null) {
      this.pending = { row, column };
      this.checkRange();
      return;
    }
    this.pending = undefined;
    this.updateTabStops();
    cell.focus({ preventScroll: true });
  }

  private focusPending(): void {
    if (this.pending !== undefined && this.cellAt(this.pending.row, this.pending.column) !== null) {
      const { row, column } = this.pending;
      this.focusCell(row, column);
    }
  }

  private onKey(event: KeyboardEvent): void {
    const cell = (event.target as Element | null)?.closest?.(CELL);
    if (cell === null || cell === undefined || event.altKey) {
      return;
    }
    const rowElement = cell.closest('[role="row"]');
    let row = numberAttribute(rowElement ?? cell, "aria-rowindex");
    let column = numberAttribute(cell, "aria-colindex");
    const page = Math.max(1, this.visibleRows().end - this.visibleRows().first - 1);
    const control = event.ctrlKey || event.metaKey;
    switch (event.key) {
      case "ArrowUp": row -= 1; break;
      case "ArrowDown": row += 1; break;
      case "ArrowLeft": column -= 1; break;
      case "ArrowRight": column += 1; break;
      case "PageUp": row -= page; break;
      case "PageDown": row += page; break;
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
          (cell as HTMLElement).click();
        } else if (event.key === " " && rowElement !== null) {
          event.preventDefault();
          this.select(rowElement, this.isMultiselectable() ? "toggle" : "replace");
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
    // Moving to another row selects it: alone with single selection, or extending with Shift.
    if (movedRow && row >= 2) {
      const mode = this.isMultiselectable() ? (event.shiftKey ? "extend" : undefined) : "replace";
      if (mode !== undefined) {
        this.whenRendered(row, (target) => this.select(target, mode));
      }
    }
  }

  private whenRendered(row: number, action: (row: Element) => void): void {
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

  private isMultiselectable(): boolean {
    return this.getAttribute("aria-multiselectable") === "true";
  }

  /** Asks Swift to select a row: `replace`, `toggle`, or `extend` from the last row selected. */
  private select(row: Element, mode: string): void {
    if (row.hasAttribute("aria-selected")) {
      row.dispatchEvent(new CustomEvent("spar-select", { detail: mode }));
    }
  }

  private onClick(event: MouseEvent): void {
    const row = (event.target as Element | null)?.closest?.('[role="row"]');
    if (row === null || row === undefined || row.hasAttribute("header")) {
      return;
    }
    const mode = event.metaKey || event.ctrlKey ? "toggle" : event.shiftKey ? "extend" : "replace";
    this.select(row, this.isMultiselectable() ? mode : "replace");
  }
}

/** The rows' group: its offset and full height make each row sit where it would if all were there. */
class Body extends SparElement {
  static readonly observedAttributes = ["first", "count"];

  connectedCallback(): void {
    this.apply();
  }

  attributeChangedCallback(): void {
    this.apply();
  }

  private apply(): void {
    this.style.setProperty("--datagrid-first", String(numberAttribute(this, "first")));
    this.style.setProperty("--datagrid-count", String(numberAttribute(this, "count")));
  }
}

class Plain extends SparElement {}

customElements.define("spar-datagrid-table", Table);
customElements.define("spar-datagrid-body", Body);
customElements.define("spar-datagrid-row", class extends Plain {});
customElements.define("spar-datagrid-header", class extends Plain {});
customElements.define("spar-datagrid-cell", class extends Plain {});
