/// Decides when the runtime's update passes run.
///
/// The runtime asks for a frame when something becomes dirty and asks again only after the
/// frame has run, so changes made in one turn are applied together in one pass.
@MainActor
public protocol FrameScheduler: AnyObject {
    /// Arranges for `run` to be called once, soon, on the main actor.
    func requestFrame(_ run: @escaping @MainActor () -> Void)
}

/// Runs each frame in a main-actor task, after the current turn finishes.
@MainActor
public final class TaskFrameScheduler: FrameScheduler {
    /// Creates the scheduler.
    public init() {}

    /// Schedules `run` in a new main-actor task.
    public func requestFrame(_ run: @escaping @MainActor () -> Void) {
        Task { @MainActor in run() }
    }
}

/// Runs frames only when asked, for tests that control time.
@MainActor
public final class ManualFrameScheduler: FrameScheduler {
    private var pending: [@MainActor () -> Void] = []

    /// Creates the scheduler.
    public init() {}

    /// Whether a frame has been requested and not run.
    public var hasPendingFrame: Bool { !pending.isEmpty }

    /// Holds `run` until ``runPendingFrames()``.
    public func requestFrame(_ run: @escaping @MainActor () -> Void) {
        pending.append(run)
    }

    /// Runs every requested frame, including ones requested while running.
    public func runPendingFrames() {
        while !pending.isEmpty {
            let frames = pending
            pending = []
            for frame in frames {
                frame()
            }
        }
    }
}
