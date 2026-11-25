/// Runs code as the modified view appears and disappears, or runs a task for as long as it's
/// mounted. Apply it with ``View/onAppear(perform:)``, ``View/onDisappear(perform:)``,
/// ``View/task(priority:_:)`` or ``View/task(id:priority:_:)``.
public struct LifecycleModifier: ViewModifier {
    package enum Kind {
        case appear(@MainActor () -> Void)
        case disappear(@MainActor () -> Void)
        /// A task, and the id that restarts it when it changes; `nil` for a task without one.
        case task(id: (any Equatable)?, priority: TaskPriority, @MainActor () async -> Void)
    }

    package let kind: Kind

    /// Lifecycle modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

extension View {
    /// Runs `action` once this view's elements are in the page: after the frame that inserts
    /// them, so the action can count on them, and in mount order, parents first.
    public func onAppear(
        perform action: @escaping @MainActor () -> Void
    ) -> ModifiedContent<Self, LifecycleModifier> {
        modifier(LifecycleModifier(kind: .appear(action)))
    }

    /// Runs `action` after the frame that removes this view, whether it was removed or
    /// replaced because its identity changed.
    public func onDisappear(
        perform action: @escaping @MainActor () -> Void
    ) -> ModifiedContent<Self, LifecycleModifier> {
        modifier(LifecycleModifier(kind: .disappear(action)))
    }

    /// Runs `action` as a task while this view is mounted: it starts when the view appears and
    /// is cancelled when the view is removed.
    ///
    /// ```swift
    /// RecordList(model: model)
    ///     .task { await model.load() }
    /// ```
    ///
    /// The task runs on the main actor. Writes it makes after its view is gone change nothing.
    public func task(
        priority: TaskPriority = .userInitiated, _ action: @escaping @MainActor () async -> Void
    ) -> ModifiedContent<Self, LifecycleModifier> {
        modifier(LifecycleModifier(kind: .task(id: nil, priority: priority, action)))
    }

    /// Runs `action` as a task while this view is mounted, and starts it again, cancelling the
    /// one before, whenever `id` changes to a value that isn't equal to the last.
    ///
    /// Cancellation is asynchronous: the old task may still be finishing, for example in a
    /// `catch` for `CancellationError`, when the new one starts.
    ///
    /// ```swift
    /// RecordDetail(model: model)
    ///     .task(id: record.id) { await model.load(record.id) }
    /// ```
    public func task<ID: Equatable>(
        id: ID, priority: TaskPriority = .userInitiated,
        _ action: @escaping @MainActor () async -> Void
    ) -> ModifiedContent<Self, LifecycleModifier> {
        modifier(LifecycleModifier(kind: .task(id: id, priority: priority, action)))
    }
}
