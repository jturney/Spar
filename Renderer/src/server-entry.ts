/** A Spar server's page script: starts the renderer on `#app`, connected to its session. */
import { startServer } from "./server.ts";

const root = document.getElementById("app");
if (root === null) {
  console.error("[Spar] the page has no #app element");
} else {
  startServer({ root }).catch((error: unknown) => console.error("[Spar]", error));
}
