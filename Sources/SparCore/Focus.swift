/// Which control has keyboard focus, as state a view owns.
///
/// ```swift
/// enum Field: Hashable { case name, budget }
/// @FocusState private var focused: Field?
///
/// TextField("Name", text: $name).focused($focused, equals: .name)
/// Button("Next") { focused = .budget }
/// ```
///
/// Setting it moves focus in the page; the user moving focus sets it. A `Bool` focus state
/// tracks one control with ``View/focused(_:)``.
@propertyWrapper
public struct FocusState<Value: Hashable> {
    private let state: State<Value>

    /// Focus state that is `true` while its control has focus.
    @MainActor public init() where Value == Bool {
        state = State(wrappedValue: false)
    }

    /// Focus state that holds the value of the focused control, or `nil` when none of its
    /// controls has focus.
    @MainActor public init<Focused: Hashable>() where Value == Focused? {
        state = State(wrappedValue: nil)
    }

    /// The focused control's value.
    @MainActor public var wrappedValue: Value {
        get { state.wrappedValue }
        nonmutating set { state.wrappedValue = newValue }
    }

    /// The binding ``View/focused(_:equals:)`` and ``View/focused(_:)`` take.
    @MainActor public var projectedValue: Binding { Binding(base: state.projectedValue) }

    /// A focus state handed to a control.
    public struct Binding {
        package let base: SparCore.Binding<Value>
    }
}

extension FocusState: StateProperty {
    package var erasedBox: AnyObject { state.erasedBox }

    package func link(to persistent: AnyObject) {
        state.link(to: persistent)
    }
}

/// Ties a control's keyboard focus to a ``FocusState``. Apply it with
/// ``View/focused(_:equals:)`` or ``View/focused(_:)``.
public struct FocusedModifier: ViewModifier {
    /// Whether this control should have focus; setting it records the user's focus moves.
    package let isFocused: Binding<Bool>

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

extension View {
    /// Ties the first focusable control in this view to a focus state: it has focus while the
    /// state equals `value`.
    public func focused<Focused: Hashable>(
        _ binding: FocusState<Focused?>.Binding, equals value: Focused
    ) -> ModifiedContent<Self, FocusedModifier> {
        let base = binding.base
        return modifier(
            FocusedModifier(
                isFocused: Binding(
                    get: { base.wrappedValue == value },
                    set: { gained in
                        if gained {
                            base.wrappedValue = value
                        } else if base.wrappedValue == value {
                            base.wrappedValue = nil
                        }
                    })))
    }

    /// Ties the first focusable control in this view to a `Bool` focus state.
    public func focused(_ binding: FocusState<Bool>.Binding) -> ModifiedContent<
        Self, FocusedModifier
    > {
        modifier(FocusedModifier(isFocused: binding.base))
    }
}
