/// A value a view owns and changes over time.
///
/// Declare state as a private property with an initial value, read and write it like a plain
/// property, and pass `$name` to a control that needs a ``Binding``:
///
/// ```swift
/// struct Counter: View {
///     @State private var count = 0
///
///     var body: some View {
///         Button("Count: \(count)") { count += 1 }
///     }
/// }
/// ```
///
/// The runtime keeps the value for as long as the view keeps its identity, across re-renders,
/// and starts again from the initial value when the identity changes.
@MainActor
@propertyWrapper
public struct State<Value> {
    package let box: StateBox<Value>

    /// Creates state with an initial value.
    public init(wrappedValue: Value) {
        box = StateBox(wrappedValue)
    }

    /// The current value.
    public var wrappedValue: Value {
        get { box.value }
        nonmutating set { box.value = newValue }
    }

    /// A binding that reads and writes this state.
    public var projectedValue: Binding<Value> {
        let box = box
        return Binding(get: { box.value }, set: { box.value = $0 })
    }
}

/// The storage behind a ``State`` property.
///
/// Each new value of a view creates a fresh box; the runtime links it to the box from the
/// view's first render, which holds the value for as long as the view keeps its identity.
@MainActor
package final class StateBox<Value>: PersistentStateBox {
    private var storedValue: Value
    private var target: StateBox<Value>?
    package var onWrite: (@MainActor () -> Void)?

    package init(_ value: Value) {
        storedValue = value
    }

    package var value: Value {
        get {
            if let target {
                return target.value
            }
            Tracking.reader?.didRead(self)
            return storedValue
        }
        set {
            if let target {
                target.value = newValue
                return
            }
            // Writing an equal value changes nothing, so nothing needs to re-render.
            let unchanged = valuesEqual(storedValue, newValue)
            storedValue = newValue
            if !unchanged {
                onWrite?()
            }
        }
    }

    /// Forwards every read and write to `persistent` from now on.
    package func link(to persistent: StateBox<Value>) {
        guard persistent !== self else { return }
        target = persistent
    }
}

extension State: StateProperty {
    package var erasedBox: AnyObject { box }

    package func link(to persistent: AnyObject) {
        if let persistent = persistent as? StateBox<Value> {
            box.link(to: persistent)
        }
    }
}

/// Read and write access to a value owned somewhere else.
///
/// Controls such as ``Toggle`` take a binding so they can change state they don't own. Use
/// `$state` to get one from ``State``, and `$binding.property` to get one for a property of the
/// bound value.
@MainActor
@propertyWrapper
@dynamicMemberLookup
public struct Binding<Value> {
    private let getValue: @MainActor () -> Value
    private let setValue: @MainActor (Value) -> Void

    /// Creates a binding from a getter and a setter.
    public init(
        get: @escaping @MainActor () -> Value, set: @escaping @MainActor (Value) -> Void
    ) {
        getValue = get
        setValue = set
    }

    /// A binding to a value that never changes; writes are ignored.
    public static func constant(_ value: Value) -> Binding<Value> {
        Binding(get: { value }, set: { _ in })
    }

    /// The bound value.
    public var wrappedValue: Value {
        get { getValue() }
        nonmutating set { setValue(newValue) }
    }

    /// The binding itself, so `$binding` can be passed on.
    public var projectedValue: Binding<Value> { self }

    /// A binding to a property of the bound value.
    public subscript<Subject>(
        dynamicMember keyPath: WritableKeyPath<Value, Subject>
    ) -> Binding<Subject> {
        let parent = self
        return Binding<Subject>(
            get: { parent.wrappedValue[keyPath: keyPath] },
            set: { newValue in
                var value = parent.wrappedValue
                value[keyPath: keyPath] = newValue
                parent.wrappedValue = value
            })
    }
}
