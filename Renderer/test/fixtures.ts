import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";

const directory = join(import.meta.dirname, "..", "..", "Tests", "ProtocolFixtures");

export interface Fixture {
  name: string;
  bytes: Uint8Array;
  expected: { description: string; ops?: unknown[]; error?: { code: string; offset: number } };
}

/** Every shared fixture in `Tests/ProtocolFixtures/`. */
export const fixtures: Fixture[] = readdirSync(directory)
  .filter((file) => file.endsWith(".json"))
  .sort()
  .map((file) => {
    const name = file.slice(0, -".json".length);
    return {
      name,
      bytes: new Uint8Array(readFileSync(join(directory, `${name}.bin`))),
      expected: JSON.parse(readFileSync(join(directory, file), "utf8")),
    };
  });
