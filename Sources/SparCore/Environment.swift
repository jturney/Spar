/// A key for a value the environment passes down the view tree.
///
/// Every key has a default, so reading a value nobody set never fails:
///
/// ```swift
/// private struct CurrencyKey: EnvironmentKey {
///     static let defaultValue = "USD"
/// }
///
/// extension EnvironmentValues {
///     var currency: String {
///         get { self[CurrencyKey.self] }
///         set { self[CurrencyKey.self] = newValue }
///     }
/// }
/// ```
@MainActor
public protocol EnvironmentKey {
    /// The type of the value.
    associatedtype Value

    /// The value read where no ancestor has set one.
    static var defaultValue: Value { get }
}

/// The values the environment passes down the view tree, keyed by ``EnvironmentKey`` types.
///
/// A view reads a value with ``Environment``. Setting a value applies to a subtree only.
@MainActor
public struct EnvironmentValues {
    private var values: [ObjectIdentifier: Any] = [:]

    /// Creates environment values where every key has its default.
    public init() {}

    /// The value for a key: the one set, or the key's default.
    public subscript<Key: EnvironmentKey>(key: Key.Type) -> Key.Value {
        get {
            // Only this subscript writes the entry, always with a `Key.Value`.
            values[ObjectIdentifier(key)] as? Key.Value ?? Key.defaultValue
        }
        set {
            values[ObjectIdentifier(key)] = newValue
        }
    }
}

/// A view property that reads a value from the environment.
///
/// ```swift
/// @Environment(\.currency) private var currency
/// ```
@MainActor
@propertyWrapper
public struct Environment<Value> {
    package let keyPath: KeyPath<EnvironmentValues, Value>
    package let box = EnvironmentBox()

    /// Creates a property that reads the value at a key path of ``EnvironmentValues``.
    public init(_ keyPath: KeyPath<EnvironmentValues, Value>) {
        self.keyPath = keyPath
    }

    /// The value in this view's environment, or the key's default before the view is mounted.
    public var wrappedValue: Value {
        Tracking.reader?.didReadEnvironment(keyPath)
        return (box.values ?? EnvironmentValues())[keyPath: keyPath]
    }
}

extension Environment: EnvironmentProperty {
    package func inject(_ values: EnvironmentValues) {
        box.values = values
    }
}

/// Sets an environment value for the modified view and everything inside it. Apply it with
/// ``View/environment(_:_:)``.
public struct EnvironmentModifier<Value>: ViewModifier {
    package let keyPath: WritableKeyPath<EnvironmentValues, Value>
    package let value: Value

    package init(keyPath: WritableKeyPath<EnvironmentValues, Value>, value: Value) {
        self.keyPath = keyPath
        self.value = value
    }

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

extension EnvironmentModifier: BuiltinModifier, EnvironmentWriting {
    package var environmentKeyPath: AnyKeyPath { keyPath }
    package var environmentValue: Any { value }

    package func apply(to values: inout EnvironmentValues) {
        values[keyPath: keyPath] = value
    }
}

extension View {
    /// Sets an environment value for this view and everything inside it.
    ///
    /// ```swift
    /// SummaryCard()
    ///     .environment(\.currency, "EUR")
    /// ```
    public func environment<Value>(
        _ keyPath: WritableKeyPath<EnvironmentValues, Value>, _ value: Value
    ) -> ModifiedContent<Self, EnvironmentModifier<Value>> {
        modifier(EnvironmentModifier(keyPath: keyPath, value: value))
    }
}

/// The environment the runtime gives an ``Environment`` property.
@MainActor
package final class EnvironmentBox {
    package var values: EnvironmentValues?

    package init() {}
}
