// Package-only hooks the runtime uses to record what each body reads. Apps never see these.

/// Receives the reads made while the runtime evaluates one node.
@MainActor
package protocol DependencyReader: AnyObject {
    /// A ``State`` was read; `source` is its long-lived box.
    func didRead(_ source: AnyObject)
    /// An ``Environment`` property was read.
    func didReadEnvironment(_ keyPath: AnyKeyPath)
}

/// Where reads are reported. The runtime sets ``reader`` while it evaluates a node, on the
/// main actor and synchronously, so one runtime's evaluation never overlaps another's.
@MainActor
package enum Tracking {
    package static var reader: (any DependencyReader)?
}

/// Whether two values are equal, for values whose type is `Equatable`; `false` otherwise.
package func valuesEqual(_ lhs: Any, _ rhs: Any) -> Bool {
    guard let lhs = lhs as? any Equatable else { return false }
    return lhs.isEqual(to: rhs)
}

extension Equatable {
    fileprivate func isEqual(to other: Any) -> Bool {
        guard let other = other as? Self else { return false }
        return self == other
    }
}

/// A ``State`` property, with its type erased, so the runtime can keep its storage.
@MainActor
package protocol StateProperty {
    /// The box this value of the view was created with.
    var erasedBox: AnyObject { get }
    /// Points this property at the view's long-lived box.
    func link(to persistent: AnyObject)
}

/// The long-lived storage behind ``State``, with its type erased.
@MainActor
package protocol PersistentStateBox: AnyObject {
    /// Called after a write that changed the value.
    var onWrite: (@MainActor () -> Void)? { get set }
}

/// An ``Environment`` property, with its type erased, so the runtime can give it its values.
@MainActor
package protocol EnvironmentProperty {
    func inject(_ values: EnvironmentValues)
}

/// A built-in modifier that sets an environment value for its content.
@MainActor
package protocol EnvironmentWriting {
    var environmentKeyPath: AnyKeyPath { get }
    var environmentValue: Any { get }
    func apply(to values: inout EnvironmentValues)
}
