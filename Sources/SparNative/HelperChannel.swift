// The channel between the desktop host and an extension's helper process, over the helper's
// standard input and output.

#if !os(WASI)
    import Foundation

    /// One record on a helper's channel: a type byte, a 4-byte little-endian payload length, then
    /// the payload.
    ///
    /// A record that names an instance starts its payload with the instance's id, then a zero
    /// byte. `docs/extensions.md` ("On the desktop") describes the channel.
    package enum HelperRecord: Equatable, Sendable {
        /// What the extension is, sent once when it starts: the JSON of `ExtensionSessions.Info`.
        case info(String)
        /// A message from an instance's renderer, to the helper.
        case message(instance: String, text: String)
        /// An encoded frame for an instance's renderer, from the helper.
        case frame(instance: String, bytes: [UInt8])

        private static let infoType: UInt8 = 0x01
        private static let messageType: UInt8 = 0x02
        private static let frameType: UInt8 = 0x03

        /// The records' wire bytes.
        package var encoded: Data {
            let type: UInt8
            var payload: [UInt8]
            switch self {
            case .info(let text):
                type = Self.infoType
                payload = Array(text.utf8)
            case .message(let instance, let text):
                type = Self.messageType
                payload = Array(instance.utf8) + [0] + Array(text.utf8)
            case .frame(let instance, let bytes):
                type = Self.frameType
                payload = Array(instance.utf8) + [0] + bytes
            }
            let length = UInt32(payload.count)
            var data = Data([type])
            data.append(contentsOf: (0..<4).map { UInt8(truncatingIfNeeded: length >> (8 * $0)) })
            data.append(contentsOf: payload)
            return data
        }
    }

    /// Splits a byte stream into records as the bytes arrive.
    package struct HelperRecordReader {
        private var buffer: [UInt8] = []

        /// Why the stream can't be read.
        package enum Problem: Error, Equatable {
            case unknownType(UInt8)
            case missingInstance
            case invalidUTF8
        }

        package init() {}

        /// Adds bytes, returning every record they complete.
        package mutating func append(_ bytes: some Sequence<UInt8>) throws(Problem)
            -> [HelperRecord]
        {
            buffer.append(contentsOf: bytes)
            var records: [HelperRecord] = []
            var offset = 0
            while buffer.count - offset >= 5 {
                let length = (1...4).reduce(0) { $0 | Int(buffer[offset + $1]) << (8 * ($1 - 1)) }
                guard buffer.count - offset - 5 >= length else { break }
                let type = buffer[offset]
                let payload = Array(buffer[(offset + 5)..<(offset + 5 + length)])
                offset += 5 + length
                records.append(try Self.record(type: type, payload: payload))
            }
            buffer.removeFirst(offset)
            return records
        }

        private static func record(type: UInt8, payload: [UInt8]) throws(Problem) -> HelperRecord {
            func text(_ bytes: ArraySlice<UInt8>) throws(Problem) -> String {
                guard let text = String(bytes: bytes, encoding: .utf8) else { throw .invalidUTF8 }
                return text
            }
            if type == 0x01 {
                return .info(try text(payload[...]))
            }
            guard type == 0x02 || type == 0x03 else { throw .unknownType(type) }
            guard let zero = payload.firstIndex(of: 0) else { throw .missingInstance }
            let instance = try text(payload[..<zero])
            let rest = payload[(zero + 1)...]
            return type == 0x02
                ? .message(instance: instance, text: try text(rest))
                : .frame(instance: instance, bytes: Array(rest))
        }
    }
#endif
