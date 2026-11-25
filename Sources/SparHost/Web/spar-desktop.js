// src/events.ts
var MODIFIERS = [
  ["alt", "altKey"],
  ["ctrl", "ctrlKey"],
  ["meta", "metaKey"],
  ["shift", "shiftKey"]
];
function eventMessage(handler, kind, event, element, state) {
  switch (kind) {
    case "input":
      state.reportedSeq += 1;
      return JSON.stringify({ t: "event", h: handler, kind, value: valueOf(element), seq: state.reportedSeq });
    case "change":
      return JSON.stringify({ t: "event", h: handler, kind, value: valueOf(element), seq: state.reportedSeq });
    case "keydown":
    case "keyup": {
      const keyboard = event;
      const mods = MODIFIERS.filter(([, property]) => keyboard[property]).map(([name]) => name);
      return JSON.stringify({ t: "event", h: handler, kind, key: keyboard.key, mods });
    }
    case "popstate": {
      const state2 = event.state;
      const index = typeof state2?.spar === "number" ? String(state2.spar) : "";
      return JSON.stringify({ t: "event", h: handler, kind, value: index });
    }
    default:
      return JSON.stringify({ t: "event", h: handler, kind });
  }
}
function valueOf(element) {
  const value = element.value;
  return typeof value === "string" ? value : "";
}

// src/protocol.ts
var FrameHeader = {
  /** The two magic bytes that open every frame, `0x55 0x49` ("UI"). */
  magic: [85, 73],
  /** The patch protocol version this renderer speaks. */
  protocolVersion: 2,
  /** The frame kind of a patch batch, the only kind in version 1. */
  patchBatchKind: 1,
  /** The size of the frame header in bytes. */
  byteCount: 8
};
var Opcode = {
  defineString: 1,
  create: 2,
  createText: 3,
  setText: 4,
  setProp: 5,
  setStyle: 6,
  setClass: 7,
  insert: 8,
  remove: 9,
  listen: 10,
  unlisten: 11,
  call: 12,
  setInputValue: 13
};
var MAX_UNSIGNED = Number.MAX_SAFE_INTEGER;
var ProtocolError = class extends Error {
  code;
  offset;
  constructor(code, offset, reason) {
    super(`${reason ?? code} at offset ${offset}`);
    this.name = "ProtocolError";
    this.code = code;
    this.offset = offset;
  }
};

// src/overlay.ts
var NAMES = {
  "spar-root": "root",
  "spar-vstack": "VStack",
  "spar-hstack": "HStack",
  "spar-text": "Text",
  "spar-button": "Button",
  "spar-toggle": "Toggle",
  "spar-textfield": "TextField",
  "spar-spacer": "Spacer",
  "spar-divider": "Divider",
  "spar-padding": "padding",
  "spar-frame": "frame",
  "spar-split": "NavigationSplitView",
  "spar-split-sidebar": "sidebar",
  "spar-split-detail": "detail",
  "spar-measured": "SizeReader",
  "spar-sheet": "sheet",
  "spar-alert": "alert"
};
function describe(element) {
  const classes = [...element.classList];
  const name = classes.map((each) => NAMES[each]).find((each) => each !== void 0) ?? element.localName;
  const rect = element.getBoundingClientRect();
  const size = `${Math.round(rect.width)}\xD7${Math.round(rect.height)}`;
  const parent = element.parentElement;
  let offered = "\u2014";
  if (parent !== null) {
    const style = getComputedStyle(parent);
    const width = parent.clientWidth - parseFloat(style.paddingLeft) - parseFloat(style.paddingRight);
    const height = parent.clientHeight - parseFloat(style.paddingTop) - parseFloat(style.paddingBottom);
    offered = `${Math.round(width)}\xD7${Math.round(height)}`;
  }
  const fillsWidth = classes.includes("spar-fill-h");
  const fillsHeight = classes.includes("spar-fill-v");
  const fills = fillsWidth && fillsHeight ? "both" : fillsWidth ? "width" : fillsHeight ? "height" : "\u2014";
  return `${name} ${size} \xB7 offered ${offered} \xB7 fills ${fills}`;
}
var LayoutOverlay = class {
  root;
  layer;
  canvas;
  highlight;
  label;
  pointer = null;
  frame = 0;
  onPointer = (event) => {
    this.pointer = { x: event.clientX, y: event.clientY };
  };
  onLeave = () => {
    this.pointer = null;
  };
  constructor(root2) {
    this.root = root2;
    const document2 = root2.ownerDocument;
    this.layer = document2.createElement("div");
    this.layer.className = "spar-layout-overlay";
    this.layer.setAttribute("aria-hidden", "true");
    this.canvas = document2.createElement("canvas");
    this.highlight = document2.createElement("div");
    this.highlight.className = "spar-layout-overlay-highlight";
    this.label = document2.createElement("div");
    this.label.className = "spar-layout-overlay-label";
    this.layer.append(this.canvas, this.highlight, this.label);
    document2.body.append(this.layer);
    document2.addEventListener("pointermove", this.onPointer, { capture: true, passive: true });
    document2.documentElement.addEventListener("pointerleave", this.onLeave);
    this.draw();
  }
  /** Removes the overlay and stops drawing. */
  remove() {
    cancelAnimationFrame(this.frame);
    const document2 = this.root.ownerDocument;
    document2.removeEventListener("pointermove", this.onPointer, { capture: true });
    document2.documentElement.removeEventListener("pointerleave", this.onLeave);
    this.layer.remove();
  }
  /** Redraws every frame while shown, so it follows layout, scrolling and resizing. */
  draw() {
    const view = this.root.ownerDocument.defaultView;
    if (view === null) {
      return;
    }
    const ratio = view.devicePixelRatio;
    const width = view.innerWidth;
    const height = view.innerHeight;
    if (this.canvas.width !== width * ratio || this.canvas.height !== height * ratio) {
      this.canvas.width = width * ratio;
      this.canvas.height = height * ratio;
    }
    const context = this.canvas.getContext("2d");
    if (context !== null) {
      context.setTransform(ratio, 0, 0, ratio, 0, 0);
      context.clearRect(0, 0, width, height);
      context.strokeStyle = getComputedStyle(this.layer).color;
      context.lineWidth = 1;
      for (const element of this.root.querySelectorAll("[class*='spar-']")) {
        const rect = element.getBoundingClientRect();
        if (rect.width > 0 || rect.height > 0) {
          context.strokeRect(rect.x + 0.5, rect.y + 0.5, Math.max(rect.width - 1, 0), Math.max(rect.height - 1, 0));
        }
      }
    }
    this.showHovered();
    this.frame = view.requestAnimationFrame(() => this.draw());
  }
  showHovered() {
    const hit = this.pointer === null ? null : this.root.ownerDocument.elementFromPoint(this.pointer.x, this.pointer.y);
    const element = hit?.closest("[class*='spar-']") ?? null;
    if (element === null || !this.root.contains(element) || element === this.root) {
      this.highlight.hidden = true;
      this.label.hidden = true;
      return;
    }
    const rect = element.getBoundingClientRect();
    Object.assign(this.highlight.style, {
      left: `${rect.x}px`,
      top: `${rect.y}px`,
      width: `${rect.width}px`,
      height: `${rect.height}px`
    });
    this.highlight.hidden = false;
    this.label.textContent = describe(element);
    this.label.hidden = false;
    const above = rect.y - this.label.offsetHeight;
    Object.assign(this.label.style, {
      left: `${Math.max(rect.x, 0)}px`,
      top: `${above >= 0 ? above : rect.bottom}px`
    });
  }
};

