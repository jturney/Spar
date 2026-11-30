// src/protocol.ts
var FrameHeader = {
  /** The two magic bytes that open every frame, `0x55 0x49` ("UI"). */
  magic: [85, 73],
  /** The patch protocol version this renderer speaks. */
  protocolVersion: 3,
  /** The oldest version it reads: v3 only adds to v2, so a v2 build's frames read the same. */
  oldestVersion: 2,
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
  setInputValue: 13,
  animate: 14,
  leave: 15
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
    default: {
      const detail = event.detail;
      return typeof detail === "string" ? JSON.stringify({ t: "event", h: handler, kind, value: detail }) : JSON.stringify({ t: "event", h: handler, kind });
    }
  }
}
function valueOf(element) {
  const value = element.value;
  return typeof value === "string" ? value : "";
}

// src/placement.ts
function placeAt(anchor, size, view) {
  const left = Math.max(0, Math.min(anchor.left, view.width - size.width));
  const below = anchor.bottom;
  const top = below + size.height <= view.height || anchor.top < size.height ? below : anchor.top - size.height;
  return { left, top: Math.max(0, top) };
}
function placeFixed(element, anchor, view) {
  element.style.position = "fixed";
  element.style.margin = "0";
  const { left, top } = placeAt(anchor, element.getBoundingClientRect(), view);
  element.style.left = `${left}px`;
  element.style.top = `${top}px`;
}

// src/menus.ts
var MENU_BUTTON = 'button[aria-haspopup="menu"]';
var ITEM = '[role="menuitem"], [role="menuitemcheckbox"]';
function menuOf(button) {
  const next = button.nextElementSibling;
  return next?.getAttribute("role") === "menu" ? next : null;
}
function isElement(target) {
  return typeof target === "object" && target !== null && target.nodeType === 1;
}
function isFocusable(target) {
  return isElement(target) && typeof target.focus === "function";
}
function isDisabled(item) {
  return item.getAttribute("aria-disabled") === "true" || item.hasAttribute("disabled");
}
function enabledItems(menu) {
  return [...menu.querySelectorAll(ITEM)].filter((item) => !isDisabled(item));
}
function keyShortcuts(element) {
  return (element.getAttribute("aria-keyshortcuts") ?? "").toLowerCase().split(/\s+/).filter(Boolean);
}
var Menus = class {
  root;
  document;
  /**
   * The menu that's open, and its owner: the menu button that opened it or, for a menu with no
   * button, the element the menu came from. Only a menu button carries `aria-expanded`.
   */
  open = null;
  /** What had the focus before it moved into a menu bar, where a choice gives it back. */
  returnFocus = null;
  /** Set while the renderer clicks a chosen item itself, so its own click isn't a new choice. */
  choosing = false;
  /** Whether Alt went down with no other key since, so its release moves into the menu bar. */
  altAlone = false;
  listeners = [];
  /** Whether F10 and Alt reach the menu bar from anywhere in the document. */
  documentKeys;
  /**
   * @param documentKeys Whether F10 and Alt reach a menu bar from anywhere in the document, as
   *   they do in an app's session; an extension instance's menus listen only within its root.
   */
  constructor(root2, documentKeys) {
    this.root = root2;
    this.document = root2.ownerDocument;
    this.documentKeys = documentKeys;
    this.listen(root2, "click", (event) => this.click(event), true);
    this.listen(root2, "focusin", (event) => this.focusin(event), true);
    this.listen(root2, "pointerover", (event) => this.pointerover(event), true);
    const keys = documentKeys ? this.document : root2;
    this.listen(keys, "keydown", (event) => this.keydown(event), true);
    this.listen(keys, "keyup", (event) => this.keyup(event), true);
    this.listen(this.root, "toggle", (event) => this.toggled(event), true);
  }
  /** Removes every listener, as the session closes. */
  close() {
    for (const [target, type, listener, capture] of this.listeners) {
      target.removeEventListener(type, listener, capture);
    }
    this.listeners.length = 0;
  }
  listen(target, type, listener, capture) {
    target.addEventListener(type, listener, capture);
    this.listeners.push([target, type, listener, capture]);
  }
  inRoot(target) {
    return isElement(target) && this.root.contains(target);
  }
  barOf(element) {
    return element.closest('[role="menubar"]');
  }
  barButtons(bar) {
    return [...bar.querySelectorAll(MENU_BUTTON)].filter((button) => this.barOf(button) === bar);
  }
  // MARK: Opening and closing
  openMenu(button, focus) {
    const menu = menuOf(button);
    if (menu === null) {
      return;
    }
    this.show(button, menu, focus);
  }
  /** Opens `menu` for `owner`, below the owner's rectangle. */
  show(owner, menu, focus) {
    if (this.open?.owner === owner) {
      if (focus !== "none") {
        this.focusItem(menu, focus);
      }
      return;
    }
    this.closeMenu("none");
    this.open = { owner, menu };
    if (owner.matches(MENU_BUTTON)) {
      owner.setAttribute("aria-expanded", "true");
    }
    if (!menu.hasAttribute("tabindex")) {
      menu.tabIndex = -1;
    }
    menu.showPopover?.();
    placeFixed(menu, owner.getBoundingClientRect(), this.viewSize());
    if (focus === "none") {
      menu.focus({ preventScroll: true });
    } else {
      this.focusItem(menu, focus);
    }
  }
  viewSize() {
    const view = this.document.defaultView;
    return { width: view?.innerWidth ?? 0, height: view?.innerHeight ?? 0 };
  }
  /**
   * Closes the open menu, and moves the focus: to its button, or to what had the focus before
   * the menu bar, or nowhere.
   */
  closeMenu(focus) {
    const open = this.open;
    if (open === null) {
      return;
    }
    this.open = null;
    if (open.owner.matches(MENU_BUTTON)) {
      open.owner.setAttribute("aria-expanded", "false");
    }
    if (open.menu.matches(":popover-open")) {
      open.menu.hidePopover?.();
    }
    if (focus === "button") {
      open.owner.focus();
    } else if (focus === "return") {
      const target = this.returnFocus;
      this.returnFocus = null;
      if (target !== null && target.isConnected) {
        target.focus();
      } else {
        open.owner.focus();
      }
    }
  }
  focusItem(menu, which) {
    const items = enabledItems(menu);
    (which === "first" ? items[0] : items.at(-1))?.focus();
  }
  /** Chooses an item: the menu closes, the focus goes back where it was, and Swift hears a click. */
  choose(item) {
    if (isDisabled(item)) {
      return;
    }
    const inBar = this.open !== null && this.barOf(this.open.owner) !== null;
    this.closeMenu(inBar ? "return" : "button");
    this.choosing = true;
    try {
      item.click();
    } finally {
      this.choosing = false;
    }
  }
  // MARK: Events
  click(event) {
    const target = event.target;
    if (!this.inRoot(target)) {
      return;
    }
    const button = target.closest(MENU_BUTTON);
    if (button !== null && this.root.contains(button)) {
      if (this.open?.owner === button) {
        this.closeMenu("button");
      } else {
        if (this.barOf(button) !== null && !this.barOf(button).contains(this.document.activeElement)) {
          this.rememberFocus();
        }
        this.openMenu(button, "first");
      }
      return;
    }
    const item = target.closest(ITEM);
    if (item !== null && !this.choosing && this.open?.menu.contains(item)) {
      if (isDisabled(item)) {
        event.preventDefault();
        event.stopPropagation();
        return;
      }
      const inBar = this.barOf(this.open.owner) !== null;
      this.closeMenu(inBar ? "return" : "button");
    }
  }
  rememberFocus() {
    const active = this.document.activeElement;
    this.returnFocus = isFocusable(active) && active !== this.document.body ? active : null;
  }
  focusin(event) {
    const target = event.target;
    if (!this.inRoot(target)) {
      return;
    }
    const bar = this.barOf(target);
    const from = event.relatedTarget;
    if (bar !== null && !(isElement(from) && bar.contains(from)) && this.open === null) {
      if (isFocusable(from) && from.closest('[role="menu"]') === null) {
        this.returnFocus = from;
      }
    }
  }
  pointerover(event) {
    const open = this.open;
    if (open === null || !this.inRoot(event.target)) {
      return;
    }
    const button = event.target.closest(MENU_BUTTON);
    const bar = this.barOf(open.owner);
    if (button !== null && button !== open.owner && bar !== null && this.barOf(button) === bar) {
      this.openMenu(button, "none");
    }
  }
  toggled(event) {
    const open = this.open;
    if (open !== null && event.target === open.menu && event.newState === "closed") {
      const active = this.document.activeElement;
      const focusInside = active === null || active === this.document.body || open.menu.contains(active);
      this.open = null;
      if (open.owner.matches(MENU_BUTTON)) {
        open.owner.setAttribute("aria-expanded", "false");
      }
      if (focusInside) {
        open.owner.focus();
      }
    }
  }
  keyup(event) {
    if (event.key === "Alt" && this.altAlone) {
      this.altAlone = false;
      const bar = this.barWithKey("alt");
      if (bar !== null) {
        event.preventDefault();
        this.toggleBarFocus(bar);
      }
    }
  }
  /** The menu bar whose `aria-keyshortcuts` names `key`. */
  barWithKey(key) {
    for (const bar of this.root.querySelectorAll('[role="menubar"]')) {
      if (keyShortcuts(bar).includes(key)) {
        return bar;
      }
    }
    return null;
  }
  /** Moves the focus into the menu bar, or back out of it when it's there. */
  toggleBarFocus(bar) {
    if (bar.contains(this.document.activeElement)) {
      this.closeMenu("none");
      const target = this.returnFocus;
      this.returnFocus = null;
      target?.focus();
      return;
    }
    this.rememberFocus();
    this.barButtons(bar)[0]?.focus();
  }
  keydown(event) {
    this.altAlone = event.key === "Alt" && !event.ctrlKey && !event.metaKey && !event.shiftKey;
    if (!this.documentKeys && !this.inRoot(event.target)) {
      return;
    }
    if (event.key === "F10" && !event.altKey && !event.ctrlKey && !event.metaKey && !event.shiftKey) {
      const bar = this.barWithKey("f10");
      if (bar !== null) {
        event.preventDefault();
        this.toggleBarFocus(bar);
        return;
      }
    }
    if (event.altKey && !event.ctrlKey && !event.metaKey && event.key.length === 1) {
      const shortcut = `alt+${event.key.toLowerCase()}`;
      for (const button2 of this.root.querySelectorAll(MENU_BUTTON)) {
        if (keyShortcuts(button2).includes(shortcut)) {
          event.preventDefault();
          event.stopPropagation();
          if (this.barOf(button2) !== null && !this.barOf(button2).contains(this.document.activeElement)) {
            this.rememberFocus();
          }
          this.openMenu(button2, "first");
          return;
        }
      }
    }
    const target = event.target;
    if (!isElement(target)) {
      return;
    }
    const open = this.open;
    if (open !== null && open.menu.contains(target)) {
      this.menuKey(event, open);
      return;
    }
    const button = target.closest(MENU_BUTTON);
    if (button !== null && button !== void 0 && this.root.contains(button)) {
      this.buttonKey(event, button);
    }
  }
  /** A key on a menu's button, or on a menu bar's. */
  buttonKey(event, button) {
    const bar = this.barOf(button);
    switch (event.key) {
      case "Enter":
      case " ":
      case "ArrowDown":
        event.preventDefault();
        this.openMenu(button, "first");
        return;
      case "ArrowUp":
        event.preventDefault();
        this.openMenu(button, "last");
        return;
      case "Escape":
        if (bar !== null && this.returnFocus !== null) {
          event.preventDefault();
          this.toggleBarFocus(bar);
        }
        return;
    }
    if (bar !== null) {
      const buttons = this.barButtons(bar);
      const index = buttons.indexOf(button);
      const next = (offset) => buttons[(index + offset + buttons.length) % buttons.length];
      const move = { ArrowRight: next(1), ArrowLeft: next(-1), Home: buttons[0], End: buttons.at(-1) }[event.key];
      if (move !== void 0) {
        event.preventDefault();
        move.focus();
      }
    }
  }
  /** A key inside an open menu. */
  menuKey(event, open) {
    const items = enabledItems(open.menu);
    const current = items.indexOf(this.document.activeElement);
    const focusAt = (index) => items[(index + items.length) % items.length]?.focus();
    switch (event.key) {
      case "ArrowDown":
        event.preventDefault();
        focusAt(current + 1);
        return;
      case "ArrowUp":
        event.preventDefault();
        focusAt(current < 0 ? -1 : current - 1);
        return;
      case "Home":
        event.preventDefault();
        focusAt(0);
        return;
      case "End":
        event.preventDefault();
        focusAt(-1);
        return;
      case "Enter":
      case " ": {
        event.preventDefault();
        const item = this.document.activeElement?.closest(ITEM);
        if (item !== null && item !== void 0 && open.menu.contains(item)) {
          this.choose(item);
        }
        return;
      }
      case "Escape":
        event.preventDefault();
        event.stopPropagation();
        this.closeMenu("button");
        return;
      case "Tab":
        this.closeMenu("none");
        return;
      case "ArrowLeft":
      case "ArrowRight": {
        const bar = this.barOf(open.owner);
        if (bar === null) {
          return;
        }
        event.preventDefault();
        const buttons = this.barButtons(bar);
        const index = buttons.indexOf(open.owner);
        const next = buttons[(index + (event.key === "ArrowRight" ? 1 : -1) + buttons.length) % buttons.length];
        if (next !== void 0) {
          this.openMenu(next, "first");
        }
        return;
      }
    }
    if (event.key.length === 1 && !event.ctrlKey && !event.metaKey && !event.altKey) {
      const letter = event.key.toLowerCase();
      const start = current + 1;
      for (let offset = 0; offset < items.length; offset++) {
        const item = items[(start + offset) % items.length];
        if (item?.textContent?.trim().toLowerCase().startsWith(letter)) {
          event.preventDefault();
          item.focus();
          return;
        }
      }
    }
  }
};

