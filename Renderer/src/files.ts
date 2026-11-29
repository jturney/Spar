/**
 * Files the app's Swift opens and saves through the page (`docs/files.md`): the page asks the user
 * with the browser's file chooser, reads the slices Swift asks for, and saves the chunks Swift
 * sends, through the File System Access API where the browser has it, or as a download.
 *
 * Swift asks with calls on the root (`docs/protocol.md`, "Files"), and the page answers each that
 * has an id with a `sparfile` event on the root, whose detail is the answer's JSON text.
 *
 * A server's page may answer reads another way, apart from the messages it keeps to send again
 * (`FileOptions.answerRead`), and a page in a desktop app hands every call to the app, whose
 * panels choose the files (`FileOptions.host`).
 */

/** A call's arguments, as the renderer resolves them. */
type Argument = null | boolean | number | string | Uint8Array;

/** The argument types each file call takes, in order. */
export const FILE_CALLS: Record<string, readonly ("int" | "string" | "bool" | "bytes")[]> = {
  chooseFiles: ["int", "string", "bool"],
  readFile: ["int", "int", "int", "int"],
  releaseFile: ["int"],
  saveFile: ["int", "string", "string"],
  writeFile: ["int", "int", "int", "bytes"],
  finishFile: ["int", "int"],
  cancelFile: ["int"],
};

/** The most bytes one read answers with: a quarter-megabyte chunk, as base64 well under a megabyte. */
const MAX_READ = 512 * 1024;

/** Where file calls run when not on this page: the desktop app the page is in. */
export interface FileHost {
  /** Runs a file call, with its bytes, if it has any, as base64. */
  call(method: string, args: (boolean | number | string)[]): void;
  /** Where the host's answers go, set by the page. */
  answer?: (answer: Record<string, unknown>) => void;
}

/** How a page's file calls run, when not only on this page. */
export interface FileOptions {
  /** Sends a read's answer, as JSON text, instead of the root's `sparfile` event. */
  answerRead?: (answer: string) => void;
  /** Runs the calls instead of this page. */
  host?: FileHost;
}

/** A file the user chose to save to, written as chunks come: the File System Access API's stream. */
interface Writable {
  write(data: Uint8Array): Promise<void>;
  close(): Promise<void>;
  abort(): Promise<void>;
}

/** Where a save goes: a file the user chose, written as it comes, or chunks for a download. */
type Destination = ({ kind: "stream"; writable: Writable } | { kind: "download"; name: string; chunks: Uint8Array[] }) & {
  /** How many bytes it has been given. */
  written: number;
};

/** What the page's window may offer for saving straight to a file: Chromium's save picker. */
interface SavePicker {
  showSaveFilePicker?: (options: {
    suggestedName?: string;
    types?: { description?: string; accept: Record<string, string[]> }[];
  }) => Promise<{ name: string; createWritable(): Promise<Writable> }>;
}

/** The files Swift has opened and is saving through one page. */
export class PageFiles {
  private readonly root: Element;
  private readonly opened = new Map<number, File>();
  private nextFile = 1;
  private readonly saves = new Map<number, Destination>();
  private readonly options: FileOptions;
  /** How many answers each read still has coming: a read Swift asked for again has two. */
  private readonly reads = new Map<number, number>();

  constructor(root: Element, options: FileOptions = {}) {
    this.root = root;
    this.options = options;
    if (options.host !== undefined) {
      options.host.answer = (answer) => this.answer(answer);
    }
  }

  /** Runs a file call whose arguments the renderer has checked. */
  call(method: string, args: Argument[]): void {
    if (method === "readFile") {
      const id = args[0] as number;
      this.reads.set(id, (this.reads.get(id) ?? 0) + 1);
    }
    const host = this.options.host;
    if (host !== undefined) {
      host.call(
        method,
        args.map((arg) => (arg instanceof Uint8Array ? base64(arg) : (arg as boolean | number | string))),
      );
      return;
    }
    switch (method) {
      case "chooseFiles":
        this.choose(args[0] as number, args[1] as string, args[2] as boolean);
        return;
      case "readFile":
        void this.read(args[0] as number, args[1] as number, args[2] as number, args[3] as number);
        return;
      case "releaseFile":
        this.opened.delete(args[0] as number);
        return;
      case "saveFile":
        void this.save(args[0] as number, args[1] as string, args[2] as string);
        return;
      case "writeFile":
        void this.write(args[0] as number, args[1] as number, args[2] as number, args[3] as Uint8Array);
        return;
      case "finishFile":
        void this.finish(args[0] as number, args[1] as number);
        return;
      case "cancelFile":
        void this.cancel(args[0] as number);
        return;
    }
  }