// src/registry.ts
var PluginRegistry = class {
  modules;
  importModule;
  loading = /* @__PURE__ */ new Map();
  /**
   * @param modules The module URL of each plugin's renderer, by namespace.
   * @param importModule Loads a module; `import()` by default.
   */
  constructor(modules = {}, importModule = (url) => import(
    /* @vite-ignore */
    url
  )) {
    this.modules = new Map(Object.entries(modules));
    this.importModule = importModule;
  }
  /** The namespaces announced in the `hello` message: the plugins this page can load. */
  get namespaces() {
    return [...this.modules.keys()].sort();
  }
  /** Whether a namespace has a renderer. */
  has(namespace) {
    return this.modules.has(namespace);
  }
  /**
   * Loads a namespace's renderer, once; later calls get the same promise. It rejects with the
   * reason if the module can't be loaded.
   */
  load(namespace) {
    let pending = this.loading.get(namespace);
    if (pending === void 0) {
      const url = this.modules.get(namespace);
      pending = url === void 0 ? Promise.reject(new Error(`no renderer for plugin ${JSON.stringify(namespace)}`)) : this.importModule(url).then(() => void 0);
      this.loading.set(namespace, pending);
    }
    return pending;
  }
};
function pluginTag(kind) {
  return `spar-${kind.replace("/", "-")}`;
}

