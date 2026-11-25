/** The desktop host's page script: starts the renderer on `#app`. */
import { startDesktop } from "./desktop.ts";

const root = document.getElementById("app");
if (root === null) {
  console.error("[Spar] the page has no #app element");
} else {
  startDesktop({ root }).catch((error: unknown) => console.error("[Spar]", error));
}
