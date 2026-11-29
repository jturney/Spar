import Foundation

/// Reading a Wasm module's sections, to leave out its debug information.
enum WasmSections {
    /// The module without its DWARF debug information: every custom section whose name starts
    /// with `.debug_`. The `name` section stays, so a stack trace still names Swift's functions.
    /// A module that doesn't parse is returned as it is.
    static func strippingDebugInfo(_ module: Data) -> Data {
        let bytes = [UInt8](module)
        guard bytes.count >= 8, bytes.starts(with: [0x00, 0x61, 0x73, 0x6D]) else { return module }
        var result = [UInt8](bytes[0..<8])
        result.reserveCapacity(bytes.count)
        var offset = 8
        while offset < bytes.count {
            let start = offset
            let id = bytes[offset]
            offset += 1
            guard let size = leb128(bytes, &offset), offset + size <= bytes.count else {
                return module
            }
            let end = offset + size
            if id == 0, let name = customName(bytes, from: offset, to: end),
                name.hasPrefix(".debug_")
            {
                offset = end
                continue
            }
            result.append(contentsOf: bytes[start..<end])
            offset = end
        }
        return Data(result)
    }

    /// A custom section's name, which starts its contents.
    private static func customName(_ bytes: [UInt8], from start: Int, to end: Int) -> String? {
        var offset = start
        guard let length = leb128(bytes, &offset), offset + length <= end else { return nil }
        return String(decoding: bytes[offset..<offset + length], as: UTF8.self)
    }

    /// An unsigned LEB128 number of at most 32 bits, advancing `offset` past it.
    private static func leb128(_ bytes: [UInt8], _ offset: inout Int) -> Int? {
        var value = 0
        var shift = 0
        while offset < bytes.count, shift < 35 {
            let byte = bytes[offset]
            offset += 1
            value |= Int(byte & 0x7F) << shift
            if byte & 0x80 == 0 {
                return value
            }
            shift += 7
        }
        return nil
    }
}