// src/apply.ts
var ROOT_NODE = 1;
var SVG_NAMESPACE = "http://www.w3.org/2000/svg";
var HTML_KIND = /^[a-z][a-z0-9-]*$/;
var SVG_KIND = /^svg:[a-zA-Z][a-zA-Z0-9-]*$/;
var PLUGIN_KIND = /^([a-z][a-z0-9-]*)\/[a-z][a-z0-9-]*$/;
var FORBIDDEN_KINDS = /* @__PURE__ */ new Set(["script", "iframe", "object", "embed", "base", "link", "meta", "style"]);
var ATTRIBUTE_NAME = /^[A-Za-z_:][-A-Za-z0-9_:.]*$/;
var PROPERTY_NAME = /^[A-Za-z_$][A-Za-z0-9_$]*$/;
var FORBIDDEN_PROPERTIES = /* @__PURE__ */ new Set(["innerhtml", "outerhtml", "srcdoc"]);
var URL_NAMES = /* @__PURE__ */ new Set(["href", "xlink:href", "src", "action", "formaction"]);
var METHODS = /* @__PURE__ */ new Set([
  "focus",
  "blur",
  "scrollIntoView",
  "select",
  "pushHistory",
  "replaceHistory",
  "showModal",
  "close"
]);
var FOCUSABLE = "button, input, textarea, select, a[href], [tabindex]";
var DIALOG_METHODS = /* @__PURE__ */ new Set(["showModal", "close"]);
var ROOT_METHODS = /* @__PURE__ */ new Set(["pushHistory", "replaceHistory"]);
var TEXT_INPUT_KINDS = /* @__PURE__ */ new Set(["input", "textarea"]);
var TEXT_KIND = "#text";
var ROOT_KIND = "#root";
function shortcutName(event) {
  const parts = [];
  if (event.altKey) parts.push("alt");
  if (event.ctrlKey) parts.push("ctrl");
  if (event.metaKey) parts.push("meta");
  if (event.shiftKey) parts.push("shift");
  const physical = event.altKey ? /^(?:Key([A-Z])|Digit([0-9]))$/.exec(event.code ?? "") : null;
  const key = physical ? (physical[1] ?? physical[2] ?? "").toLowerCase() : event.key;
  parts.push(key === " " ? "space" : key.toLowerCase());
  return parts.join("+");
}
function isListedShortcut(root2, event) {
  const listed = (root2.getAttribute("data-spar-shortcuts") ?? "").split(" ");
  return listed.includes(shortcutName(event));
}
var EDITING_KEYS = /* @__PURE__ */ new Set(["a", "c", "v", "x", "z", "y"]);
function fieldKeepsKey(event) {
  const target = event.target;
  const isTextField = target?.localName === "input" || target?.localName === "textarea" || target?.isContentEditable === true;
  if (!isTextField) {
    return false;
  }
  if (!event.metaKey && !event.ctrlKey && !event.altKey) {
    return true;
  }
  return (event.metaKey || event.ctrlKey) && EDITING_KEYS.has(event.key.toLowerCase());
}
var Session = class {
  /** Records for nodes that exist; removed nodes are forgotten. */
  nodes = /* @__PURE__ */ new Map();
  /** Every id ever created, since ids are never reused. `0` means "none" and is never valid. */
  usedIDs = /* @__PURE__ */ new Set([0, ROOT_NODE]);
  strings = [];
  document;
  send;
  registry;
  /** The element last clicked, a dialog's opener when nothing has the focus. */
  lastClicked = null;
  /** Where each open dialog returns the focus when it closes. */
  openers = /* @__PURE__ */ new WeakMap();
  /** The plugins whose renderers have started loading. */
  startedPlugins = /* @__PURE__ */ new Set();
  /** Calls on plugin elements waiting for their element to be defined, chained in order. */
  pendingCalls = /* @__PURE__ */ new WeakMap();
  /** The layout overlay, while the root's `data-spar-overlay` asks for it. */
  overlay = null;
  /** Watches the elements Swift listens to for `resize`, created when the first one is. */
  resizeObserver = null;
  /** The handler for each watched element. */
  resizeHandlers = /* @__PURE__ */ new Map();
  constructor(root2, send, registry) {
    this.document = root2.ownerDocument;
    this.send = send;
    this.registry = registry;
    this.nodes.set(ROOT_NODE, record(root2, ROOT_KIND));
    this.document.addEventListener("click", (event) => {
      const target = event.target;
      this.lastClicked = target?.closest?.(FOCUSABLE) ?? target;
    }, true);
  }
  /**
   * Validates a whole frame without changing anything.
   *
   * @returns the strings the frame defines, to pass to `commit`.
   * @throws {ProtocolError} for the first op that cannot be applied.
   */
  validate(ops, offsets) {
    const stage = new Stage(this);
    ops.forEach((op, index) => stage.check(op, offsets[index] ?? 0));
    return stage.newStrings;
  }
  /**
   * Applies a validated frame.
   *
   * @returns errors from DOM property assignments that threw. Those assignments are skipped;
   *   the rest of the frame is applied.
   */
  commit(ops, offsets, newStrings) {
    this.strings.push(...newStrings);
    const failures = [];
    ops.forEach((op, index) => {
      const failure = this.applyOp(op, offsets[index] ?? 0);
      if (failure) {
        failures.push(failure);
      }
    });
    return failures;
  }
  string(sid) {
    return this.strings[sid - 1] ?? "";
  }
  node(id) {
    const node = this.nodes.get(id);
    if (!node) {
      throw new Error(`renderer invariant broken: node ${id} missing after validation`);
    }
    return node;
  }
  element(id) {
    return this.node(id).dom;
  }
  /**
   * Loads a plugin's renderer unless its element is already defined, starting each plugin's
   * load once; reports a failure once.
   */
  loadPlugin(namespace, tag) {
    const registry = this.document.defaultView?.customElements;
    if (registry?.get(tag) !== void 0 || this.startedPlugins.has(namespace)) {
      return;
    }
    this.startedPlugins.add(namespace);
    this.registry.load(namespace).catch((error) => {
      const reason = error instanceof Error ? error.message : String(error);
      this.send(JSON.stringify({
        t: "error",
        code: "pluginLoadFailed",
        offset: 0,
        detail: `the renderer for plugin ${JSON.stringify(namespace)} didn't load: ${reason}`
      }));
    });
  }
  /**
   * Calls a method a plugin element defines. Before the element is defined, the call waits,
   * behind any earlier ones for the same element, so calls always run in order.
   */
  callPluginElement(element, method, args) {
    const registry = this.document.defaultView?.customElements;
    const call = () => {
      const target = element[method];
      if (typeof target === "function") {
        target.apply(element, args);
      }
    };
    const earlier = this.pendingCalls.get(element);
    const defined = registry?.get(element.localName) !== void 0;
    if (defined && earlier === void 0) {
      call();
      return;
    }
    const ready = earlier ?? registry?.whenDefined(element.localName).then(() => void 0) ?? Promise.resolve();
    const next = ready.then(call);
    this.pendingCalls.set(element, next);
    void next.finally(() => {
      if (this.pendingCalls.get(element) === next) {
        this.pendingCalls.delete(element);
      }
    });
  }
  watchSize(element, handler) {
    if (this.resizeObserver === null) {
      const Observer = this.document.defaultView?.ResizeObserver;
      if (Observer === void 0) {
        return;
      }
      this.resizeObserver = new Observer((entries) => this.reportSizes(entries));
    }
    this.resizeHandlers.set(element, handler);
    this.resizeObserver.observe(element);
  }
  unwatchSize(element) {
    this.resizeHandlers.delete(element);
    this.resizeObserver?.unobserve(element);
  }
  /**
   * Sends the sizes that changed in one rendering frame as one message. An element that isn't
   * rendered, such as one on a hidden screen, isn't reported, so it keeps its last size.
   */
  reportSizes(entries) {
    const sizes = [];
    for (const entry of entries) {
      const handler = this.resizeHandlers.get(entry.target);
      if (handler === void 0 || entry.target.getClientRects().length === 0) {
        continue;
      }
      sizes.push({ h: handler, width: entry.contentRect.width, height: entry.contentRect.height });
    }
    if (sizes.length > 0) {
      this.send(JSON.stringify({ t: "sizes", sizes }));
    }
  }
  applyOp(op, offset) {
    switch (op.op) {
      case "defineString":
        return;
      case "create": {
        const kind = this.string(op.kind);
        const plugin = PLUGIN_KIND.exec(kind);
        if (plugin !== null) {
          const element = this.document.createElement(pluginTag(kind));
          this.nodes.set(op.node, record(element, kind));
          this.usedIDs.add(op.node);
          this.loadPlugin(plugin[1] ?? "", pluginTag(kind));
          return;
        }
        const dom = kind === "svg" ? this.document.createElementNS(SVG_NAMESPACE, "svg") : kind.startsWith("svg:") ? this.document.createElementNS(SVG_NAMESPACE, kind.slice(4)) : this.document.createElement(kind);
        this.nodes.set(op.node, record(dom, kind));
        this.usedIDs.add(op.node);
        return;
      }
      case "createText":
        this.nodes.set(op.node, record(this.document.createTextNode(this.string(op.text)), TEXT_KIND));
        this.usedIDs.add(op.node);
        return;
      case "setText":
        this.node(op.node).dom.data = this.string(op.text);
        return;
      case "setProp":
        return this.setProp(this.element(op.node), this.string(op.key), this.jsValue(op.value), offset);
      case "setStyle": {
        const style = this.element(op.node).style;
        const key = this.string(op.key);
        const value = this.jsValue(op.value);
        if (value === null) {
          style.removeProperty(key);
        } else {
          style.setProperty(key, String(value));
        }
        return;
      }
      case "setClass":
        this.element(op.node).setAttribute("class", this.string(op.classes));
        return;
      case "insert": {
        const parent = this.node(op.parent);
        const child = this.node(op.child);
        const before = op.before === 0 ? null : this.node(op.before).dom;
        parent.dom.insertBefore(child.dom, before);
        this.nodes.get(child.parent)?.children.delete(op.child);
        parent.children.add(op.child);
        child.parent = op.parent;
        return;
      }
      case "remove": {
        const node = this.node(op.node);
        node.dom.remove();
        this.nodes.get(node.parent)?.children.delete(op.node);
        this.forget(op.node);
        return;
      }
      case "listen": {
        const node = this.node(op.node);
        const kind = this.string(op.event);
        const existing = node.listeners.get(kind);
        if (existing) {
          existing.target.removeEventListener(kind, existing.listener);
        }
        const handler = op.handler;
        const element = node.dom;
        if (kind === "resize") {
          this.watchSize(element, handler);
          const target = { removeEventListener: () => this.unwatchSize(element) };
          node.listeners.set(kind, { handler, listener: () => {
          }, target });
          return;
        }
        if (kind === "cancel" && node.kind === "dialog") {
          const listener2 = (event) => {
            if (event.type === "keydown") {
              const keyboard = event;
              if (keyboard.key !== "Escape" || keyboard.isComposing || keyboard.defaultPrevented) {
                return;
              }
              keyboard.stopPropagation();
            }
            event.preventDefault();
            this.send(eventMessage(handler, kind, event, element, node));
          };
          element.addEventListener("keydown", listener2);
          element.addEventListener("cancel", listener2);
          const target = {
            removeEventListener: () => {
              element.removeEventListener("keydown", listener2);
              element.removeEventListener("cancel", listener2);
            }
          };
          node.listeners.set(kind, { handler, listener: listener2, target });
          return;
        }
        if (op.node === ROOT_NODE && kind === "popstate") {
          const target = this.document.defaultView;
          if (target === null) {
            return;
          }
          const listener2 = (event) => this.send(eventMessage(handler, kind, event, element, node));
          target.addEventListener(kind, listener2);
          node.listeners.set(kind, { handler, listener: listener2, target });
          return;
        }
        if (op.node === ROOT_NODE && (kind === "keydown" || kind === "keyup")) {
          const target = this.document;
          const listener2 = (event) => {
            const keyboard = event;
            if (!isListedShortcut(element, keyboard) || fieldKeepsKey(keyboard)) {
              return;
            }
            keyboard.preventDefault();
            this.send(eventMessage(handler, kind, event, element, node));
          };
          target.addEventListener(kind, listener2);
          node.listeners.set(kind, { handler, listener: listener2, target });
          return;
        }
        const listener = (event) => this.send(eventMessage(handler, kind, event, element, node));
        node.dom.addEventListener(kind, listener);
        node.listeners.set(kind, { handler, listener, target: node.dom });
        return;
      }
      case "unlisten": {
        const node = this.node(op.node);
        const kind = this.string(op.event);
        const existing = node.listeners.get(kind);
        if (existing) {
          existing.target.removeEventListener(kind, existing.listener);
          node.listeners.delete(kind);
        }
        return;
      }
      case "call": {
        const element = this.element(op.node);
        const args = op.args.map((arg) => this.jsValue(arg));
        if (this.nodes.get(op.node)?.kind.includes("/")) {
          this.callPluginElement(element, this.string(op.method), args);
          return;
        }
        switch (this.string(op.method)) {
          case "focus":
            element.focus();
            return;
          case "blur":
            element.blur();
            return;
          case "scrollIntoView":
            element.scrollIntoView(...args);
            return;
          case "select":
            element.select();
            return;
          case "showModal": {
            const dialog = element;
            if (dialog.open) {
              return;
            }
            const active = this.document.activeElement;
            const opener = active !== null && active !== this.document.body ? active : this.lastClicked;
            if (opener !== null) {
              this.openers.set(dialog, opener);
            }
            dialog.showModal();
            return;
          }
          case "close": {
            const dialog = element;
            dialog.close();
            const opener = this.openers.get(dialog);
            this.openers.delete(dialog);
            const active = this.document.activeElement;
            const lost = active === null || active === this.document.body || dialog.contains(active);
            if (opener !== void 0 && opener.isConnected !== false && lost) {
              opener.focus();
            }
            return;
          }
          case "pushHistory":
          case "replaceHistory": {
            const [url, index] = args;
            const history = this.document.defaultView?.history;
            if (this.string(op.method) === "pushHistory") {
              history?.pushState({ spar: index }, "", url);
            } else {
              history?.replaceState({ spar: index }, "", url);
            }
            return;
          }
        }
        return;
      }
      case "setInputValue": {
        const node = this.node(op.node);
        const input = node.dom;
        const value = this.string(op.value);
        if (op.seq >= node.reportedSeq && input.value !== value) {
          input.value = value;
        }
        return;
      }
    }
  }
  setProp(element, key, value, offset) {
    if (key.startsWith(".")) {
      const name = key.slice(1);
      try {
        element[name] = value;
      } catch (error) {
        const reason = error instanceof Error ? error.message : String(error);
        return new ProtocolError("invalidValue", offset, `assigning property ${name} failed (${reason})`);
      }
      return;
    }
    if (value === null || value === false) {
      element.removeAttribute(key);
    } else {
      element.setAttribute(key, value === true ? "" : String(value));
    }
    if (key === "data-spar-title" && element === this.nodes.get(ROOT_NODE)?.dom && typeof value === "string") {
      this.document.title = value;
    }
    if (key === "data-spar-overlay" && element === this.nodes.get(ROOT_NODE)?.dom) {
      if (value === "layout" && this.overlay === null) {
        this.overlay = new LayoutOverlay(element);
      } else if (value !== "layout" && this.overlay !== null) {
        this.overlay.remove();
        this.overlay = null;
      }
    }
    return;
  }
  jsValue(value) {
    switch (value.type) {
      case "null":
        return null;
      case "bool":
      case "int":
      case "float":
        return value.value;
      case "string":
        return this.string(value.sid);
    }
  }
  forget(id) {
    const node = this.nodes.get(id);
    if (!node) {
      return;
    }
    this.nodes.delete(id);
    for (const [kind, listener] of node.listeners) {
      listener.target.removeEventListener(kind, listener.listener);
    }
    for (const child of node.children) {
      this.forget(child);
    }
  }
  /** Whether every element has a member of this name, as `remove` and `focus` are. */
  isBuiltInElementMember(name) {
    const prototype = this.document.defaultView?.HTMLElement?.prototype;
    return prototype !== void 0 && name in prototype;
  }
  /** Whether a namespaced kind has a plugin renderer. */
  hasPlugin(namespace) {
    return this.registry.has(namespace);
  }
};
function record(dom, kind) {
  return { dom, kind, parent: 0, children: /* @__PURE__ */ new Set(), listeners: /* @__PURE__ */ new Map(), reportedSeq: 0 };
}
var Stage = class {
  newStrings = [];
  session;
  created = /* @__PURE__ */ new Map();
  parents = /* @__PURE__ */ new Map();
  removed = /* @__PURE__ */ new Set();
  constructor(session) {
    this.session = session;
  }
  check(op, offset) {
    switch (op.op) {
      case "defineString": {
        const next = this.session.strings.length + this.newStrings.length + 1;
        if (op.sid !== next) {
          throw new ProtocolError("stringOutOfOrder", offset, `string ${op.sid} defined, expected ${next}`);
        }
        this.newStrings.push(op.value);
        return;
      }
      case "create": {
        this.checkNewNode(op.node, offset);
        const kind = this.string(op.kind, offset);
        this.checkKind(kind, offset);
        this.created.set(op.node, { kind });
        this.parents.set(op.node, 0);
        return;
      }
      case "createText":
        this.checkNewNode(op.node, offset);
        this.string(op.text, offset);
        this.created.set(op.node, { kind: TEXT_KIND });
        this.parents.set(op.node, 0);
        return;
      case "setText":
        if (this.node(op.node, offset).kind !== TEXT_KIND) {
          throw new ProtocolError("wrongNodeType", offset, `setText on element ${op.node}`);
        }
        this.string(op.text, offset);
        return;
      case "setProp":
        this.element(op.node, offset);
        this.checkProp(this.string(op.key, offset), this.value(op.value, offset), offset);
        return;
      case "setStyle": {
        this.element(op.node, offset);
        this.string(op.key, offset);
        if (op.value.type === "bool") {
          throw new ProtocolError("invalidValue", offset, "a style value cannot be a bool");
        }
        this.value(op.value, offset);
        return;
      }
      case "setClass":
        this.element(op.node, offset);
        this.string(op.classes, offset);
        return;
      case "insert":
        this.checkInsert(op.parent, op.child, op.before, offset);
        this.parents.set(op.child, op.parent);
        return;
      case "remove":
        this.node(op.node, offset);
        if (op.node === ROOT_NODE) {
          throw new ProtocolError("invalidInsert", offset, "the root cannot be removed");
        }
        this.removed.add(op.node);
        return;
      case "listen":
        this.element(op.node, offset);
        if (this.string(op.event, offset) === "") {
          throw new ProtocolError("invalidValue", offset, "empty event name");
        }
        return;
      case "unlisten":
        this.element(op.node, offset);
        this.string(op.event, offset);
        return;
      case "call": {
        const node = this.element(op.node, offset);
        const method = this.string(op.method, offset);
        if (node.kind.includes("/")) {
          const builtIn = this.session.isBuiltInElementMember(method);
          if (!PROPERTY_NAME.test(method) || builtIn) {
            throw new ProtocolError("unknownMethod", offset, `${JSON.stringify(method)} isn't a plugin element's method`);
          }
          op.args.forEach((arg) => this.value(arg, offset));
          return;
        }
        if (!METHODS.has(method)) {
          throw new ProtocolError("unknownMethod", offset, `unknown method ${JSON.stringify(method)}`);
        }
        if (method === "select" && !TEXT_INPUT_KINDS.has(node.kind)) {
          throw new ProtocolError("wrongNodeType", offset, `select on ${node.kind}`);
        }
        if (DIALOG_METHODS.has(method) && node.kind !== "dialog") {
          throw new ProtocolError("wrongNodeType", offset, `${method} on ${node.kind}`);
        }
        if (ROOT_METHODS.has(method) !== (op.node === ROOT_NODE)) {
          throw new ProtocolError("wrongNodeType", offset, `${method} on node ${op.node}`);
        }
        if (ROOT_METHODS.has(method)) {
          const [url, index] = op.args;
          if (op.args.length !== 2 || url?.type !== "string" || index?.type !== "int") {
            throw new ProtocolError("invalidValue", offset, `${method} takes a URL and an index`);
          }
        }
        op.args.forEach((arg) => this.value(arg, offset));
        return;
      }
      case "setInputValue":
        if (!TEXT_INPUT_KINDS.has(this.element(op.node, offset).kind)) {
          throw new ProtocolError("wrongNodeType", offset, `setInputValue on node ${op.node}`);
        }
        this.string(op.value, offset);
        return;
    }
  }
  string(sid, offset) {
    const existing = this.session.strings.length;
    const value = sid >= 1 && sid <= existing ? this.session.strings[sid - 1] : this.newStrings[sid - existing - 1];
    if (value === void 0) {
      throw new ProtocolError("unknownString", offset, `string ${sid} is not defined`);
    }
    return value;
  }
  value(value, offset) {
    switch (value.type) {
      case "null":
        return null;
      case "bool":
      case "int":
      case "float":
        return value.value;
      case "string":
        return this.string(value.sid, offset);
    }
  }
  parentOf(id) {
    return this.parents.get(id) ?? this.session.nodes.get(id)?.parent ?? 0;
  }
  /** The node as staged, if it exists and no ancestor of it has been removed. */
  node(id, offset) {
    const shape = this.created.get(id) ?? this.session.nodes.get(id);
    let exists = shape !== void 0;
    for (let current = id; exists && current !== 0; current = this.parentOf(current)) {
      exists = !this.removed.has(current);
    }
    if (!shape || !exists) {
      throw new ProtocolError("unknownNode", offset, `node ${id} does not exist`);
    }
    return shape;
  }
  element(id, offset) {
    const shape = this.node(id, offset);
    if (shape.kind === TEXT_KIND) {
      throw new ProtocolError("wrongNodeType", offset, `node ${id} is a text node`);
    }
    return shape;
  }
  checkNewNode(id, offset) {
    if (this.session.usedIDs.has(id) || this.created.has(id)) {
      throw new ProtocolError("duplicateNode", offset, `node id ${id} was used before`);
    }
  }
  checkKind(kind, offset) {
    const slash = kind.indexOf("/");
    if (slash >= 0) {
      if (!PLUGIN_KIND.test(kind)) {
        throw new ProtocolError("forbiddenKind", offset, `plugin kind ${JSON.stringify(kind)} isn't namespace/name`);
      }
      if (!this.session.hasPlugin(kind.slice(0, slash))) {
        throw new ProtocolError("unknownPlugin", offset, `no plugin renders ${JSON.stringify(kind)}`);
      }
      return;
    }
    const valid = kind === "svg" || HTML_KIND.test(kind) || SVG_KIND.test(kind);
    const name = kind.startsWith("svg:") ? kind.slice(4) : kind;
    if (!valid || FORBIDDEN_KINDS.has(name)) {
      throw new ProtocolError("forbiddenKind", offset, `kind ${JSON.stringify(kind)} is not allowed`);
    }
  }
  checkProp(key, value, offset) {
    const isProperty = key.startsWith(".");
    const name = isProperty ? key.slice(1) : key;
    if (!(isProperty ? PROPERTY_NAME : ATTRIBUTE_NAME).test(name)) {
      throw new ProtocolError("invalidValue", offset, `invalid ${isProperty ? "property" : "attribute"} name ${JSON.stringify(name)}`);
    }
    const lower = name.toLowerCase();
    const forbidden = lower.startsWith("on") || FORBIDDEN_PROPERTIES.has(lower) || URL_NAMES.has(lower) && typeof value === "string" && isScriptURL(value);
    if (forbidden) {
      throw new ProtocolError("forbiddenProp", offset, `${JSON.stringify(key)} is not allowed`);
    }
  }
  checkInsert(parentID, childID, beforeID, offset) {
    if (this.node(parentID, offset).kind === TEXT_KIND) {
      throw new ProtocolError("wrongNodeType", offset, `cannot insert into text node ${parentID}`);
    }
    this.node(childID, offset);
    if (childID === ROOT_NODE) {
      throw new ProtocolError("invalidInsert", offset, "the root cannot be inserted");
    }
    if (beforeID !== 0) {
      this.node(beforeID, offset);
      if (beforeID === childID || this.parentOf(beforeID) !== parentID) {
        throw new ProtocolError("invalidInsert", offset, `node ${beforeID} is not another child of ${parentID}`);
      }
    }
    for (let current = parentID; current !== 0; current = this.parentOf(current)) {
      if (current === childID) {
        throw new ProtocolError("invalidInsert", offset, `inserting ${childID} into ${parentID} makes a cycle`);
      }
    }
  }
};
function isScriptURL(url) {
  return url.replace(/[\x00-\x20]/g, "").toLowerCase().startsWith("javascript:");
}

