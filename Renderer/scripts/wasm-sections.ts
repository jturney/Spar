/** Reading a Wasm module's sections. */

/** The names of a Wasm module's custom sections, in order. Throws if the module doesn't parse. */
export function customSections(module: Uint8Array): string[] {
  if (module.length < 8 || module[0] !== 0x00 || module[1] !== 0x61 || module[2] !== 0x73 || module[3] !== 0x6d) {
    throw new Error("not a Wasm module");
  }
  let offset = 8;
  const leb128 = (): number => {
    let value = 0;
    for (let shift = 0; shift < 35; shift += 7) {
      if (offset >= module.length) {
        break;
      }
      const byte = module[offset++] ?? 0;
      value += (byte & 0x7f) * 2 ** shift;
      if ((byte & 0x80) === 0) {
        return value;
      }
    }
    throw new Error("a Wasm module's number runs past its end or 32 bits");
  };
  const names: string[] = [];
  while (offset < module.length) {
    const id = module[offset++];
    const size = leb128();
    const end = offset + size;
    if (end > module.length) {
      throw new Error("a Wasm section runs past the module's end");
    }
    if (id === 0) {
      const length = leb128();
      names.push(new TextDecoder().decode(module.subarray(offset, offset + length)));
    }
    offset = end;
  }
  return names;
}

/** A module's DWARF debug sections, which a release build from `spar-web` leaves out. */
export function debugSections(module: Uint8Array): string[] {
  return customSections(module).filter((name) => name.startsWith(".debug_"));
}
