// Foundation's `KeyPathComparator` is in FoundationInternationalization in Wasm, which brings
// ICU: linking it takes a small app from about 1.2 MB to 11.9 MB compressed. So in Wasm the
// DataGrid plugin has its own, on FoundationEssentials' `SortComparator`, with the same name,
// initializer and members, and app code reads the same on every platform. Elsewhere, macOS
// and Linux, apps get Foundation's.

#if os(WASI)
    import FoundationEssentials

    /// Compares values by the value at a key path, in an order.
    ///
    /// The DataGrid plugin's own, in Wasm only, with the members of Foundation's that tables use.
    /// A Wasm app that also imports FoundationInternationalization names this one
    /// `SparDataGrid.KeyPathComparator`.
    public struct KeyPathComparator<Compared>: SortComparator, @unchecked Sendable {
        // Unchecked: the key path is Sendable when given, and the closure captures only it.

        /// The key path to the values compared.
        public let keyPath: PartialKeyPath<Compared>
        /// Whether smaller values come first (`forward`) or last (`reverse`).
        public var order: SortOrder
        private let compareValues: (Compared, Compared) -> ComparisonResult

        /// Creates a comparator of the values at a key path.
        public init<Value: Comparable>(
            _ keyPath: any KeyPath<Compared, Value> & Sendable, order: SortOrder = .forward
        ) {
            self.keyPath = keyPath
            self.order = order
            compareValues = { left, right in
                let (a, b) = (left[keyPath: keyPath], right[keyPath: keyPath])
                return a < b ? .orderedAscending : b < a ? .orderedDescending : .orderedSame
            }
        }

        /// Compares two values by the value at the key path, in the order.
        public func compare(_ lhs: Compared, _ rhs: Compared) -> ComparisonResult {
            let result = compareValues(lhs, rhs)
            guard order == .reverse else { return result }
            switch result {
            case .orderedAscending: return .orderedDescending
            case .orderedDescending: return .orderedAscending
            case .orderedSame: return .orderedSame
            }
        }

        /// Whether two comparators compare by the same key path in the same order.
        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.keyPath == rhs.keyPath && lhs.order == rhs.order
        }

        /// Hashes the key path and the order.
        public func hash(into hasher: inout Hasher) {
            hasher.combine(keyPath)
            hasher.combine(order)
        }
    }
#endif