// src/decode.ts
var utf8 = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true });
function decodeFrame(bytes) {
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  if (bytes.length < FrameHeader.byteCount) {
    throw new ProtocolError("truncated", bytes.length);
  }
  if (view.getUint8(0) !== FrameHeader.magic[0] || view.getUint8(1) !== FrameHeader.magic[1]) {
    throw new ProtocolError("badMagic", 0);
  }
  if (view.getUint8(2) !== FrameHeader.protocolVersion) {
    throw new ProtocolError("unsupportedVersion", 2, `unsupported version ${view.getUint8(2)}`);
  }
  if (view.getUint8(3) !== FrameHeader.patchBatchKind) {
    throw new ProtocolError("unknownFrameKind", 3, `unknown frame kind ${hexByte(view.getUint8(3))}`);
  }
  const end = FrameHeader.byteCount + view.getUint32(4, true);
  if (bytes.length < end) {
    throw new ProtocolError("truncated", bytes.length);
  }
  if (bytes.length > end) {
    throw new ProtocolError("lengthMismatch", end);
  }
  const reader = new Reader(bytes, view, FrameHeader.byteCount, end);
  const ops = [];
  const offsets = [];
  while (reader.offset < end) {
    offsets.push(reader.offset);
    ops.push(reader.op());
  }
  return { ops, offsets };
}
var Reader = class {
  offset;
  bytes;
  view;
  end;
  constructor(bytes, view, offset, end) {
    this.bytes = bytes;
    this.view = view;
    this.offset = offset;
    this.end = end;
  }
  op() {
    const start = this.offset;
    const code = this.byte();
    switch (code) {
      case Opcode.defineString:
        return { op: "defineString", sid: this.varint(), value: this.string() };
      case Opcode.create:
        return { op: "create", node: this.varint(), kind: this.varint() };
      case Opcode.createText:
        return { op: "createText", node: this.varint(), text: this.varint() };
      case Opcode.setText:
        return { op: "setText", node: this.varint(), text: this.varint() };
      case Opcode.setProp:
        return { op: "setProp", node: this.varint(), key: this.varint(), value: this.value() };
      case Opcode.setStyle:
        return { op: "setStyle", node: this.varint(), key: this.varint(), value: this.value() };
      case Opcode.setClass:
        return { op: "setClass", node: this.varint(), classes: this.varint() };
      case Opcode.insert:
        return { op: "insert", parent: this.varint(), child: this.varint(), before: this.varint() };
      case Opcode.remove:
        return { op: "remove", node: this.varint() };
      case Opcode.listen:
        return { op: "listen", node: this.varint(), event: this.varint(), handler: this.varint() };
      case Opcode.unlisten:
        return { op: "unlisten", node: this.varint(), event: this.varint() };
      case Opcode.call: {
        const node = this.varint();
        const method = this.varint();
        const count = this.varint();
        const args = [];
        for (let index = 0; index < count; index++) {
          args.push(this.value());
        }
        return { op: "call", node, method, args };
      }
      case Opcode.setInputValue:
        return { op: "setInputValue", node: this.varint(), value: this.varint(), seq: this.varint() };
      default:
        throw new ProtocolError("unknownOp", start, `unknown op ${hexByte(code)}`);
    }
  }
  value() {
    const start = this.offset;
    const tag = this.byte();
    switch (tag) {
      case 0:
        return { type: "null" };
      case 1:
        return { type: "bool", value: false };
      case 2:
        return { type: "bool", value: true };
      case 3:
        return { type: "int", value: this.signedVarint() };
      case 4:
        return this.float64();
      case 5:
        return { type: "string", sid: this.varint() };
      default:
        throw new ProtocolError("unknownValueTag", start, `unknown value tag ${tag}`);
    }
  }
  byte() {
    if (this.offset >= this.end) {
      throw new ProtocolError("truncated", this.end);
    }
    return this.view.getUint8(this.offset++);
  }
  /** Reads a shortest-form unsigned varint no larger than `2^53 - 1`. */
  varint() {
    const start = this.offset;
    let value = 0;
    let scale = 1;
    let count = 0;
    for (; ; ) {
      if (count === 8) {
        throw new ProtocolError("varintOverflow", start);
      }
      const byte = this.byte();
      count++;
      value += (byte & 127) * scale;
      scale *= 128;
      if ((byte & 128) === 0) {
        if (count > 1 && byte === 0) {
          throw new ProtocolError("overlongVarint", start);
        }
        break;
      }
    }
    if (value > MAX_UNSIGNED) {
      throw new ProtocolError("varintOverflow", start);
    }
    return value;
  }
  /**
   * Reads a zigzag varint within `±(2^53 - 1)`.
   *
   * The zigzag form needs up to 54 bits, more than a `Number` holds exactly, so this
   * accumulates `raw >> 1` and the sign bit separately; each fits exactly.
   */
  signedVarint() {
    const start = this.offset;
    let half = 0;
    let negative = false;
    let scale = 1;
    let count = 0;
    for (; ; ) {
      if (count === 8) {
        throw new ProtocolError("varintOverflow", start);
      }
      const byte = this.byte();
      const group = byte & 127;
      if (count === 0) {
        negative = (group & 1) === 1;
        half = group >>> 1;
        scale = 64;
      } else {
        half += group * scale;
        scale *= 128;
      }
      count++;
      if ((byte & 128) === 0) {
        if (count > 1 && byte === 0) {
          throw new ProtocolError("overlongVarint", start);
        }
        break;
      }
    }
    if (half > MAX_UNSIGNED || half === MAX_UNSIGNED && negative) {
      throw new ProtocolError("varintOverflow", start);
    }
    return negative ? -half - 1 : half;
  }
  float64() {
    if (this.end - this.offset < 8) {
      throw new ProtocolError("truncated", this.end);
    }
    const low = this.view.getUint32(this.offset, true);
    const high = this.view.getUint32(this.offset + 4, true);
    const value = this.view.getFloat64(this.offset, true);
    this.offset += 8;
    return { type: "float", value, bits: hex32(high) + hex32(low) };
  }
  string() {
    const length = this.varint();
    if (length > this.end - this.offset) {
      throw new ProtocolError("truncated", this.end);
    }
    const start = this.offset;
    let slice = this.bytes.subarray(start, start + length);
    if (typeof SharedArrayBuffer !== "undefined" && slice.buffer instanceof SharedArrayBuffer) {
      slice = slice.slice();
    }
    let value;
    try {
      value = utf8.decode(slice);
    } catch {
      throw new ProtocolError("invalidUTF8", start);
    }
    this.offset += length;
    return value;
  }
};
function hexByte(byte) {
  return "0x" + byte.toString(16).toUpperCase().padStart(2, "0");
}
function hex32(word) {
  return word.toString(16).padStart(8, "0");
}

