/// Which development checks the runtime runs.
///
/// Development checks look for mistakes that compile and run but quietly lose state, such as
/// `ForEach` ids that change on every update. They cost time on every update, so release builds
/// skip them by default.
public enum RuntimeDiagnostics: Sendable {
    /// Run the development checks and report what they find as warnings.
    case development
    /// Skip the development checks. Warnings about errors that happened, such as duplicate
    /// `ForEach` ids, are still reported.
    case off

    /// ``development`` in debug builds of Spar and ``off`` in release builds.
    public static var forThisBuild: RuntimeDiagnostics {
        #if DEBUG
            .development
        #else
            .off
        #endif
    }
}