// src/files.ts
var FILE_CALLS = {
  chooseFiles: ["int", "string", "bool"],
  readFile: ["int", "int", "int", "int"],
  releaseFile: ["int"],
  saveFile: ["int", "string", "string"],
  writeFile: ["int", "int", "int", "bytes"],
  finishFile: ["int", "int"],
  cancelFile: ["int"]
};
var MAX_READ = 512 * 1024;
var PageFiles = class {
  root;
  opened = /* @__PURE__ */ new Map();
  nextFile = 1;
  saves = /* @__PURE__ */ new Map();
  options;
  /** How many answers each read still has coming: a read Swift asked for again has two. */
  reads = /* @__PURE__ */ new Map();
  constructor(root2, options = {}) {
    this.root = root2;
    this.options = options;
    if (options.host !== void 0) {
      options.host.answer = (answer) => this.answer(answer);
    }
  }
  /** Runs a file call whose arguments the renderer has checked. */
  call(method, args) {
    if (method === "readFile") {
      const id = args[0];
      this.reads.set(id, (this.reads.get(id) ?? 0) + 1);
    }
    const host = this.options.host;
    if (host !== void 0) {
      host.call(
        method,
        args.map((arg) => arg instanceof Uint8Array ? base64(arg) : arg)
      );
      return;
    }
    switch (method) {
      case "chooseFiles":
        this.choose(args[0], args[1], args[2]);
        return;
      case "readFile":
        void this.read(args[0], args[1], args[2], args[3]);
        return;
      case "releaseFile":
        this.opened.delete(args[0]);
        return;
      case "saveFile":
        void this.save(args[0], args[1], args[2]);
        return;
      case "writeFile":
        void this.write(args[0], args[1], args[2], args[3]);
        return;
      case "finishFile":
        void this.finish(args[0], args[1]);
        return;
      case "cancelFile":
        void this.cancel(args[0]);
        return;
    }
  }
  /** Answers a call: a read the way the options say, and the rest as a `sparfile` event on the root. */
  answer(answer) {
    const id = answer["id"];
    const reads = typeof id === "number" ? this.reads.get(id) : void 0;
    if (typeof id === "number" && reads !== void 0) {
      if (reads > 1) {
        this.reads.set(id, reads - 1);
      } else {
        this.reads.delete(id);
      }
      if (this.options.answerRead !== void 0) {
        this.options.answerRead(JSON.stringify(answer));
        return;
      }
    }
    const event = new (this.root.ownerDocument.defaultView?.CustomEvent ?? CustomEvent)("sparfile", {
      detail: JSON.stringify(answer)
    });
    this.root.dispatchEvent(event);
  }
  /** Asks the user for files with a file input, which answers with what they chose, or none. */
  choose(id, types, multiple) {
    const document2 = this.root.ownerDocument;
    const input = document2.createElement("input");
    input.type = "file";
    input.multiple = multiple;
    const extensions = types.split(",").filter((type) => type !== "");
    if (extensions.length > 0) {
      input.accept = extensions.map((type) => `.${type}`).join(",");
    }
    let answered = false;
    const answer = (files) => {
      if (answered) {
        return;
      }
      answered = true;
      input.remove();
      this.answer({
        id,
        files: files.map((file) => {
          const handle = this.nextFile++;
          this.opened.set(handle, file);
          return { file: handle, name: file.name, size: file.size };
        })
      });
    };
    input.addEventListener("change", () => answer([...input.files ?? []]));
    input.addEventListener("cancel", () => answer([]));
    input.hidden = true;
    document2.body.append(input);
    input.click();
  }
  /** Reads a slice of an opened file, and answers with its bytes as base64. */
  async read(id, handle, offset, length) {
    const file = this.opened.get(handle);
    if (file === void 0) {
      this.answer({ id, error: "the file isn't open" });
      return;
    }
    try {
      const end = Math.min(file.size, offset + Math.min(length, MAX_READ));
      const bytes = new Uint8Array(await file.slice(offset, Math.max(offset, end)).arrayBuffer());
      this.answer({ id, bytes: base64(bytes) });
    } catch (error) {
      this.answer({ id, error: `${file.name} can't be read: ${String(error)}` });
    }
  }
  /**
   * Asks where to save: the browser's save picker, written as chunks come, where there is one; a
   * download at the end otherwise, which needs no answer from the user now.
   */
  async save(id, suggestedName, types) {
    const picker = this.root.ownerDocument.defaultView?.showSaveFilePicker;
    if (picker === void 0) {
      this.saves.set(id, { kind: "download", name: suggestedName || "download", chunks: [], written: 0 });
      this.answer({ id, name: suggestedName || "download" });
      return;
    }
    const extensions = types.split(",").filter((type) => type !== "");
    try {
      const handle = await picker({
        suggestedName,
        ...extensions.length === 0 ? {} : { types: [{ accept: { "application/octet-stream": extensions.map((type) => `.${type}`) } }] }
      });
      this.saves.set(id, { kind: "stream", writable: await handle.createWritable(), written: 0 });
      this.answer({ id, name: handle.name });
    } catch {
      this.answer({ id });
    }
  }
  /** Writes a chunk at `offset`: one that came before is taken once, and one out of order fails. */
  async write(id, save, offset, bytes) {
    const destination = this.saves.get(save);
    if (destination === void 0) {
      this.answer({ id, error: "the file isn't being saved" });
      return;
    }
    if (offset + bytes.length <= destination.written) {
      this.answer({ id });
      return;
    }
    if (offset !== destination.written) {
      this.answer({ id, error: `the file can't be written: a chunk at ${offset} came, at ${destination.written} was next` });
      return;
    }
    destination.written += bytes.length;
    try {
      if (destination.kind === "stream") {
        await destination.writable.write(bytes);
      } else {
        destination.chunks.push(bytes);
      }
      this.answer({ id });
    } catch (error) {
      this.answer({ id, error: `the file can't be written: ${String(error)}` });
    }
  }
  async finish(id, save) {
    const destination = this.saves.get(save);
    this.saves.delete(save);
    if (destination === void 0) {
      this.answer({ id, error: "the file isn't being saved" });
      return;
    }
    try {
      if (destination.kind === "stream") {
        await destination.writable.close();
      } else {
        download(this.root.ownerDocument, destination.name, destination.chunks);
      }
      this.answer({ id });
    } catch (error) {
      this.answer({ id, error: `the file can't be saved: ${String(error)}` });
    }
  }
  async cancel(save) {
    const destination = this.saves.get(save);
    this.saves.delete(save);
    if (destination?.kind === "stream") {
      await destination.writable.abort().catch(() => {
      });
    }
  }
};
function download(document2, name, chunks) {
  const window = document2.defaultView;
  if (window === null) {
    return;
  }
  const url = window.URL.createObjectURL(new window.Blob(chunks));
  const link = document2.createElement("a");
  link.href = url;
  link.download = name;
  link.hidden = true;
  document2.body.append(link);
  link.click();
  link.remove();
  window.setTimeout(() => window.URL.revokeObjectURL(url), 6e4);
}
function base64(bytes) {
  let binary = "";
  for (let index = 0; index < bytes.length; index += 32768) {
    binary += String.fromCharCode(...bytes.subarray(index, index + 32768));
  }
  return btoa(binary);
}

