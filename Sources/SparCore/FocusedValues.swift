import Observation

/// A key for a value views publish to the commands of their window, with
/// ``View/focusedSceneValue(_:_:)``.
///
/// ```swift
/// struct DocumentKey: FocusedValueKey { typealias Value = Document }
///
/// extension FocusedValues {
///     var document: Document? {
///         get { self[DocumentKey.self] }
///         set { self[DocumentKey.self] = newValue }
///     }
/// }
/// ```
public protocol FocusedValueKey {
    /// The type of the value.
    associatedtype Value
}

/// The values the views of the frontmost window publish, by ``FocusedValueKey``. Read them in
/// commands with ``FocusedValue``.
public struct FocusedValues {
    package var storage: [ObjectIdentifier: Any] = [:]

    package init() {}

    /// The value for a key, or `nil` when no view in the frontmost window publishes one.
    public subscript<Key: FocusedValueKey>(key: Key.Type) -> Key.Value? {
        get { storage[ObjectIdentifier(key)] as? Key.Value }
        set { storage[ObjectIdentifier(key)] = newValue }
    }
}

/// A value the frontmost window's views publish, read in ``Commands``.
///
/// ```swift
/// struct DocumentCommands: Commands {
///     @FocusedValue(\.document) var document
///     ...
/// }
/// ```
///
/// Menus are rebuilt when the frontmost window changes, or when the value it publishes does.
@propertyWrapper
public struct FocusedValue<Value> {
    private let keyPath: KeyPath<FocusedValues, Value?>

    /// Reads the value at a key path of ``FocusedValues``.
    public init(_ keyPath: KeyPath<FocusedValues, Value?>) {
        self.keyPath = keyPath
    }

    /// The value, or `nil` when the frontmost window doesn't publish one.
    @MainActor public var wrappedValue: Value? {
        (FocusedValueStore.current?.values ?? FocusedValues())[keyPath: keyPath]
    }
}

/// One window's published values. When several views publish the same key, the most recently
/// mounted one's value is current; when it goes, the one before comes back. A publisher on a
/// hidden screen of a navigation stack is suspended: kept, but not current until it shows.
@MainActor
@Observable
package final class FocusedValueStore {
    /// The store commands read from while the host builds the menus.
    package static var current: FocusedValueStore?

    /// One publisher's value for a key.
    private struct Entry {
        let owner: AnyHashable
        var value: Any
        var isSuspended: Bool
    }

    private var stacks: [ObjectIdentifier: [Entry]] = [:]

    package init() {}

    /// The current values, one per key.
    package var values: FocusedValues {
        var values = FocusedValues()
        for (key, stack) in stacks {
            if let top = stack.last(where: { !$0.isSuspended }) {
                values.storage[key] = top.value
            }
        }
        return values
    }

    /// Publishes the values a view writes, for its owner. An equal value changes nothing, so
    /// menus aren't rebuilt for it.
    package func publish(_ written: FocusedValues, by owner: AnyHashable, isSuspended: Bool = false)
    {
        for (key, value) in written.storage {
            var stack = stacks[key] ?? []
            if let position = stack.firstIndex(where: { $0.owner == owner }) {
                if valuesEqual(stack[position].value, value),
                    stack[position].isSuspended == isSuspended
                {
                    continue
                }
                stack[position].value = value
                stack[position].isSuspended = isSuspended
            } else {
                stack.append(Entry(owner: owner, value: value, isSuspended: isSuspended))
            }
            stacks[key] = stack
        }
    }

    /// Suspends or resumes everything an owner published.
    package func setSuspended(_ isSuspended: Bool, for owner: AnyHashable) {
        for (key, stack) in stacks {
            guard let position = stack.firstIndex(where: { $0.owner == owner }),
                stack[position].isSuspended != isSuspended
            else { continue }
            var updated = stack
            updated[position].isSuspended = isSuspended
            stacks[key] = updated
        }
    }

    /// Takes away everything an owner published.
    package func withdraw(_ owner: AnyHashable) {
        for (key, stack) in stacks where stack.contains(where: { $0.owner == owner }) {
            let remaining = stack.filter { $0.owner != owner }
            stacks[key] = remaining.isEmpty ? nil : remaining
        }
    }
}

/// Publishes a value to the commands of the view's window. Apply it with
/// ``View/focusedSceneValue(_:_:)``.
public struct FocusedSceneValueModifier: ViewModifier {
    /// Writes the value into a ``FocusedValues``, through the app's own key path.
    package let write: @MainActor (inout FocusedValues) -> Void

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

extension View {
    /// Publishes a value to the commands of this view's window while the view is mounted.
    ///
    /// The menu bar reads the frontmost window's values with ``FocusedValue``. In the browser,
    /// which has no menu bar, it does nothing.
    public func focusedSceneValue<Value>(
        _ keyPath: WritableKeyPath<FocusedValues, Value?>, _ value: Value
    ) -> ModifiedContent<Self, FocusedSceneValueModifier> {
        modifier(FocusedSceneValueModifier { $0[keyPath: keyPath] = value })
    }
}
