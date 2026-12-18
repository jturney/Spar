import SparCore

/// The attribute that marks a target of a scroll view's `scrollPosition(id:anchor:)`, whose
/// value is the key the page reports it by ("Scroll position" in `docs/protocol.md`).
let scrollTargetAttribute = "data-spar-scroll-target"

/// The attribute on a scroll view that has `scrollPosition(id:anchor:)`: the anchor as two
/// fractions, across then down.
let scrollPositionAttribute = "data-spar-scroll-position"

/// The event the page sends, on the scroll view, with the key of the target at its anchor, or
/// nothing when no target is before it.
let scrollPositionEvent = "spar-scrollposition"

/// One `scrollPosition(id:anchor:)`: the modifier as last rendered, and what the page and the
/// binding last agreed on. The graph keeps one on the modifier's node for as long as it is
/// mounted, and passes it down as the context of the views that may be its targets.
@MainActor
final class ScrollPositionScope {
    /// The modifier as last rendered.
    var modifier: any ScrollPositionProtocol
    /// Whether `synced` has a value yet.
    var hasSynced = false
    /// The id the page last reported, or Swift last scrolled to. The binding holding it needs no
    /// scroll, so a value the page reported never scrolls back.
    var synced: AnyHashable?

    /// Keys the page reports targets by, one for each id seen. A key outlives its view so a
    /// report that crosses its removal still means something.
    private var keys: [AnyHashable: String] = [:]
    private var identities: [String: AnyHashable] = [:]

    init(_ modifier: any ScrollPositionProtocol) {
        self.modifier = modifier
    }

    /// The key to mark a view with this id by, or `nil` when the id is not of the binding's
    /// type, so the view is not a target.
    func key(for identity: AnyHashable) -> String? {
        guard modifier.accepts(identity) else { return nil }
        if let key = keys[identity] { return key }
        let key = String(keys.count)
        keys[identity] = key
        identities[key] = identity
        return key
    }

    /// The id a key was made for.
    func identity(forKey key: String) -> AnyHashable? { identities[key] }

    /// The attributes and handler of the modifier, for the scroll view below it.
    func effect() -> ModifierEffect {
        let point = modifier.anchorPoint
        let across = Self.fraction(point.x)
        let down = Self.fraction(point.y)
        return ModifierEffect(
            attributes: [scrollPositionAttribute: .string("\(across) \(down)")],
            actions: [
                scrollPositionEvent: { [self] payload in
                    guard let value = payload.value else { return }
                    reported(key: value)
                }
            ])
    }

    /// Takes what the page reported: a key, or an empty one for no target. A key that names
    /// nothing, as of a target that was never one, is ignored.
    func reported(key: String) {
        if key.isEmpty {
            hasSynced = true
            synced = nil
            modifier.report(nil)
        } else if let identity = identities[key], modifier.accepts(identity) {
            // Before the binding changes, so the render it causes sees the value as the page's.
            hasSynced = true
            synced = identity
            modifier.report(identity)
        }
    }

    /// A fraction as the page reads it: finite, and within the scroll view.
    private static func fraction(_ value: Double) -> Double {
        value.isFinite ? min(max(value, 0), 1) : 0
    }

    /// The alignment `scrollIntoView` takes that is closest to a fraction of the scroll view.
    static func alignment(for fraction: Double) -> String {
        let clamped = Self.fraction(fraction)
        return clamped < 0.25 ? "start" : clamped > 0.75 ? "end" : "center"
    }
}
