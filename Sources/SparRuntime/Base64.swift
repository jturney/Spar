// Base64 for the file chunks a page reads into its messages, without Foundation, which would
// grow every Wasm app.

/// Standard base64, with padding, as browsers write it.
package enum Base64 {
    private static let values: [UInt8] = {
        var table = [UInt8](repeating: 0xFF, count: 256)
        let alphabet = Array(
            "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".utf8)
        for (index, character) in alphabet.enumerated() {
            table[Int(character)] = UInt8(index)
        }
        return table
    }()

    /// The bytes `text` encodes, or `nil` if it isn't base64.
    package static func decode(_ text: String) -> [UInt8]? {
        let characters = Array(text.utf8)
        guard characters.count % 4 == 0 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(characters.count / 4 * 3)
        var index = 0
        while index < characters.count {
            let isLast = index + 4 == characters.count
            var quad: [UInt8] = []
            var padding = 0
            for offset in 0..<4 {
                let character = characters[index + offset]
                if character == UInt8(ascii: "="), isLast, offset >= 2 {
                    padding += 1
                    quad.append(0)
                    continue
                }
                guard padding == 0 else { return nil }
                let value = values[Int(character)]
                guard value != 0xFF else { return nil }
                quad.append(value)
            }
            let combined =
                UInt32(quad[0]) << 18 | UInt32(quad[1]) << 12 | UInt32(quad[2]) << 6
                | UInt32(quad[3])
            bytes.append(UInt8(truncatingIfNeeded: combined >> 16))
            if padding < 2 { bytes.append(UInt8(truncatingIfNeeded: combined >> 8)) }
            if padding < 1 { bytes.append(UInt8(truncatingIfNeeded: combined)) }
            index += 4
        }
        return bytes
    }
}