  /** Answers a call: a read the way the options say, and the rest as a `sparfile` event on the root. */
  private answer(answer: Record<string, unknown>): void {
    const id = answer["id"];
    const reads = typeof id === "number" ? this.reads.get(id) : undefined;
    if (typeof id === "number" && reads !== undefined) {
      if (reads > 1) {
        this.reads.set(id, reads - 1);
      } else {
        this.reads.delete(id);
      }
      if (this.options.answerRead !== undefined) {
        this.options.answerRead(JSON.stringify(answer));
        return;
      }
    }
    const event = new (this.root.ownerDocument.defaultView?.CustomEvent ?? CustomEvent)("sparfile", {
      detail: JSON.stringify(answer),
    });
    this.root.dispatchEvent(event);
  }

  /** Asks the user for files with a file input, which answers with what they chose, or none. */
  private choose(id: number, types: string, multiple: boolean): void {
    const document = this.root.ownerDocument;
    const input = document.createElement("input");
    input.type = "file";
    input.multiple = multiple;
    const extensions = types.split(",").filter((type) => type !== "");
    if (extensions.length > 0) {
      input.accept = extensions.map((type) => `.${type}`).join(",");
    }
    let answered = false;
    const answer = (files: File[]) => {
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
        }),
      });
    };
    input.addEventListener("change", () => answer([...(input.files ?? [])]));
    input.addEventListener("cancel", () => answer([]));
    // Out of sight: only its chooser shows.
    input.hidden = true;
    document.body.append(input);
    input.click();
  }

  /** Reads a slice of an opened file, and answers with its bytes as base64. */
  private async read(id: number, handle: number, offset: number, length: number): Promise<void> {
    const file = this.opened.get(handle);
    if (file === undefined) {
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
  private async save(id: number, suggestedName: string, types: string): Promise<void> {
    const picker = (this.root.ownerDocument.defaultView as (Window & SavePicker) | null)?.showSaveFilePicker;
    if (picker === undefined) {
      this.saves.set(id, { kind: "download", name: suggestedName || "download", chunks: [], written: 0 });
      this.answer({ id, name: suggestedName || "download" });
      return;
    }
    const extensions = types.split(",").filter((type) => type !== "");
    try {
      const handle = await picker({
        suggestedName,
        ...(extensions.length === 0
          ? {}
          : { types: [{ accept: { "application/octet-stream": extensions.map((type) => `.${type}`) } }] }),
      });
      this.saves.set(id, { kind: "stream", writable: await handle.createWritable(), written: 0 });
      this.answer({ id, name: handle.name });
    } catch {
      // The user cancelled, or the browser refused.
      this.answer({ id });
    }
  }

  /** Writes a chunk at `offset`: one that came before is taken once, and one out of order fails. */
  private async write(id: number, save: number, offset: number, bytes: Uint8Array): Promise<void> {
    const destination = this.saves.get(save);
    if (destination === undefined) {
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
    // Counted before the write, so the next chunk finds its place while this one is written.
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

  private async finish(id: number, save: number): Promise<void> {
    const destination = this.saves.get(save);
    this.saves.delete(save);
    if (destination === undefined) {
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

  private async cancel(save: number): Promise<void> {
    const destination = this.saves.get(save);
    this.saves.delete(save);
    if (destination?.kind === "stream") {
      await destination.writable.abort().catch(() => {});
    }
  }
}

/** Hands the browser the chunks as a file to download. */
function download(document: Document, name: string, chunks: Uint8Array[]): void {
  const window = document.defaultView;
  if (window === null) {
    return;
  }
  const url = window.URL.createObjectURL(new window.Blob(chunks as BlobPart[]));
  const link = document.createElement("a");
  link.href = url;
  link.download = name;
  link.hidden = true;
  document.body.append(link);
  link.click();
  link.remove();
  // The download has its own copy once it starts.
  window.setTimeout(() => window.URL.revokeObjectURL(url), 60_000);
}

/** Standard base64, in pieces small enough for `String.fromCharCode`. */
export function base64(bytes: Uint8Array): string {
  let binary = "";
  for (let index = 0; index < bytes.length; index += 0x8000) {
    binary += String.fromCharCode(...bytes.subarray(index, index + 0x8000));
  }
  return btoa(binary);
}
