// Package-only access to the structure of views, for SparRuntime. Apps never see these.

extension View {
    /// Whether this is a primitive view, one the runtime renders directly.
    package var isPrimitive: Bool { Body.self == Never.self }

    /// The body of a composite view, type-erased so the runtime can walk any view.
    package var erasedBody: any View { body }
}

/// A view made of a fixed sequence of children.
@MainActor
package protocol TupleViewProtocol {
    var childViews: [any View] { get }
}

extension TupleView: TupleViewProtocol {
    package var childViews: [any View] {
        var views: [any View] = []
        for child in repeat each content {
            views.append(child)
        }
        return views
    }
}

/// A view that shows one of two branches.
@MainActor
package protocol ConditionalViewProtocol {
    var activeBranch: (isTrue: Bool, view: any View) { get }
}

extension ConditionalView: ConditionalViewProtocol {
    package var activeBranch: (isTrue: Bool, view: any View) {
        switch storage {
        case .trueContent(let view): (true, view)
        case .falseContent(let view): (false, view)
        }
    }
}

/// A view that may be absent.
@MainActor
package protocol OptionalViewProtocol {
    var wrappedView: (any View)? { get }
}

extension Optional: OptionalViewProtocol where Wrapped: View {
    package var wrappedView: (any View)? { self }
}

/// A view with one child per element, each identified by an id.
@MainActor
package protocol ForEachProtocol {
    var identifiedViews: [(id: AnyHashable, view: any View)] { get }
    /// The ids alone, read again without building the views.
    var identifiers: [AnyHashable] { get }
}

extension ForEach: ForEachProtocol {
    package var identifiedViews: [(id: AnyHashable, view: any View)] {
        data.map { element in (AnyHashable(element[keyPath: id]), content(element)) }
    }

    package var identifiers: [AnyHashable] {
        data.map { AnyHashable($0[keyPath: id]) }
    }
}

/// A view with a modifier applied.
@MainActor
package protocol ModifiedContentProtocol {
    var contentView: any View { get }
    var viewModifier: any ViewModifier { get }
}

extension ModifiedContent: ModifiedContentProtocol {
    package var contentView: any View { content }
    package var viewModifier: any ViewModifier { modifier }
}

/// The placeholder for modified content inside a custom modifier's body.
@MainActor
package protocol ViewModifierContentProtocol {}

extension ViewModifierContent: ViewModifierContentProtocol {}

/// A modifier the runtime applies itself, rather than by evaluating a body.
@MainActor
package protocol BuiltinModifier {}

extension FontModifier: BuiltinModifier {}

/// A modifier that is applied only while it is active.
@MainActor
package protocol ConditionalModifierProtocol {
    var wrappedModifier: any ViewModifier { get }
    var isActive: Bool { get }
}

extension ConditionalModifier: ConditionalModifierProtocol {
    package var wrappedModifier: any ViewModifier { modifier }
}

extension ViewModifier {
    /// The body of a custom modifier, with the placeholder standing for the modified content.
    package var erasedBody: any View { body(content: ViewModifierContent<Self>()) }
}

/// The direction a stack lays out its children.
package enum StackAxis: Sendable {
    case vertical, horizontal
}

/// A ``VStack`` or ``HStack``.
@MainActor
package protocol StackProtocol {
    var axis: StackAxis { get }
    /// The alignment across the axis: `leading`, `center`, `trailing`, `top` or `bottom`.
    var crossAlignment: String { get }
    var stackSpacing: Double? { get }
    var stackContent: any View { get }
}

extension VStack: StackProtocol {
    package var axis: StackAxis { .vertical }
    package var crossAlignment: String {
        switch alignment {
        case .leading: "leading"
        case .center: "center"
        case .trailing: "trailing"
        }
    }
    package var stackSpacing: Double? { spacing }
    package var stackContent: any View { content }
}

extension HStack: StackProtocol {
    package var axis: StackAxis { .horizontal }
    package var crossAlignment: String {
        switch alignment {
        case .top: "top"
        case .center: "center"
        case .bottom: "bottom"
        }
    }
    package var stackSpacing: Double? { spacing }
    package var stackContent: any View { content }
}

/// A ``Button`` of any label type.
@MainActor
package protocol ButtonProtocol {
    var labelView: any View { get }
    var buttonAction: @MainActor () -> Void { get }
}

extension Button: ButtonProtocol {
    package var labelView: any View { label }
    package var buttonAction: @MainActor () -> Void { action }
}
