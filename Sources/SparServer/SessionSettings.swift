// Where a session keeps its user's `AppStorage` values.

#if !os(WASI) && !os(Windows)
    import Foundation
    import SparApp
    import SparNative

    @MainActor
    enum SessionSettings {
        /// The backend for a session of `user`: their own file in `directory`, or memory for the
        /// session when the server has no directory, when the user is anonymous (who can't be
        /// told apart, so must not share a file), or when no safe file name can be made of their
        /// id.
        static func backend(for user: ServerUser, in directory: URL?) -> any SettingsStorage {
            guard let directory, user.id != ServerUser.anonymous.id else {
                return SettingsFile(file: nil)
            }
            guard let file = SettingsFile.userFile(in: directory, userID: user.id) else {
                StandardError.write(
                    "[Spar] warning: a user's id is too long to name a settings file; "
                        + "their settings last for this session only\n")
                return SettingsFile(file: nil)
            }
            return SettingsFile(file: file)
        }
    }
#endif