// src/renderer.ts
var Renderer = class {
  send;
  registry;
  session;
  root;
  constructor(options) {
    this.send = options.send;
    this.registry = options.registry ?? new PluginRegistry(options.plugins);
    this.root = options.root;
    options.root.classList.add("spar-root");
    this.session = new Session(options.root, options.send, this.registry);
  }
  /** Sends the `hello` message Swift waits for before sending patches. */
  start() {
    const version = FrameHeader.protocolVersion;
    const location = this.root.ownerDocument.defaultView?.location.hash ?? "";
    this.send(
      JSON.stringify({ t: "hello", protocol: [version, version], plugins: this.registry.namespaces, location })
    );
  }
  /**
   * Applies one frame, all or nothing.
   *
   * A frame that fails to decode, or holds any op that cannot be applied, changes nothing and is
   * reported in one `error` message. A DOM property assignment that throws is skipped and
   * reported after the rest of the frame is applied.
   *
   * @returns the errors reported, empty when the frame applied cleanly.
   */
  receive(frame) {
    let errors;
    try {
      const { ops, offsets } = decodeFrame(frame);
      const newStrings = this.session.validate(ops, offsets);
      errors = this.session.commit(ops, offsets, newStrings);
    } catch (error) {
      if (!(error instanceof ProtocolError)) {
        throw error;
      }
      errors = [error];
    }
    for (const error of errors) {
      this.send(JSON.stringify({ t: "error", code: error.code, offset: error.offset, detail: error.message }));
    }
    return errors;
  }
};

