// Open and save dialogs on Linux, through GTK's GtkFileDialog: the desktop's file chooser portal
// when there is one, and GTK's own chooser otherwise.

#if os(Linux)
    import CGtk
    import Foundation

    /// Asks the user for files to open, or where to save, in a dialog over a window.
    @MainActor
    enum GtkFileDialogs {
        /// A dialog that's showing, and who's waiting for its answer.
        private struct Pending {
            let dialog: UnsafeMutableRawPointer
            let kind: Int32
            let done: CheckedContinuation<[String], Never>
        }

        /// Each dialog that's showing, by the number its callback carries.
        private static var pending: [Int: Pending] = [:]
        private static var nextNumber = 1

        /// The files the user chose to open; none when they cancelled.
        ///
        /// - Parameters:
        ///   - types: The file name extensions allowed, such as `"json"`; empty allows any file.
        static func open(
            over window: UnsafeMutableRawPointer?, types: [String], allowsMultiple: Bool
        ) async -> [String] {
            let kind = Int32(allowsMultiple ? SPAR_DIALOG_OPEN_MULTIPLE : SPAR_DIALOG_OPEN)
            return await show(kind: kind, over: window, types: types, name: "")
        }

        /// Where the user chose to save, or `nil` when they cancelled.
        static func save(
            over window: UnsafeMutableRawPointer?, name: String, types: [String]
        ) async -> String? {
            await show(kind: Int32(SPAR_DIALOG_SAVE), over: window, types: types, name: name).first
        }

        private static func show(
            kind: Int32, over window: UnsafeMutableRawPointer?, types: [String], name: String
        ) async -> [String] {
            let suffixes = types.map { $0.hasPrefix(".") ? String($0.dropFirst()) : $0 }
            let filterName = suffixes.map { "*.\($0)" }.joined(separator: ", ")
            let made = withCStrings(suffixes) { pointers in
                spar_file_dialog_new(pointers, Int32(suffixes.count), filterName, name)
            }
            guard let dialog = made else { return [] }
            return await withCheckedContinuation { done in
                let number = nextNumber
                nextNumber += 1
                pending[number] = Pending(dialog: dialog, kind: kind, done: done)
                spar_file_dialog_show(
                    dialog, window, kind, unsafeBitCast(finished, to: GCallback.self),
                    UnsafeMutableRawPointer(bitPattern: number))
            }
        }

        private static let finished:
            @convention(c) (
                UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?
            ) -> Void = { _, result, data in
                // Addresses, which are Sendable, into the main actor.
                let number = Int(bitPattern: data)
                let resultAddress = result.map { UInt(bitPattern: $0) }
                MainActor.assumeIsolated {
                    guard let entry = pending.removeValue(forKey: number) else { return }
                    let chosen = spar_file_dialog_finish(
                        entry.dialog,
                        resultAddress.flatMap { UnsafeMutableRawPointer(bitPattern: $0) },
                        entry.kind)
                    var paths: [String] = []
                    for index in 0..<Int(spar_strv_length(chosen)) {
                        if let path = chosen?[index] {
                            paths.append(String(cString: path))
                        }
                    }
                    spar_strv_free(chosen)
                    spar_object_unref(entry.dialog)
                    entry.done.resume(returning: paths)
                }
            }
    }
#endif
