#if os(Linux)
    import CGtk
    import Foundation
    import Observation
    import SparCore
    import SparRuntime
    import Testing

    @testable import SparHostGTK
    @testable import SparNative

    @MainActor
    @Observable
    final class Mailbox {
        var selected: Int?
        var showsHidden = false
        var sent = 0
    }

    private struct MailCommands: Commands {
        let mailbox: Mailbox

        var body: some Commands {
            CommandMenu("Mail") {
                Button("Send") { mailbox.sent += 1 }
                    .keyboardShortcut("d", modifiers: [.command, .shift])
                    .disabled(mailbox.selected == nil)
                Toggle("Show Hidden", isOn: Bindable(mailbox).showsHidden)
            }
        }
    }

    /// The menu bar as GTK sees it: a registered application's menu model and actions.
    @MainActor
    @Suite(.serialized, .timeLimit(.minutes(1)))
    struct GtkMenuTests {
        private let application: UnsafeMutableRawPointer
        private let mailbox = Mailbox()
        private let bar: GtkMenuBar

        init() throws {
            GtkMainThread.start()
            application = try #require(
                spar_application_new("dev.spar.tests.menus\(UInt32.random(in: 0...UInt32.max))"))
            #expect(spar_application_register(application) != 0, "the session bus is missing")
            let mailbox = mailbox
            bar = GtkMenuBar(
                application: application, appName: "Post",
                commandSources: [{ MailCommands(mailbox: mailbox) }])
        }

        /// Runs GTK's and the main actor's work until `condition` holds.
        private func pump(_ what: String, until condition: () -> Bool) async {
            let deadline = Date().addingTimeInterval(10)
            while Date() < deadline, !condition() {
                GtkMainThread.iterate("waiting for \(what.prefix(100))")
                try? await Task.sleep(for: .milliseconds(10))
            }
            #expect(condition(), "timed out waiting for \(what)")
        }

        private func take(_ raw: UnsafeMutablePointer<CChar>?) -> String? {
            guard let raw else { return nil }
            defer { g_free(raw) }
            return String(cString: raw)
        }

        /// The bar's menus: each title, with its items' labels and actions, in order.
        private func menus() -> [(title: String, items: [(label: String, action: String)])] {
            guard let model = spar_application_menubar(application) else { return [] }
            var result: [(String, [(String, String)])] = []
            for menu in 0..<spar_menu_model_count(model) {
                let title = take(spar_menu_model_string(model, menu, "label")) ?? ""
                var items: [(String, String)] = []
                if let submenu = spar_menu_model_link(model, menu, "submenu") {
                    for section in 0..<spar_menu_model_count(submenu) {
                        guard let entries = spar_menu_model_link(submenu, section, "section")
                        else { continue }
                        for item in 0..<spar_menu_model_count(entries) {
                            items.append(
                                (
                                    take(spar_menu_model_string(entries, item, "label")) ?? "",
                                    take(spar_menu_model_string(entries, item, "action")) ?? ""
                                ))
                        }
                        spar_object_unref(entries)
                    }
                    spar_object_unref(submenu)
                }
                result.append((title, items))
            }
            return result
        }

        private func action(_ label: String) -> String? {
            menus().flatMap(\.items).first { $0.label == label }?.action
        }

        @Test func theMenusFollowLinuxsConventions() throws {
            let shown = menus()
            #expect(shown.map(\.title) == ["File", "Edit", "Mail", "Help"])
            #expect(shown[0].items.map(\.label) == ["Close", "Quit"])
            #expect(shown[1].items.map(\.label).contains("Select All"))
            #expect(shown[2].items.map(\.label) == ["Send", "Show Hidden"])
            #expect(shown[3].items.map(\.label) == ["About Post"])
            let quit = try #require(action("Quit"))
            #expect(take(spar_application_accelerator(application, quit)) == "<Control>q")
            let send = try #require(action("Send"))
            // GTK may store an accelerator's modifiers in its own order.
            let accelerator = take(spar_application_accelerator(application, send)) ?? ""
            #expect(accelerator.contains("<Control>") && accelerator.contains("<Shift>"))
            #expect(accelerator.hasSuffix(">d") && !accelerator.contains("<Alt>"))
        }

        @Test func enabledStatesAndCheckmarksFollowTheModelAndActionsRunTheCommands() async throws {
            let send = try #require(action("Send")).replacingOccurrences(of: "app.", with: "")
            #expect(spar_application_action_enabled(application, send) == 0, "nothing is selected")
            mailbox.selected = 3
            await pump("Send to be enabled") {
                spar_application_action_enabled(application, send) != 0
            }
            spar_application_activate_action(application, send)
            #expect(mailbox.sent == 1)

            let hidden = try #require(action("Show Hidden")).replacingOccurrences(
                of: "app.", with: "")
            #expect(spar_application_action_on(application, hidden) == 0)
            spar_application_activate_action(application, hidden)
            #expect(mailbox.showsHidden)
            await pump("the checkmark") { spar_application_action_on(application, hidden) != 0 }
        }

        @Test func shortcutsBecomeAcceleratorsWithControlForCommand() {
            #expect(GtkMenuBar.accelerator(KeyboardShortcut("s")) == "<Control>s")
            #expect(GtkMenuBar.accelerator(KeyboardShortcut("[")) == "<Control>bracketleft")
            #expect(
                GtkMenuBar.accelerator(KeyboardShortcut(.leftArrow, modifiers: .option))
                    == "<Alt>Left")
            #expect(
                GtkMenuBar.accelerator(
                    KeyboardShortcut("l", modifiers: [.control, .option, .command]))
                    == "<Control><Shift><Alt>l")
        }
    }
#endif
