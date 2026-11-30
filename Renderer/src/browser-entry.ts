/**
 * The page script for an app built for the browser with the `spar-web` command: starts the
 * renderer on `#app` with the app's Wasm module, loaded through JavaScriptKit's loader.
 *
 * What the page loads comes from the JSON in its `#spar-page` element, which the command writes:
 * the module's URL, each plugin renderer's URL by namespace, whether to log re-renders, the
 * extension index's URL if the app has extensions, and the sizes of the app's images if it has an
 * `Assets` folder. URLs are relative to the page.
 */
import { init } from "../vendor/javascriptkit/index.js";
import { startSpar } from "./host.ts";

/** The `#spar-page` element's settings. */
interface PageSettings {
  module: string;
  plugins?: Record<string, string>;
  logRenders?: boolean;
  extensions?: string;
  /** The URL of the app's images' sizes, which the command writes when the app has an `Assets` folder. */
  assets?: string;
}

function settings(): PageSettings {
  const text = document.getElementById("spar-page")?.textContent;
  if (text === undefined || text === null) {
    throw new Error("the page has no #spar-page settings");
  }
  return JSON.parse(text) as PageSettings;
}

/** A URL relative to the page, made absolute so the bundle's own location doesn't change it. */
function fromPage(url: string): string {
  return new URL(url, document.baseURI).href;
}

async function start(): Promise<void> {
  const root = document.getElementById("app");
  if (root === null) {
    throw new Error("the page has no #app element");
  }
  const page = settings();
  const plugins: Record<string, string> = {};
  for (const [namespace, url] of Object.entries(page.plugins ?? {})) {
    plugins[namespace] = fromPage(url);
  }
  const assets = page.assets === undefined ? undefined : await (await fetch(fromPage(page.assets))).text();
  await startSpar({
    root,
    ...(assets === undefined ? {} : { assets }),
    load: () => init({ module: fetch(fromPage(page.module)) }),
    plugins,
    logRenders: page.logRenders ?? false,
    ...(page.extensions === undefined
      ? {}
      : { extensions: { index: fromPage(page.extensions), instantiate: (module) => init({ module }) } }),
  });
}

start().catch((error: unknown) => console.error("[Spar]", error));
