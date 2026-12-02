// What the supervisor tells a session process about its client: at start, in the environment,
// and afterwards, when the client's address changes, as an `info` record.

#if !os(WASI) && !os(Windows)
    import Foundation
    import SparApp

    /// The JSON in `SPAR_SERVER_SESSION`: the session's description, and its client's address
    /// when it has one.
    struct SessionStart: Codable, Equatable {
        var session: ServerSession
        var remoteAddress: String?

        init(session: ServerSession, remoteAddress: String?) {
            self.session = session
            self.remoteAddress = remoteAddress
        }

        /// The text the supervisor puts in the session's environment.
        var json: String {
            (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        }

        /// The start a session process reads from its environment, or `nil` if it isn't one.
        init?(json: String) {
            guard let start = try? JSONDecoder().decode(Self.self, from: Data(json.utf8)) else {
                return nil
            }
            self = start
        }
    }

    /// The `info` record that tells a session its client came back from another address.
    enum AddressNotice {
        /// The record's text: `{"remoteAddress":"<address>"}`, or `null` for no address.
        static func json(_ address: String?) -> String {
            guard let address, let data = try? JSONEncoder().encode(address) else {
                return #"{"remoteAddress":null}"#
            }
            return #"{"remoteAddress":"# + String(decoding: data, as: UTF8.self) + "}"
        }

        /// The address a notice carries, if `object` is one: the outer `nil` for any other
        /// notice, the inner for a connection that has no address.
        static func address(in object: [String: Any]) -> String?? {
            guard object.keys.contains("remoteAddress") else { return nil }
            return .some(object["remoteAddress"] as? String)
        }
    }
#endif
