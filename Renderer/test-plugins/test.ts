/**
 * A plugin renderer for the browser tests: `test/badge` shows its label and its `count`
 * property, and records each `flash` call. It counts how often the module itself runs.
 */
import { SparElement } from "../src/plugin.ts";

const page = globalThis as { __testLoads?: number; __flashes?: number[] };
page.__testLoads = (page.__testLoads ?? 0) + 1;

class Badge extends SparElement {
  #count = 0;

  get count(): number {
    return this.#count;
  }

  set count(value: number) {
    this.#count = value;
    this.render();
  }

  connectedCallback(): void {
    this.adoptProperties("count");
    this.render();
  }

  flash(value: number): void {
    (page.__flashes ??= []).push(value);
  }

  private render(): void {
    this.textContent = `badge ${this.getAttribute("label") ?? ""} ${this.#count}`;
  }
}

customElements.define("spar-test-badge", Badge);