// src/motion.ts
function springTiming(duration, bounce) {
  if (!(duration > 0)) {
    return { duration: 0, easing: "linear" };
  }
  const stiffness = (2 * Math.PI / duration) ** 2;
  const damping = bounce >= 0 ? 4 * Math.PI * (1 - bounce) / duration : 4 * Math.PI / (duration * (1 + bounce));
  const step = 1 / 600;
  let position = 0;
  let velocity = 0;
  const samples = [0];
  let settled = 0;
  for (let time = step; time < duration * 5; time += step) {
    const acceleration = stiffness * (1 - position) - damping * velocity;
    velocity += acceleration * step;
    position += velocity * step;
    samples.push(position);
    if (Math.abs(1 - position) < 1e-3 && Math.abs(velocity) < 0.01) {
      settled += 1;
      if (settled > 6) {
        break;
      }
    } else {
      settled = 0;
    }
  }
  samples[samples.length - 1] = 1;
  const seconds2 = (samples.length - 1) * step;
  const points = Math.max(8, Math.min(80, Math.round(seconds2 * 60)));
  const values = [];
  for (let index = 0; index <= points; index++) {
    const sample = samples[Math.round(index / points * (samples.length - 1))] ?? 1;
    values.push(String(Math.round(sample * 1e4) / 1e4));
  }
  return { duration: Math.round(seconds2 * 1e3), easing: `linear(${values.join(", ")})` };
}
function relativeChange(before, after, parentBefore, parentAfter) {
  const carriedX = parentBefore && parentAfter ? parentAfter.x - parentBefore.x : 0;
  const carriedY = parentBefore && parentAfter ? parentAfter.y - parentBefore.y : 0;
  return {
    dx: before.x - (after.x - carriedX),
    dy: before.y - (after.y - carriedY),
    width: before.width,
    height: before.height
  };
}
function transitionEffects(attribute, entering) {
  if (attribute === null || attribute.trim() === "") {
    return ["opacity"];
  }
  const effects = [];
  for (const token of attribute.trim().split(/\s+/)) {
    if (token.startsWith("in:")) {
      if (entering) effects.push(token.slice(3));
    } else if (token.startsWith("out:")) {
      if (!entering) effects.push(token.slice(4));
    } else {
      effects.push(token);
    }
  }
  return effects;
}
function hiddenKeyframe(effects, rightToLeft) {
  const transforms = [];
  let opacity;
  for (const effect of effects) {
    switch (effect) {
      case "opacity":
        opacity = 0;
        break;
      case "scale":
        transforms.push("scale(0.85)");
        opacity = 0;
        break;
      case "move-top":
        transforms.push("translateY(-100%)");
        break;
      case "move-bottom":
        transforms.push("translateY(100%)");
        break;
      case "move-leading":
        transforms.push(`translateX(${rightToLeft ? "" : "-"}100%)`);
        break;
      case "move-trailing":
        transforms.push(`translateX(${rightToLeft ? "-" : ""}100%)`);
        break;
      default:
        break;
    }
  }
  if (transforms.length === 0 && opacity === void 0) {
    return null;
  }
  const frame = {};
  if (transforms.length > 0) {
    frame["transform"] = transforms.join(" ");
  }
  if (opacity !== void 0) {
    frame["opacity"] = opacity;
  }
  return frame;
}
var MEASURE_LIMIT = 2e3;
var OUT_OF_FLOW = ["position", "left", "top", "width", "height", "margin", "pointer-events", "z-index"];
var Motion = class {
  host;
  window;
  /** The open segment's timing, or `null` outside one. */
  current = null;
  /** Elements measured this frame, before the segments' changes. */
  measured = /* @__PURE__ */ new Map();
  /** Elements that enter this frame, with their timing. */
  entering = /* @__PURE__ */ new Map();
  /** Elements created this frame: a child inserted into one enters with it, not on its own. */
  created = /* @__PURE__ */ new Set();
  leaving = /* @__PURE__ */ new Map();
  /** Leaving elements that come back this frame. */
  returning = /* @__PURE__ */ new Map();
  /** Elements the page reports left, sent together. */
  leftQueue = [];
  /** Every animation of ours that hasn't ended. */
  running = /* @__PURE__ */ new Set();
  /** Our running move and resize animations, by element, so a new one replaces them. */
  moves = /* @__PURE__ */ new WeakMap();
  document;
  /** Finishes every animation when the page is hidden. */
  visibilityListener = () => {
    if (this.document.visibilityState === "hidden") {
      this.finishAll();
    }
  };
  constructor(host, root2) {
    this.host = host;
    this.document = root2.ownerDocument;
    this.window = root2.ownerDocument.defaultView ?? null;
    this.document.addEventListener?.("visibilitychange", this.visibilityListener);
  }
  /** Stops listening; the session is over. */
  close() {
    this.document.removeEventListener?.("visibilitychange", this.visibilityListener);
  }
  /**
   * Whether changes animate: the page can animate, the user hasn't asked for less motion, and
   * the page is showing. A hidden page's animation clock stands still, so an exit there would
   * never end, and nobody would see it anyway.
   */
  get animates() {
    const window = this.window;
    if (!window || typeof window.Element?.prototype?.animate !== "function") {
      return false;
    }
    if (this.document.visibilityState === "hidden") {
      return false;
    }
    return !window.matchMedia?.("(prefers-reduced-motion: reduce)").matches;
  }
  /** Ends every animation of ours at once, so leaving elements are reported left. */
  finishAll() {
    for (const animation of [...this.running]) {
      animation.finish();
    }
  }
  /** Plays keyframes on an element, keeping the animation until it ends. */
  play(element, keyframes, options) {
    const animation = element.animate(keyframes, options);
    this.running.add(animation);
    const done = () => this.running.delete(animation);
    animation.addEventListener("finish", done);
    animation.addEventListener("cancel", done);
    return animation;
  }
  /** `create`: notes an element made this frame. */
  noteCreated(element) {
    this.created.add(element);
  }
  /**
   * `animate`: opens a segment over `scope`, whose Swift-made elements are `elements`, or ends
   * the open one when `scope` is `null`.
   */
  segment(scope, elements, spring) {
    if (scope === null || !this.animates) {
      this.current = null;
      return;
    }
    const timing = this.timing(spring, scope);
    this.current = timing;
    const list = elements();
    if (list.length > MEASURE_LIMIT) {
      return;
    }
    for (const { element, parent } of list) {
      if (!this.measured.has(element) && !this.created.has(element)) {
        this.measured.set(element, { box: boxOf(element), timing, parent });
      }
    }
  }
  /** `insert`: an element made this frame enters; a leaving one comes back. */
  inserted(element, parent) {
    if (this.leaving.has(element)) {
      this.returning.set(element, this.current);
      return;
    }
    if (this.current !== null && this.created.has(element) && !this.created.has(parent)) {
      this.entering.set(element, this.current);
    }
  }
  /** `leave`: the element starts leaving, in the open segment's spring or the tokens'. */
  leave(element, node) {
    if (this.leaving.has(element)) {
      this.returning.delete(element);
      return;
    }
    const measured = this.measured.get(element);
    const record2 = {
      node,
      box: this.animates ? measured?.box ?? boxOf(element) : null,
      saved: null,
      animation: null,
      started: false
    };
    this.leaving.set(element, record2);
    this.returning.delete(element);
    if (this.current !== null) {
      this.exitTiming.set(element, this.current);
    }
    element.setAttribute("inert", "");
    element.setAttribute("aria-hidden", "true");
    if (!this.animates) {
      element.style?.setProperty("display", "none");
      this.queueLeft(node);
    }
  }
  /** `remove` or a removed ancestor: the element is gone. */
  forget(element) {
    const record2 = this.leaving.get(element);
    if (record2) {
      record2.animation?.cancel();
      this.leaving.delete(element);
    }
    this.returning.delete(element);
    this.entering.delete(element);
  }
  /** The frame's ops are applied: animate what the segments changed. */
  finishFrame() {
    this.current = null;
    try {
      this.settle();
    } finally {
      this.measured.clear();
      this.entering.clear();
      this.created.clear();
      this.returning.clear();
    }
  }
  settle() {
    for (const [element, timing] of this.returning) {
      this.comeBack(element, timing);
    }
    const starting = [...this.leaving].filter(([, record2]) => !record2.started);
    if (this.measured.size === 0 && this.entering.size === 0 && starting.length === 0) {
      return;
    }
    for (const [element, record2] of starting) {
      this.takeOutOfFlow(element, record2);
    }
    for (const element of this.measured.keys()) {
      this.moves.get(element)?.cancel();
    }
    const after = /* @__PURE__ */ new Map();
    for (const element of this.measured.keys()) {
      if (element.isConnected && !this.leaving.has(element)) {
        after.set(element, boxOf(element));
      }
    }
    for (const [element, { box, timing, parent }] of this.measured) {
      const now = after.get(element);
      if (now) {
        this.flip(element, box, now, parent ? this.measured.get(parent)?.box : void 0, parent ? after.get(parent) : void 0, timing);
      }
    }
    for (const [element, timing] of this.entering) {
      if (element.isConnected) {
        this.enter(element, timing);
      }
    }
    for (const [element, record2] of starting) {
      this.exit(element, record2);
    }
  }
  flip(element, before, after, parentBefore, parentAfter, timing) {
    if (timing.duration === 0 || isEmpty(before) || isEmpty(after)) {
      return;
    }
    const change = relativeChange(before, after, parentBefore, parentAfter);
    const moved = Math.abs(change.dx) >= 0.5 || Math.abs(change.dy) >= 0.5;
    const resized = Math.abs(before.width - after.width) >= 0.5 || Math.abs(before.height - after.height) >= 0.5;
    if (!moved && !resized) {
      return;
    }
    const from = {};
    const to = {};
    if (moved) {
      from["transform"] = `translate(${round(change.dx)}px, ${round(change.dy)}px)`;
      to["transform"] = "translate(0px, 0px)";
      from["composite"] = "add";
      to["composite"] = "add";
    }
    if (resized) {
      const style = this.window?.getComputedStyle(element);
      const inset = style?.boxSizing === "border-box" ? { x: 0, y: 0 } : edges(style);
      from["width"] = `${round(before.width - inset.x)}px`;
      from["height"] = `${round(before.height - inset.y)}px`;
      to["width"] = `${round(after.width - inset.x)}px`;
      to["height"] = `${round(after.height - inset.y)}px`;
      from["overflow"] = "clip";
      to["overflow"] = "clip";
    }
    const animation = this.play(element, [from, to], { duration: timing.duration, easing: timing.easing });
    this.moves.set(element, animation);
    animation.addEventListener("finish", () => {
      if (this.moves.get(element) === animation) {
        this.moves.delete(element);
      }
    });
  }
  enter(element, timing) {
    const hidden = hiddenKeyframe(transitionEffects(element.getAttribute("data-spar-transition"), true), this.isRightToLeft(element));
    if (hidden === null || timing.duration === 0) {
      return;
    }
    this.play(element, [hidden, {}], {
      duration: timing.duration,
      easing: timing.easing
    });
  }
  takeOutOfFlow(element, record2) {
    const html = element;
    if (record2.box === null || !html.style) {
      return;
    }
    record2.saved = new Map(OUT_OF_FLOW.map((name) => [name, html.style.getPropertyValue(name)]));
    html.style.setProperty("position", "absolute");
    html.style.setProperty("margin", "0");
    html.style.setProperty("pointer-events", "none");
    html.style.setProperty("width", `${record2.box.width}px`);
    html.style.setProperty("height", `${record2.box.height}px`);
    const container = html.offsetParent ?? element.ownerDocument.documentElement;
    const origin = boxOf(container);
    const left = record2.box.x - origin.x - container.clientLeft + container.scrollLeft;
    const top = record2.box.y - origin.y - container.clientTop + container.scrollTop;
    html.style.setProperty("left", `${round(left)}px`);
    html.style.setProperty("top", `${round(top)}px`);
  }
  exit(element, record2) {
    record2.started = true;
    if (record2.box === null) {
      return;
    }
    const timing = this.timing({ duration: null, bounce: null }, element, this.exitTiming.get(element));
    const hidden = hiddenKeyframe(transitionEffects(element.getAttribute("data-spar-transition"), false), this.isRightToLeft(element));
    if (hidden === null || timing.duration === 0) {
      this.queueLeft(record2.node);
      return;
    }
    const animation = this.play(element, [{}, hidden], { duration: timing.duration, easing: timing.easing, fill: "forwards" });
    record2.animation = animation;
    animation.finished.then(
      () => {
        if (this.leaving.get(element) === record2 && animation.playbackRate > 0) {
          this.queueLeft(record2.node);
        }
      },
      // Cancelled: it came back, or it was removed.
      () => {
      }
    );
  }
  /** The timing each leaving element was given by the segment it left in. */
  exitTiming = /* @__PURE__ */ new WeakMap();
  comeBack(element, timing) {
    const record2 = this.leaving.get(element);
    if (!record2) {
      return;
    }
    this.leaving.delete(element);
    element.removeAttribute("inert");
    element.removeAttribute("aria-hidden");
    const html = element;
    html.style?.removeProperty("display");
    const box = record2.started && record2.box ? boxOf(element) : record2.box;
    if (record2.saved) {
      for (const [name, value] of record2.saved) {
        if (value === "") {
          html.style.removeProperty(name);
        } else {
          html.style.setProperty(name, value);
        }
      }
    }
    const animation = record2.animation;
    if (animation && timing !== null) {
      animation.updatePlaybackRate(-1);
      animation.addEventListener("finish", () => animation.cancel(), { once: true });
    } else {
      animation?.cancel();
    }
    if (box && timing !== null && !this.measured.has(element)) {
      this.measured.set(element, { box, timing, parent: element.parentElement });
    }
  }
  queueLeft(node) {
    if (this.leftQueue.length === 0) {
      queueMicrotask(() => {
        const nodes = this.leftQueue;
        this.leftQueue = [];
        if (nodes.length > 0) {
          this.host.send(JSON.stringify({ t: "left", nodes }));
        }
      });
    }
    this.leftQueue.push(node);
  }
  timing(spring, element, fallback) {
    if (spring.duration === null && spring.bounce === null && fallback) {
      return fallback;
    }
    const style = this.window?.getComputedStyle(element.ownerDocument.documentElement);
    const duration = spring.duration ?? seconds(style?.getPropertyValue("--spar-motion-spring-duration"), 0.4);
    const bounce = spring.bounce ?? (Number.parseFloat(style?.getPropertyValue("--spar-motion-spring-bounce") ?? "") || 0);
    return springTiming(duration, bounce);
  }
  isRightToLeft(element) {
    return this.window?.getComputedStyle(element).direction === "rtl";
  }
};
function boxOf(element) {
  const rect = element.getBoundingClientRect?.();
  return rect ? { x: rect.left, y: rect.top, width: rect.width, height: rect.height } : { x: 0, y: 0, width: 0, height: 0 };
}
function isEmpty(box) {
  return box.width === 0 && box.height === 0;
}
function edges(style) {
  if (!style) {
    return { x: 0, y: 0 };
  }
  const px = (name) => Number.parseFloat(style.getPropertyValue(name)) || 0;
  return {
    x: px("padding-left") + px("padding-right") + px("border-left-width") + px("border-right-width"),
    y: px("padding-top") + px("padding-bottom") + px("border-top-width") + px("border-bottom-width")
  };
}
function seconds(token, fallback) {
  const text = token?.trim() ?? "";
  const value = Number.parseFloat(text);
  if (!Number.isFinite(value)) {
    return fallback;
  }
  return text.endsWith("ms") ? value / 1e3 : value;
}
function round(value) {
  return Math.round(value * 100) / 100;
}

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
var FILE_METHODS = new Set(Object.keys(FILE_CALLS));
var EMIT_METHOD = "emitEvent";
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
  /** Set for an extension instance's session. */
  embedding;
  /** Records the last click, for `showModal`. */
  clickListener;
  /** Hears about extension slots, in an app's session. */
  slots;
  /** Each element that has been a slot, by node id, and those a frame changed. */
  slotNodes = /* @__PURE__ */ new Map();
  changedSlots = /* @__PURE__ */ new Set();
  /** The attributes and styles frames set on the root, removed when the session closes. */
  rootAttributes = /* @__PURE__ */ new Set();
  rootStyles = /* @__PURE__ */ new Set();
  /** Animated segments, entering and leaving elements. */
  motion;
  /** The menus in this session's root, which the renderer opens and moves through itself. */
  menus;
  /** The files the app opens and saves through the page, made when it first asks. */
  files;
  fileOptions;
  constructor(root2, send, registry, embedding, slots, files) {
    this.document = root2.ownerDocument;
    this.fileOptions = files;
    this.send = send;
    this.registry = registry;
    this.embedding = embedding;
    this.slots = embedding === void 0 ? slots : void 0;
    this.nodes.set(ROOT_NODE, record(root2, ROOT_KIND));
    this.motion = new Motion({ send }, root2);
    this.menus = new Menus(root2, embedding === void 0);
    this.clickListener = (event) => {
      const target = event.target;
      this.lastClicked = target?.closest?.(FOCUSABLE) ?? target;
    };
    this.document.addEventListener("click", this.clickListener, true);
  }
  /** Whether this session renders an extension instance rather than an app. */
  get isEmbedded() {
    return this.embedding !== void 0;
  }
  /**
   * Ends the session: removes everything it rendered and every listener it added, so nothing
   * of it is left on the page.
   */
  close() {
    const root2 = this.nodes.get(ROOT_NODE);
    if (root2 === void 0) {
      return;
    }
    for (const child of root2.children) {
      this.nodes.get(child)?.dom.remove();
    }
    this.forget(ROOT_NODE);
    const element = root2.dom;
    for (const name of this.rootAttributes) {
      element.removeAttribute(name);
    }
    for (const name of this.rootStyles) {
      element.style.removeProperty(name);
    }
    if (this.rootStyles.size > 0 && element.getAttribute("style") === "") {
      element.removeAttribute("style");
    }
    this.document.removeEventListener("click", this.clickListener, true);
    this.motion.close();
    this.menus.close();
    this.resizeObserver?.disconnect();
    this.resizeObserver = null;
    this.overlay?.remove();
    this.overlay = null;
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
    this.motion.finishFrame();
    this.reportSlots();
    return failures;
  }
  /** Tells the slot observer how each slot the frame changed stands now. */
  reportSlots() {
    if (this.changedSlots.size === 0) {
      return;
    }
    const states = [];
    for (const element of this.changedSlots) {
      const id = this.slotNodes.get(element);
      const exists = id !== void 0 && this.nodes.get(id)?.dom === element;
      const name = exists ? element.getAttribute("data-spar-extension") : null;
      states.push({ element, name, input: name === null ? null : element.getAttribute("data-spar-input") });
      if (name === null) {
        this.slotNodes.delete(element);
      }
    }
    this.changedSlots.clear();
    this.slots?.update(states);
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
          this.motion.noteCreated(element);
          this.loadPlugin(plugin[1] ?? "", pluginTag(kind));
          return;
        }
        const dom = kind === "svg" ? this.document.createElementNS(SVG_NAMESPACE, "svg") : kind.startsWith("svg:") ? this.document.createElementNS(SVG_NAMESPACE, kind.slice(4)) : this.document.createElement(kind);
        this.nodes.set(op.node, record(dom, kind));
        this.usedIDs.add(op.node);
        this.motion.noteCreated(dom);
        return;
      }
      case "createText":
        this.nodes.set(op.node, record(this.document.createTextNode(this.string(op.text)), TEXT_KIND));
        this.usedIDs.add(op.node);
        return;
      case "setText":
        this.node(op.node).dom.data = this.string(op.text);
        return;
      case "setProp": {
        const key = this.string(op.key);
        const element = this.element(op.node);
        if (this.slots !== void 0 && (key === "data-spar-extension" || key === "data-spar-input")) {
          this.slotNodes.set(element, op.node);
          this.changedSlots.add(element);
        }
        return this.setProp(element, key, this.jsValue(op.value), offset);
      }
      case "setStyle": {
        const style = this.element(op.node).style;
        const key = this.string(op.key);
        if (op.node === ROOT_NODE) {
          this.rootStyles.add(key);
        }
        const value = this.jsValue(op.value);
        if (value === null) {
          style.removeProperty(key);
        } else {
          style.setProperty(key, String(value));
        }
        return;
      }
      case "setClass":
        if (op.node === ROOT_NODE) {
          this.rootAttributes.add("class");
        }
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
        if (child.kind !== TEXT_KIND) {
          this.motion.inserted(child.dom, parent.dom);
        }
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
        if (op.node === ROOT_NODE && kind === "popstate" && !this.isEmbedded) {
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
          const target = this.isEmbedded ? element : this.document;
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
        if (FILE_METHODS.has(this.string(op.method))) {
          this.files ??= new PageFiles(element, this.fileOptions);
          this.files.call(this.string(op.method), args);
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
          case EMIT_METHOD:
            this.embedding?.emit(args[0]);
            return;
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
      case "animate": {
        const scope = op.scope === 0 ? null : this.element(op.scope);
        this.motion.segment(scope, () => this.elementsIn(op.scope), {
          duration: this.number(op.duration),
          bounce: this.number(op.bounce)
        });
        return;
      }
      case "leave":
        this.motion.leave(this.element(op.node), op.node);
        return;
    }
  }
  /** The Swift-made elements in a node's subtree, the node first, each with its parent. */
  elementsIn(id) {
    const found = [];
    const visit = (node, parent) => {
      const record2 = this.nodes.get(node);
      if (!record2 || record2.kind === TEXT_KIND) {
        return;
      }
      const element = record2.dom;
      found.push({ element, parent });
      for (const child of record2.children) {
        visit(child, element);
      }
    };
    visit(id, null);
    return found;
  }
  number(value) {
    return value.type === "int" || value.type === "float" ? value.value : null;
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
    if (element === this.nodes.get(ROOT_NODE)?.dom) {
      this.rootAttributes.add(key);
    }
    if (value === null || value === false) {
      element.removeAttribute(key);
    } else {
      element.setAttribute(key, value === true ? "" : String(value));
    }
    if (element !== this.nodes.get(ROOT_NODE)?.dom || this.isEmbedded) {
      return;
    }
    if (key === "data-spar-title" && typeof value === "string") {
      this.document.title = value;
    }
    if (key === "data-spar-overlay") {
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
      case "bytes":
        return value.bytes;
    }
  }
  forget(id) {
    const node = this.nodes.get(id);
    if (!node) {
      return;
    }
    this.nodes.delete(id);
    if (node.kind !== TEXT_KIND) {
      this.motion.forget(node.dom);
    }
    if (this.slotNodes.has(node.dom)) {
      this.changedSlots.add(node.dom);
    }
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
        if (op.value.type === "bytes") {
          throw new ProtocolError("invalidValue", offset, "a property value cannot be bytes");
        }
        this.checkProp(this.string(op.key, offset), this.value(op.value, offset), offset);
        return;
      case "setStyle": {
        this.element(op.node, offset);
        this.string(op.key, offset);
        if (op.value.type === "bool" || op.value.type === "bytes") {
          throw new ProtocolError("invalidValue", offset, `a style value cannot be a ${op.value.type}`);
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
        if (method === EMIT_METHOD) {
          if (!this.session.isEmbedded) {
            throw new ProtocolError("unknownMethod", offset, `${method} is only for an extension instance's root`);
          }
          if (op.node !== ROOT_NODE) {
            throw new ProtocolError("wrongNodeType", offset, `${method} on node ${op.node}`);
          }
          const [event] = op.args;
          if (op.args.length !== 1 || event?.type !== "string" || !isJSON(this.string(event.sid, offset))) {
            throw new ProtocolError("invalidValue", offset, `${method} takes the event's JSON text`);
          }
          return;
        }
        if (FILE_METHODS.has(method)) {
          if (op.node !== ROOT_NODE) {
            throw new ProtocolError("wrongNodeType", offset, `${method} on node ${op.node}`);
          }
          if (this.session.isEmbedded) {
            throw new ProtocolError("unknownMethod", offset, `${method} isn't available to an extension instance`);
          }
          const types = FILE_CALLS[method] ?? [];
          if (op.args.length !== types.length || op.args.some((arg, index) => arg.type !== types[index])) {
            throw new ProtocolError("invalidValue", offset, `${method} takes ${types.join(", ")}`);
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
        if (ROOT_METHODS.has(method) && this.session.isEmbedded) {
          throw new ProtocolError("unknownMethod", offset, `${method} isn't available to an extension instance`);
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
      case "animate": {
        if (op.scope !== 0) {
          this.element(op.scope, offset);
        }
        const duration = this.value(op.duration, offset);
        const bounce = this.value(op.bounce, offset);
        const valid = duration === null && bounce === null || typeof duration === "number" && Number.isFinite(duration) && duration >= 0 && typeof bounce === "number" && Number.isFinite(bounce);
        if (!valid) {
          throw new ProtocolError("invalidValue", offset, "animate takes a duration of at least 0 and a bounce, or neither");
        }
        return;
      }
      case "leave":
        this.element(op.node, offset);
        if (op.node === ROOT_NODE) {
          throw new ProtocolError("invalidInsert", offset, "the root cannot leave");
        }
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
      case "bytes":
        return value.bytes;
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
function isJSON(text) {
  try {
    JSON.parse(text);
    return true;
  } catch {
    return false;
  }
}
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
  const version = view.getUint8(2);
  if (version < FrameHeader.oldestVersion || version > FrameHeader.protocolVersion) {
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
      case Opcode.animate:
        return { op: "animate", scope: this.varint(), duration: this.value(), bounce: this.value() };
      case Opcode.leave:
        return { op: "leave", node: this.varint() };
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
      case 6: {
        const length = this.varint();
        if (length > this.end - this.offset) {
          throw new ProtocolError("truncated", this.end);
        }
        const bytes = this.bytes.slice(this.offset, this.offset + length);
        this.offset += length;
        return { type: "bytes", bytes };
      }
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
  instance;
  ended = false;
  constructor(options) {
    this.send = options.send;
    this.registry = options.registry ?? new PluginRegistry(options.plugins);
    this.root = options.root;
    this.instance = options.instance;
    options.root.classList.add("spar-root");
    const embedding = options.instance === void 0 ? void 0 : { emit: options.instance.emit };
    this.session = new Session(options.root, options.send, this.registry, embedding, options.slots, options.files);
  }
  /** Sends the `hello` message Swift waits for before sending patches. */
  start() {
    const hello = {
      t: "hello",
      protocol: [FrameHeader.oldestVersion, FrameHeader.protocolVersion],
      plugins: this.registry.namespaces,
      platform: platformOf(this.root.ownerDocument.defaultView)
    };
    if (this.instance === void 0) {
      hello["location"] = this.root.ownerDocument.defaultView?.location.hash ?? "";
    } else {
      hello["instance"] = this.instance.id;
      hello["element"] = this.instance.element;
    }
    this.send(JSON.stringify(hello));
  }
  /** Sends an extension instance a new input, the JSON text of its value. */
  sendInput(json) {
    if (this.instance !== void 0 && !this.ended) {
      this.send(JSON.stringify({ t: "input", value: json }));
    }
  }
  /**
   * Ends an extension instance's session: tells Swift, and removes everything the session
   * rendered and every listener it added. Later frames are ignored.
   */
  end() {
    if (this.instance === void 0 || this.ended) {
      return;
    }
    this.ended = true;
    this.send(JSON.stringify({ t: "end" }));
    this.session.close();
    this.root.classList.remove("spar-root");
    if (this.root.getAttribute("class") === "") {
      this.root.removeAttribute("class");
    }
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
    if (this.ended) {
      return [];
    }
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
function platformOf(window) {
  const navigator = window?.navigator;
  const name = navigator?.userAgentData?.platform || navigator?.platform || "";
  if (name === "") {
    return "apple";
  }
  return /mac|iphone|ipad|ipod|ios/i.test(name) ? "apple" : "other";
}

// src/extensions.ts
var LoadedExtension = class {
  info;
  deliver;
  onOpen;
  sessions = /* @__PURE__ */ new Map();
  memory;
  /** Why the extension stopped, once it has crashed. */
  crashed;
  /** Called once, if the extension crashes, with the reason. */
  onCrash = () => {
  };
  /**
   * @param deliver Sends an instance's message to the extension.
   * @param onOpen Called as each instance's session opens, after its `hello`.
   */
  constructor(info, deliver, onOpen = () => {
  }) {
    this.info = info;
    this.deliver = deliver;
    this.onOpen = onOpen;
  }
  /** @internal */
  attach(memory) {
    this.memory = memory;
  }
  /** Applies a frame Swift handed over for an instance, in place in Wasm memory. */
  receive(instance, pointer, length) {
    if (this.memory !== void 0) {
      this.receiveFrame(instance, new Uint8Array(this.memory.buffer, pointer, length));
    }
  }
  /** Applies a frame for an instance. */
  receiveFrame(instance, frame) {
    const session = this.sessions.get(instance);
    if (session === void 0) {
      return;
    }
    session.renderer.receive(frame);
    session.onFrame();
  }
  /** Marks the extension crashed, failing every slot that shows it; only the first reason counts. */
  crash(reason) {
    if (this.crashed === void 0) {
      this.crashed = reason;
      this.onCrash(reason);
    }
  }
  /**
   * Opens a session for an instance: a renderer rooted at `root`, whose messages go to the
   * extension. `onFrame` is called after each frame the instance applies.
   */
  open(id, element, root2, emit, onFrame) {
    const renderer = new Renderer({
      root: root2,
      send: (message) => this.send(id, message),
      instance: { id, element, emit }
    });
    this.sessions.set(id, { renderer, onFrame });
    renderer.start();
    this.onOpen(id);
    return renderer;
  }
  /** Ends an instance's session. */
  close(id, renderer) {
    renderer.end();
    this.sessions.delete(id);
  }
  send(instance, message) {
    if (this.crashed !== void 0) {
      return;
    }
    try {
      this.deliver(instance, message);
    } catch (error) {
      this.crash(`extension ${JSON.stringify(this.info.id)} crashed: ${error instanceof Error ? error.message : String(error)}`);
    }
  }
};
var ExtensionError = class extends Error {
  name = "ExtensionError";
};
function checkInfo(id, info, what) {
  const name = JSON.stringify(id);
  if (info.id !== id) {
    throw new ExtensionError(`extension ${name}'s ${what} is extension ${JSON.stringify(info.id)}`);
  }
  const [low, high] = info.protocol;
  const [oldest, newest] = [FrameHeader.oldestVersion, FrameHeader.protocolVersion];
  if (high < oldest || low > newest) {
    throw new ExtensionError(
      `extension ${name} speaks protocol ${low}...${high}, but this app speaks ${oldest}...${newest}`
    );
  }
}
function parseInfo(text) {
  const value = JSON.parse(text);
  return {
    id: typeof value.id === "string" ? value.id : "",
    protocol: Array.isArray(value.protocol) && value.protocol.length === 2 ? value.protocol : [0, 0],
    elements: Array.isArray(value.elements) ? value.elements.filter((element) => typeof element === "string") : []
  };
}
var SLOT_NAME = /^([a-z][a-z0-9-]*)\/([a-z][a-z0-9-]*)$/;
var Switchboard = class {
  source;
  slots = /* @__PURE__ */ new Map();
  nextID = 1;
  /** With no source, the page loads no extensions, and every slot fails. */
  constructor(source) {
    this.source = source;
  }
  update(states) {
    queueMicrotask(() => {
      for (const state of states) {
        this.apply(state);
      }
    });
  }
  apply(state) {
    const slot = this.slots.get(state.element);
    if (slot !== void 0 && slot.name !== state.name) {
      this.remove(state.element, slot);
    }
    if (state.name === null) {
      return;
    }
    if (slot !== void 0 && slot.name === state.name) {
      if (slot.input !== state.input) {
        slot.input = state.input;
        if (state.input !== null) {
          slot.renderer?.sendInput(state.input);
        }
      }
      return;
    }
    this.add(state.element, state.name, state.input);
  }
  add(element, name, input) {
    const root2 = element.ownerDocument.createElement("div");
    root2.className = "spar-extension-root";
    element.append(root2);
    const slot = { id: `x${this.nextID++}`, name, input, root: root2, status: "loading", gone: false };
    this.slots.set(element, slot);
    status(element, "loading");
    const match = SLOT_NAME.exec(name);
    if (match === null) {
      this.fail(element, slot, `${JSON.stringify(name)} isn't an extension element: it must be <extension id>/<element>`);
      return;
    }
    const [, id = "", elementName = ""] = match;
    if (this.source === void 0) {
      this.fail(element, slot, `this page loads no extensions, so it can't show ${JSON.stringify(name)}`);
      return;
    }
    this.source.load(id).then(
      (extension) => {
        if (slot.gone) {
          return;
        }
        if (extension.crashed !== void 0) {
          this.fail(element, slot, extension.crashed);
          return;
        }
        if (!extension.info.elements.includes(elementName)) {
          this.fail(element, slot, `extension ${JSON.stringify(id)} has no element ${JSON.stringify(elementName)}`);
          return;
        }
        this.watchCrash(extension);
        slot.extension = extension;
        slot.renderer = extension.open(
          slot.id,
          name,
          root2,
          (json) => queueMicrotask(() => element.dispatchEvent(new CustomEvent("spar-extension-event", { detail: json }))),
          () => {
            if (slot.status === "loading") {
              slot.status = "ready";
              status(element, "ready");
            }
          }
        );
        if (slot.input !== null) {
          slot.renderer.sendInput(slot.input);
        }
      },
      (error) => {
        if (!slot.gone) {
          this.fail(element, slot, error instanceof Error ? error.message : String(error));
        }
      }
    );
  }
  /** Once per extension: a crash fails every slot that shows it. */
  watched = /* @__PURE__ */ new WeakSet();
  watchCrash(extension) {
    if (this.watched.has(extension)) {
      return;
    }
    this.watched.add(extension);
    extension.onCrash = (reason) => {
      for (const [element, slot] of this.slots) {
        if (slot.extension === extension) {
          this.fail(element, slot, reason);
        }
      }
    };
  }
  fail(element, slot, reason) {
    if (slot.status === "failed") {
      return;
    }
    slot.status = "failed";
    status(element, `failed: ${reason}`);
  }
  remove(element, slot) {
    slot.gone = true;
    this.slots.delete(element);
    if (slot.extension !== void 0 && slot.renderer !== void 0) {
      slot.extension.close(slot.id, slot.renderer);
    }
    slot.root.remove();
  }
};
function status(element, value) {
  queueMicrotask(() => element.dispatchEvent(new CustomEvent("spar-extension-status", { detail: value })));
}

// src/server.ts
var keptMessages = 1e3;
var controlKeys = /* @__PURE__ */ new Set(["session", "resume", "expired", "refused"]);
var ServerExtensionSource = class {
  send;
  loads = /* @__PURE__ */ new Map();
  /** Which extension each open instance's session belongs to. */
  instances = /* @__PURE__ */ new Map();
  constructor(send) {
    this.send = send;
  }
  load(id) {
    const existing = this.loads.get(id);
    if (existing !== void 0) {
      return existing.promise;
    }
    let resolve = () => {
    };
    let reject = () => {
    };
    const promise = new Promise((onLoad, onFail) => {
      resolve = onLoad;
      reject = onFail;
    });
    this.loads.set(id, { promise, resolve, reject });
    this.send(JSON.stringify({ load: id }));
    return promise;
  }
  /** The server started an extension, which said what it is. */
  loaded(id, text) {
    const pending = this.loads.get(id);
    if (pending === void 0) {
      return;
    }
    try {
      const info = parseInfo(text);
      checkInfo(id, info, "helper");
      const extension = new LoadedExtension(
        info,
        (instance, message) => this.send(JSON.stringify({ instance, message })),
        (instance) => this.instances.set(instance, extension)
      );
      pending.resolve(extension);
    } catch (error) {
      pending.reject(error instanceof Error ? error : new ExtensionError(String(error)));
    }
  }
  /** The server couldn't run an extension. */
  loadFailed(id, reason) {
    this.loads.get(id)?.reject(new ExtensionError(reason));
  }
  /** A frame for an instance. */
  frame(session, frame) {
    this.instances.get(session)?.receiveFrame(session, frame);
  }
  /** An instance's helper stopped; its extension's slots fail. */
  ended(session, reason) {
    this.instances.get(session)?.crash(reason);
  }
};
var ServerConnection = class {
  options;
  url;
  renderer;
  status;
  socket;
  extensions;
  token;
  /** How many of its session's messages have arrived: its frames and its own text messages. */
  received = 0;
  /** The messages sent most recently, which the server may not have, oldest first. */
  kept = [];
  /** How many messages the page has sent in all. */
  messagesSent = 0;
  /** Whether messages go straight to the socket: it's open, and resumed if it's a reconnect. */
  isLive = false;
  attempts = 0;
  /** Whether the connection has dropped and the page is reconnecting. */
  isReconnecting = false;
  statusTimer;
  isClosed = false;
  /** The desktop app the page is in, if it's in one this page understands. */
  desktop;
  /** The session's window this page is: the first, or one the session opened. */
  window;
  /** The desktop app's panels and files, when it offers them. */
  fileHost;
  constructor(options) {
    this.options = options;
    this.url = options.url ?? sessionURL();
    const desktop = options.desktop ?? globalThis.sparDesktop;
    this.desktop = desktop?.version === 1 ? desktop : void 0;
    this.window = this.desktop?.join?.window ?? "1";
    this.extensions = new ServerExtensionSource((message) => this.send(message));
    const desktopFiles = this.desktop?.files === true ? this.desktop : void 0;
    this.fileHost = desktopFiles === void 0 ? void 0 : { call: (method, args) => desktopFiles.post(JSON.stringify({ files: { method, args } })) };
    this.renderer = new Renderer({
      root: options.root,
      send: (message) => this.send(message),
      plugins: options.plugins,
      slots: new Switchboard(this.extensions),
      files: {
        // A read's answer can be large, and Swift asks again for one lost with the connection, so
        // it isn't kept to send again (docs/server.md, "Files").
        answerRead: (answer) => this.sendUncounted(JSON.stringify({ fileRead: answer })),
        ...this.fileHost === void 0 ? {} : { host: this.fileHost }
      }
    });
    this.status = options.status ?? statusElement(options.root.ownerDocument);
    this.status.hidden = true;
    if (this.desktop !== void 0) {
      this.desktop.receive = (message) => this.fromDesktop(message);
      this.desktop.post(JSON.stringify({ ready: true }));
    }
    const join = this.desktop?.join;
    if (join !== void 0) {
      this.token = join.session;
      this.start();
    }
    this.open();
  }
  /** Says hello: to the session about the desktop app first, if the page is in one, then the renderer's. */
  start() {
    const desktop = this.desktop;
    if (desktop !== void 0) {
      const hello = { version: 1, platform: desktop.platform, menus: desktop.menus, windows: desktop.windows };
      this.send(JSON.stringify({ desktop: { hello } }));
    }
    this.renderer.start();
  }
  /** Closes the connection for good, as a page that's going away does; the session ends. */
  close() {
    this.isClosed = true;
    clearTimeout(this.statusTimer);
    this.socket?.close(1e3);
  }
  open() {
    const window = this.window === "1" ? "" : `&window=${this.window}`;
    const query = this.token === void 0 ? "" : `?session=${this.token}${window}&received=${this.received}`;
    const socket = (this.options.connect ?? openSocket)(this.url + query);
    this.socket = socket;
    socket.binaryType = "arraybuffer";
    socket.onopen = () => {
      this.attempts = 0;
      if (this.token === void 0) {
        this.isLive = true;
        this.start();
      }
    };
    socket.onmessage = (event) => {
      if (event.data instanceof ArrayBuffer) {
        this.received += 1;
        this.receive(new Uint8Array(event.data));
      } else if (typeof event.data === "string") {
        const message = JSON.parse(event.data);
        if (Object.keys(message).some((key) => controlKeys.has(key))) {
          this.control(message);
        } else {
          this.received += 1;
          this.sessionText(message);
        }
      }
    };
    socket.onclose = () => {
      if (this.socket !== socket) {
        return;
      }
      this.socket = void 0;
      this.isLive = false;
      if (!this.isClosed) {
        this.reconnectLater();
      }
    };
  }
  /** A frame: the app's, or, marked by a zero byte and its session, an extension instance's. */
  receive(bytes) {
    if (bytes[0] !== 0) {
      this.renderer.receive(bytes);
      return;
    }
    const end = bytes.indexOf(0, 1);
    if (end > 1) {
      const session = new TextDecoder().decode(bytes.subarray(1, end));
      this.extensions.frame(session, bytes.subarray(end + 1));
    }
  }
  sessionText(message) {
    if ("loaded" in message) {
      this.extensions.loaded(message.loaded.id, message.loaded.info);
    } else if ("loadFailed" in message) {
      this.extensions.loadFailed(message.loadFailed.id, message.loadFailed.reason);
    } else if ("instanceEnded" in message) {
      this.extensions.ended(message.instanceEnded.session, message.instanceEnded.reason);
    } else if ("desktop" in message) {
      this.toDesktop(message.desktop);
    }
  }
  /** Passes the session's message to the desktop app; a window to open gets the session to join. */
  toDesktop(message) {
    if (this.desktop === void 0) {
      return;
    }
    if ("openWindow" in message) {
      this.desktop.post(JSON.stringify({ openWindow: { ...message.openWindow, session: this.token } }));
    } else {
      this.desktop.post(JSON.stringify(message));
    }
  }
  /** A message from the desktop app: its window became key or stopped being, a menu command, or it's closing the window. */
  fromDesktop(message) {
    if (typeof message !== "object" || message === null) {
      return;
    }
    const fields = message;
    if (typeof fields["key"] === "boolean") {
      this.send(JSON.stringify({ desktop: { key: fields["key"] } }));
    } else if (typeof fields["command"] === "string") {
      this.send(JSON.stringify({ desktop: { command: fields["command"] } }));
    } else if (typeof fields["fileAnswer"] === "object" && fields["fileAnswer"] !== null) {
      this.fileHost?.answer?.(fields["fileAnswer"]);
    } else if (fields["leaving"] === true) {
      this.close();
    }
  }
  control(message) {
    if ("session" in message) {
      this.token = message.session;
    } else if ("resume" in message) {
      this.resume(message.resume.received);
    } else if ("expired" in message) {
      this.restart();
    } else if ("refused" in message) {
      this.refuse(message.refused);
    }
  }
  /** The server has the first `received` messages: the page sends the rest, and goes live. */
  resume(received) {
    const first = this.messagesSent - this.kept.length;
    if (received < first || received > this.messagesSent) {
      this.restart();
      return;
    }
    this.kept = this.kept.slice(received - first);
    for (const message of this.kept) {
      this.socket?.send(message);
    }
    this.isLive = true;
    this.isReconnecting = false;
    clearTimeout(this.statusTimer);
    this.status.hidden = true;
  }
  send(message) {
    this.kept.push(message);
    this.messagesSent += 1;
    if (this.kept.length > keptMessages) {
      this.kept.shift();
    }
    if (this.isLive) {
      this.socket?.send(message);
    }
  }
  /** Sends a message the server doesn't count, and the page doesn't keep: dropped while the page isn't live. */
  sendUncounted(message) {
    if (this.isLive) {
      this.socket?.send(message);
    }
  }
  reconnectLater() {
    if (!this.isReconnecting) {
      this.isReconnecting = true;
      this.statusTimer = setTimeout(() => {
        this.status.hidden = false;
      }, this.options.statusDelay ?? 1e3);
    }
    const delays = this.options.retryDelays ?? [250, 500, 1e3, 2e3, 4e3];
    const delay = delays[Math.min(this.attempts, delays.length - 1)] ?? 1e3;
    this.attempts += 1;
    setTimeout(() => {
      if (!this.isClosed && this.socket === void 0) {
        this.open();
      }
    }, delay);
  }
  /** The server turned the page away: it stops, and says why until the person reloads it. */
  refuse(reason) {
    this.isClosed = true;
    this.isLive = false;
    clearTimeout(this.statusTimer);
    this.status.textContent = reason;
    this.status.hidden = false;
  }
  restart() {
    this.close();
    if (this.desktop !== void 0) {
      this.desktop.post(JSON.stringify({ ended: true }));
      if (this.desktop.join !== void 0) {
        return;
      }
    }
    (this.options.restart ?? (() => globalThis.location.reload()))();
  }
};
async function startServer(options) {
  const plugins = options.plugins ?? await serverPlugins();
  return new ServerConnection({ ...options, plugins });
}
function statusElement(document2) {
  const status2 = document2.createElement("div");
  status2.className = "spar-connection-status";
  status2.setAttribute("role", "status");
  status2.textContent = "Reconnecting\u2026";
  document2.body.append(status2);
  return status2;
}
function sessionURL() {
  const location = globalThis.location;
  const scheme = location.protocol === "https:" ? "wss:" : "ws:";
  return `${scheme}//${location.host}/session`;
}
function openSocket(url) {
  return new WebSocket(url);
}
async function serverPlugins() {
  try {
    const response = await fetch("/plugins.json", { cache: "no-store" });
    return response.ok ? await response.json() : {};
  } catch {
    return {};
  }
}

// src/server-entry.ts
var root = document.getElementById("app");
if (root === null) {
  console.error("[Spar] the page has no #app element");
} else {
  startServer({ root }).catch((error) => console.error("[Spar]", error));
}
