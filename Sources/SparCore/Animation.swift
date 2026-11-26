/// How a change animates: a spring, from the motion tokens or with a duration and bounce of
/// its own.
///
/// An animation applies only to changes the code names, with ``withAnimation(_:_:)`` or
/// ``View/animation(_:value:)``; nothing animates by default.
///
/// ```swift
/// withAnimation(.snappy) { isExpanded.toggle() }
/// ```
public struct Animation: Hashable, Sendable {
    /// The spring's duration in seconds, or `nil` for the motion token's.
    package let duration: Double?
    /// The spring's bounce, from 0 (none) toward 1, or `nil` for the motion token's.
    package let bounce: Double?

    package init(duration: Double?, bounce: Double?) {
        self.duration = duration
        self.bounce = bounce
    }

    /// The design system's spring, from the `--spar-motion-spring-duration` and
    /// `--spar-motion-spring-bounce` tokens.
    public static let `default` = Animation(duration: nil, bounce: nil)
    /// A spring with no bounce that settles smoothly.
    public static let smooth = spring(duration: 0.5, bounce: 0)
    /// A quick spring with a little bounce.
    public static let snappy = spring(duration: 0.5, bounce: 0.15)
    /// A spring with a visible bounce.
    public static let bouncy = spring(duration: 0.5, bounce: 0.3)

    /// A spring that takes about `duration` seconds to settle, with a `bounce` from 0 (none)
    /// to just under 1; a negative bounce overdamps it.
    public static func spring(duration: Double = 0.5, bounce: Double = 0) -> Animation {
        Animation(duration: max(0, duration), bounce: min(max(bounce, -1), 0.95))
    }
}

/// The animation of the change being made, for the runtime: set by ``withAnimation(_:_:)``
/// for the writes in its closure.
package enum Transaction {
    @TaskLocal package static var animation: Animation?
}

/// Runs `body`, animating what its state changes change.
///
/// ```swift
/// Button("Details") {
///     withAnimation { showsDetails.toggle() }
/// }
/// ```
///
/// Only the writes inside `body` animate; a write next to it in the same event doesn't. Pass
/// `nil` to make the changes without animation.
@MainActor
public func withAnimation<Result>(
    _ animation: Animation? = .default, _ body: () throws -> Result
) rethrows -> Result {
    try Transaction.$animation.withValue(animation) {
        try body()
    }
}

/// How a view enters and leaves when its insertion or removal is animated.
///
/// Combine transitions with ``combined(with:)``, or give insertion and removal different ones
/// with ``asymmetric(insertion:removal:)``.
public struct AnyTransition: Hashable, Sendable {
    /// The renderer's names for the effects when the view enters.
    package let insertion: [String]
    /// The renderer's names for the effects when the view leaves.
    package let removal: [String]

    package init(insertion: [String], removal: [String]) {
        self.insertion = insertion
        self.removal = removal
    }

    private init(_ effect: String) {
        self.init(insertion: [effect], removal: [effect])
    }

    /// Fades in and out. The default.
    public static let opacity = AnyTransition("opacity")
    /// Grows in from and shrinks out to a smaller size, fading as it does.
    public static let scale = AnyTransition("scale")
    /// Slides in from the leading edge and out to the trailing edge.
    public static let slide = AnyTransition(insertion: ["move-leading"], removal: ["move-trailing"])
    /// Appears and disappears at once, though its neighbours still move.
    public static let identity = AnyTransition("identity")

    /// Slides in from and out to an edge of the view's own size.
    public static func move(edge: Edge) -> AnyTransition {
        AnyTransition("move-\(edge.transitionName)")
    }

    /// Plays this transition and `other` together.
    public func combined(with other: AnyTransition) -> AnyTransition {
        AnyTransition(
            insertion: insertion + other.insertion, removal: removal + other.removal)
    }

    /// Enters with one transition and leaves with another.
    public static func asymmetric(
        insertion: AnyTransition, removal: AnyTransition
    ) -> AnyTransition {
        AnyTransition(insertion: insertion.insertion, removal: removal.removal)
    }

    /// The value of `data-spar-transition`: each effect for both, or prefixed `in:` or `out:`.
    package var attributeValue: String {
        if insertion == removal {
            return insertion.joined(separator: " ")
        }
        return (insertion.map { "in:\($0)" } + removal.map { "out:\($0)" }).joined(separator: " ")
    }
}

extension Edge {
    fileprivate var transitionName: String {
        switch self {
        case .top: "top"
        case .leading: "leading"
        case .bottom: "bottom"
        case .trailing: "trailing"
        }
    }
}

/// Animates the changes in the modified view when `value` changes. Apply it with
/// ``View/animation(_:value:)``.
public struct AnimationModifier<Value: Equatable>: ViewModifier {
    package let animation: Animation?
    package let value: Value

    package init(animation: Animation?, value: Value) {
        self.animation = animation
        self.value = value
    }

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

/// The type-erased form of ``AnimationModifier``, for the runtime.
@MainActor
package protocol AnimationModifierProtocol {
    var animation: Animation? { get }
    var watchedValue: Any { get }
}

extension AnimationModifier: AnimationModifierProtocol {
    package var watchedValue: Any { value }
}

/// Sets how the modified view enters and leaves. Apply it with ``View/transition(_:)``.
public struct TransitionModifier: ViewModifier, Equatable {
    package let transition: AnyTransition

    package init(transition: AnyTransition) {
        self.transition = transition
    }

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

extension View {
    /// Animates the changes in this view, with `animation`, when `value` changes.
    ///
    /// ```swift
    /// VStack { ForEach(items) { ItemRow(item: $0) } }
    ///     .animation(.snappy, value: items)
    /// ```
    ///
    /// Only a change of `value` animates; other changes to the view apply at once. Its
    /// neighbours in the same container move with it. Pass `nil` to turn the animation off.
    public func animation<Value: Equatable>(
        _ animation: Animation?, value: Value
    ) -> ModifiedContent<Self, AnimationModifier<Value>> {
        modifier(AnimationModifier(animation: animation, value: value))
    }

    /// Sets how this view enters and leaves when its insertion or removal is animated.
    ///
    /// ```swift
    /// if showsBanner {
    ///     Banner().transition(.move(edge: .top).combined(with: .opacity))
    /// }
    /// ```
    ///
    /// The transition plays only for an animated change; otherwise the view appears and
    /// disappears at once. Without this modifier a view fades.
    public func transition(_ transition: AnyTransition) -> ModifiedContent<Self, TransitionModifier>
    {
        modifier(TransitionModifier(transition: transition))
    }
}
