// What a view does while a mouse or pen pointer is over it. Touch has no hover.

/// How a view looks while a mouse or pen pointer is over it. Apply one with
/// ``View/hoverEffect(_:)``.
public enum HoverEffect: Sendable, Hashable {
    /// The same as ``highlight``.
    case automatic
    /// The view's background becomes the theme's hovered control color.
    case highlight
    /// The view's shadow grows to the theme's next level, so it appears to lift.
    case lift
}

extension View {
    /// Calls `action(true)` when a mouse or pen pointer enters this view and `action(false)`
    /// when it leaves.
    ///
    /// A finger never calls it, and neither does the keyboard: a thing that must be reachable
    /// without a pointer must not be revealed only by hover. If the view is removed while the
    /// pointer is over it, `action(false)` is called as it goes, so state set by `action(true)`
    /// is not left behind.
    ///
    /// A pointer resting on a view that appears under it doesn't enter it until the pointer
    /// moves; that is how the page reports hover. No hover is reported while a drag is in
    /// progress; when it ends, a view the pointer entered or left meanwhile is told then.
    /// The view must render exactly one element.
    ///
    /// - Parameter action: Called with `true` on entering and `false` on leaving.
    public func onHover(perform action: @escaping @MainActor (Bool) -> Void) -> some View {
        modifier(HoverModifier(action: action))
    }

    /// Changes this view's look while a mouse or pen pointer is over it.
    ///
    /// The page does it with a style rule, so it follows the pointer with no round trip, even
    /// over a network. It applies only where the device has a hovering pointer, and never
    /// follows keyboard focus, which has its own ring.
    ///
    /// - Parameter effect: The look to give it. The default is ``HoverEffect/automatic``.
    public func hoverEffect(_ effect: HoverEffect = .automatic) -> some View {
        modifier(HoverEffectModifier(effect: effect))
    }
}

/// Calls an action as a pointer enters and leaves the modified view. Apply it with
/// ``View/onHover(perform:)``.
package struct HoverModifier: ViewModifier {
    /// Called with `true` on entering and `false` on leaving.
    package let action: @MainActor (Bool) -> Void

    /// Built-in modifiers have no body.
    package func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

/// Changes the modified view's look under a pointer. Apply it with ``View/hoverEffect(_:)``.
package struct HoverEffectModifier: ViewModifier {
    /// The look to give it.
    package let effect: HoverEffect

    /// Built-in modifiers have no body.
    package func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}