// src/desktop.ts
async function startDesktop(options) {
  const channel = globalThis.webkit?.messageHandlers?.spar;
  const send = options.send ?? (channel === void 0 ? void 0 : (message) => channel.postMessage(message));
  if (send === void 0) {
    throw new Error("no Spar host: this page must be loaded by the desktop host");
  }
  const framesURL = options.framesURL ?? "app://spar/frames";
  const fetchFrames = options.fetchFrames ?? defaultFetch;
  const plugins = options.plugins ?? await hostPlugins();
  const renderer = new Renderer({ root: options.root, send, plugins });
  renderer.start();
  for (; ; ) {
    let bytes;
    try {
      bytes = await fetchFrames(framesURL);
    } catch {
      return;
    }
    if (bytes.length === 0) {
      return;
    }
    for (const frame of splitFrames(bytes)) {
      renderer.receive(frame);
    }
  }
}
async function hostPlugins() {
  try {
    const response = await fetch("app://spar/plugins.json", { cache: "no-store" });
    return response.ok ? await response.json() : {};
  } catch {
    return {};
  }
}
async function defaultFetch(url) {
  const response = await fetch(url, { cache: "no-store" });
  if (!response.ok) {
    throw new Error(`frame stream ended: ${response.status}`);
  }
  return new Uint8Array(await response.arrayBuffer());
}
function splitFrames(bytes) {
  const frames = [];
  let offset = 0;
  while (offset < bytes.length) {
    const remaining = bytes.length - offset;
    if (remaining < 8) {
      frames.push(bytes.subarray(offset));
      break;
    }
    const view = new DataView(bytes.buffer, bytes.byteOffset + offset, 8);
    const length = 8 + view.getUint32(4, true);
    if (length > remaining) {
      frames.push(bytes.subarray(offset));
      break;
    }
    frames.push(bytes.subarray(offset, offset + length));
    offset += length;
  }
  return frames;
}

// src/desktop-entry.ts
var root = document.getElementById("app");
if (root === null) {
  console.error("[Spar] the page has no #app element");
} else {
  startDesktop({ root }).catch((error) => console.error("[Spar]", error));
}
