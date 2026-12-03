// A menu bar item on Windows: an icon in the notification area and, when the user selects it, a
// popup beside the icon that holds a page of the app's.

#if os(Windows)
    import CWebView2
    import Foundation
    import SparCore
    import SparNative
    import SparRuntime

    /// A rectangle in screen pixels, as the shell reports where a tray icon is.
    package struct TrayRect: Equatable, Sendable {
        package var left: Int
        package var top: Int
        package var right: Int
        package var bottom: Int

        package init(left: Int, top: Int, right: Int, bottom: Int) {
            self.left = left
            self.top = top
            self.right = right
            self.bottom = bottom
        }
    }

    /// An icon for the notification area: made from the app's PNG, or the system's default
    /// application icon.
    package final class TrayIcon {
        /// The `HICON`.
        package let handle: UnsafeMutableRawPointer?
        /// Whether it's the system's default icon, which isn't freed, because the image couldn't
        /// be used.
        package let isDefault: Bool
        /// Whether it was tinted for a light taskbar (black) and not a dark one (white).
        package let isLight: Bool
        /// The PNG it was made from, so it can be made again when the taskbar's theme changes.
        private let png: Data?
        /// The side of its square, in pixels.
        package let size: Int

        private init(
            handle: UnsafeMutableRawPointer?, isDefault: Bool, isLight: Bool = false,
            png: Data? = nil, size: Int = 0
        ) {
            self.handle = handle
            self.isDefault = isDefault
            self.isLight = isLight
            self.png = png
            self.size = size
        }

        /// The same picture tinted for the other kind of taskbar: `nil` when the icon is the
        /// default one or Windows can't make it.
        package func tinted(light: Bool) -> TrayIcon? {
            guard let png, !isDefault else { return nil }
            return Self.make(png, size: size, light: light)
        }

        private static func make(_ data: Data, size: Int, light: Bool) -> TrayIcon? {
            let handle = data.withUnsafeBytes {
                spar_icon_from_png($0.baseAddress, $0.count, Int32(size), light ? 1 : 0)
            }
            guard let handle else { return nil }
            return TrayIcon(
                handle: handle, isDefault: false, isLight: light, png: data, size: size)
        }

        /// The icon's pixels as blue, green, red and alpha bytes, premultiplied, row by row from
        /// the top; empty when Windows can't read them.
        package func pixels() -> [UInt8] {
            guard !isDefault, size > 0 else { return [] }
            var bytes = [UInt8](repeating: 0, count: size * size * 4)
            let read = bytes.withUnsafeMutableBufferPointer {
                spar_icon_read(handle, Int32(size), $0.baseAddress)
            }
            return read != 0 ? bytes : []
        }

        deinit {
            if !isDefault {
                spar_icon_destroy(handle)
            }
        }

        /// The system's default application icon.
        package static func standard() -> TrayIcon {
            TrayIcon(handle: spar_icon_default(), isDefault: true)
        }

        /// The icon for the PNG `name` names in the app's `Assets`: the `@2x` file where the
        /// display's scale is 150% or more, and otherwise the 1x file, scaled to the size the
        /// notification area uses, fitted in the square and tinted white for a dark taskbar and
        /// black for a light one (`light`), as a template image is. `nil` when there's no such
        /// file or Windows can't read it.
        @MainActor
        package static func load(_ name: String, from assets: AppAssets?, light: Bool) -> TrayIcon?
        {
            guard name.lowercased().hasSuffix(".png"), let assets else { return nil }
            var files: [URL] = []
            if spar_win_scale() >= 1.5, let sharper = assets.highResolutionFile(for: name) {
                files.append(sharper)
            }
            if let file = assets.file(named: name) {
                files.append(file)
            }
            let size = Int32(spar_icon_size())
            for file in files {
                guard let data = try? Data(contentsOf: file), !data.isEmpty else { continue }
                if let icon = make(data, size: Int(size), light: light) {
                    return icon
                }
            }
            return nil
        }
    }

    /// Where a menu bar item's icon sits: the shell's notification area, or, in tests, nothing on
    /// the screen.
    @MainActor
    package protocol TrayShell: AnyObject {
        /// Puts the icon in the notification area, and returns whether the shell took it.
        func add(window: UnsafeMutableRawPointer, id: UInt32, tip: String, icon: TrayIcon) -> Bool
        /// Takes the icon out.
        func remove(window: UnsafeMutableRawPointer, id: UInt32)
        /// Where the icon is, if the shell says.
        func rect(of window: UnsafeMutableRawPointer, id: UInt32) -> TrayRect?
        /// Changes the icon and tooltip of an icon already added, and returns whether the shell
        /// took it.
        func modify(window: UnsafeMutableRawPointer, id: UInt32, tip: String, icon: TrayIcon)
            -> Bool
        /// Whether the taskbar is light, which decides the color of a template icon.
        var usesLightTaskbar: Bool { get }
    }

    /// The shell's notification area.
    @MainActor
    package final class SystemTrayShell: TrayShell {
        package init() {}

        package func add(
            window: UnsafeMutableRawPointer, id: UInt32, tip: String, icon: TrayIcon
        ) -> Bool {
            spar_tray_add(window, id, tip, icon.handle) != 0
        }

        package func remove(window: UnsafeMutableRawPointer, id: UInt32) {
            spar_tray_remove(window, id)
        }

        package func modify(
            window: UnsafeMutableRawPointer, id: UInt32, tip: String, icon: TrayIcon
        ) -> Bool {
            spar_tray_modify(window, id, tip, icon.handle) != 0
        }

        package var usesLightTaskbar: Bool { spar_taskbar_is_light() != 0 }

        package func rect(of window: UnsafeMutableRawPointer, id: UInt32) -> TrayRect? {
            var left: Int32 = 0
            var top: Int32 = 0
            var right: Int32 = 0
            var bottom: Int32 = 0
            guard spar_tray_rect(window, id, &left, &top, &right, &bottom) != 0 else {
                return nil
            }
            return TrayRect(left: Int(left), top: Int(top), right: Int(right), bottom: Int(bottom))
        }
    }

    /// A notification area that shows nothing: what an app runs with under test, so no icon
    /// appears on the screen of the machine running it, and one that works without Explorer. It
    /// records what the shell would have been given.
    @MainActor
    package final class RecordingTrayShell: TrayShell {
        /// How many times an icon was added, including after the taskbar was created again.
        package private(set) var adds = 0
        /// How many times an icon was removed.
        package private(set) var removes = 0
        /// Whether an icon is in the notification area now.
        package private(set) var isAdded = false
        /// The tooltip of the icon last added.
        package private(set) var tip = ""
        /// The icon last added.
        package private(set) var icon: TrayIcon?
        /// How many times the icon was changed in place.
        package private(set) var modifies = 0
        /// Whether the taskbar is light, as a test sets it.
        package var usesLightTaskbar = false
        /// Where the shell says the icon is.
        package var anchor = TrayRect(left: 1000, top: 740, right: 1016, bottom: 756)

        package init() {}

        /// Forgets the icon, as the shell does when Explorer restarts.
        package func loseIcons() {
            isAdded = false
        }

        package func add(
            window: UnsafeMutableRawPointer, id: UInt32, tip: String, icon: TrayIcon
        ) -> Bool {
            adds += 1
            isAdded = true
            self.tip = tip
            self.icon = icon
            return true
        }

        package func modify(
            window: UnsafeMutableRawPointer, id: UInt32, tip: String, icon: TrayIcon
        ) -> Bool {
            modifies += 1
            self.tip = tip
            self.icon = icon
            return isAdded
        }

        package func remove(window: UnsafeMutableRawPointer, id: UInt32) {
            removes += 1
            isAdded = false
        }

        package func rect(of window: UnsafeMutableRawPointer, id: UInt32) -> TrayRect? {
            anchor
        }
    }

    /// A borderless window that holds a page of its own and is shown beside a tray icon.
    @MainActor
    package final class Win32Popup {
        package let page: Win32Page
        /// The `HWND`.
        package let handle: UnsafeMutableRawPointer
        /// Called when the popup stops being the active window, or is asked to close.
        package var onDeactivate: (@MainActor () -> Void)?
        /// How long after the popup was deactivated to a window of another process or thread the
        /// foreground window is looked at, once the activation has settled.
        package static var settleDelay: Duration = .milliseconds(100)
        /// The window the user is working in now; tests stand in for it.
        package var foregroundWindow: () -> UnsafeMutableRawPointer? = {
            spar_foreground_window()
        }
        /// The id of the process of the popup's web view, whose lists and menus are windows of
        /// their own; tests stand in for it.
        package var browserProcess: () -> UInt32 = { 0 }
        /// How many file dialogs the popup has open.
        package private(set) var dialogDepth = 0
        private let number: Int
        private var isClosed = false

        /// Each popup, by the number its procedure carries.
        private static var popups: [Int: Win32Popup] = [:]
        private static var nextNumber = 1

        /// Makes a hidden popup showing `root`, and starts its page. `nil` when Windows can't
        /// make the window.
        package init?(
            plugins: [any FrameworkPlugin.Type], extensions: DesktopExtensions?, userData: URL,
            appAssets: AppAssets?, openURL: OpenURLService? = nil, root: any View
        ) {
            number = Self.nextNumber
            Self.nextNumber += 1
            guard
                let handle = spar_popup_new(
                    Self.procedure, UnsafeMutableRawPointer(bitPattern: number))
            else {
                StandardError.write(
                    "[Spar] warning: Windows couldn't make a popup: \(String(cString: spar_wv2_error()))\n"
                )
                return nil
            }
            self.handle = handle
            page = Win32Page(
                server: PageServer(
                    focusedValues: FocusedValueStore(), plugins: plugins, extensions: extensions,
                    appAssets: appAssets, openURL: openURL, makeRoot: { root }),
                window: handle, userData: userData)
            browserProcess = { [page] in page.browserProcess }
            Self.popups[number] = self
            page.load()
        }

        /// Whether the window is shown.
        package var isVisible: Bool { spar_win_is_visible(handle) != 0 }

        /// The window's outer rectangle in screen pixels.
        package var bounds: TrayRect? {
            var x: Int32 = 0
            var y: Int32 = 0
            var width: Int32 = 0
            var height: Int32 = 0
            guard spar_win_bounds(handle, &x, &y, &width, &height) != 0 else { return nil }
            return TrayRect(
                left: Int(x), top: Int(y), right: Int(x) + Int(width), bottom: Int(y) + Int(height)
            )
        }

        /// The size of the window's client area in pixels.
        package var clientSize: (width: Int, height: Int) {
            var width: Int32 = 0
            var height: Int32 = 0
            spar_win_client_size(handle, &width, &height)
            return (Int(width), Int(height))
        }

        /// How many pixels a point is where the window is.
        package var scale: Double { spar_win_scale_of(handle) }

        /// Gives the window the client size `size` in points and puts it beside `anchor`, and
        /// shows it if `show` is true.
        package func place(beside anchor: TrayRect, size: Size, show: Bool) {
            spar_popup_place(
                handle, Int32(clamping: anchor.left), Int32(clamping: anchor.top),
                Int32(clamping: anchor.right), Int32(clamping: anchor.bottom), size.width,
                size.height, show ? 1 : 0)
        }

        /// Gives the window the keyboard focus, so it hears when the user goes elsewhere.
        package func activate() {
            spar_win_focus(handle)
        }

        package func hide() {
            spar_popup_hide(handle)
        }

        /// Whether `window` is the popup, one it owns, or one of its web view's process: a list
        /// the page opened, or a dialog. Activating it isn't the user going elsewhere.
        package func owns(_ window: UnsafeMutableRawPointer?) -> Bool {
            spar_popup_owns(handle, window, browserProcess()) != 0
        }

        /// Runs `body`, a file dialog over the popup, with the popup staying shown, and gives the
        /// popup the focus again when it's done.
        package func withDialog<T>(_ body: () -> T) -> T {
            dialogDepth += 1
            defer {
                dialogDepth -= 1
                if dialogDepth == 0, isVisible, !isClosed { activate() }
            }
            return body()
        }

        /// Asks for files to open, in the system's dialog over the popup; none when the user
        /// cancels.
        package func openPanel(types: [String], allowsMultiple: Bool) -> [String] {
            withDialog {
                Win32FileDialogs.show(
                    over: handle, save: false, multiple: allowsMultiple, types: types, name: "")
            }
        }

        /// Asks where to save, in the system's dialog over the popup; `nil` when the user
        /// cancels.
        package func savePanel(name: String, types: [String]) -> String? {
            withDialog {
                Win32FileDialogs.show(
                    over: handle, save: true, multiple: false, types: types, name: name)
            }.first
        }

        /// The popup stopped being the active window, and `next` is the window that became
        /// active. It stays open when that is a window of its own or its web view's, such as a
        /// list or a dialog, or while a file dialog is up, and closes when the user went
        /// elsewhere. When `next` is `nil` the window belongs to another thread or process, so
        /// once the activation has settled the foreground window says where the user went.
        fileprivate func deactivated(to next: UnsafeMutableRawPointer?) {
            guard dialogDepth == 0, !isClosed else { return }
            if let next {
                if !owns(next) { onDeactivate?() }
                return
            }
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: Self.settleDelay)
                guard let self, !isClosed, dialogDepth == 0, isVisible else { return }
                if !owns(foregroundWindow()) { onDeactivate?() }
            }
        }

        /// Closes the window at once and stops serving its page.
        package func close() {
            guard !isClosed else { return }
            spar_win_destroy(handle)
        }

        private func finish() {
            guard !isClosed else { return }
            isClosed = true
            Self.popups[number] = nil
            page.close()
        }

        private static let procedure:
            @convention(c) (
                UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UInt32, UInt, Int,
                UnsafeMutablePointer<Int32>?
            ) -> Int = { context, _, message, wparam, lparam, handled in
                let number = Int(bitPattern: context)
                let answer = MainActor.assumeIsolated { () -> Int? in
                    guard let popup = popups[number] else { return nil }
                    switch message {
                    case UInt32(SPAR_WM_SIZE):
                        popup.page.fit()
                    case UInt32(SPAR_WM_SETFOCUS):
                        popup.page.focus()
                    case UInt32(SPAR_WM_ACTIVATE):
                        // The low word is WA_INACTIVE (0) when the window stops being active.
                        // lparam is the window being activated, `nil` when it belongs to another
                        // thread or process.
                        if wparam & 0xFFFF == 0 {
                            popup.deactivated(to: UnsafeMutableRawPointer(bitPattern: lparam))
                        }
                    case UInt32(SPAR_WM_CLOSE):
                        // A close from the keyboard hides the popup; the item owns its life.
                        popup.onDeactivate?()
                        return 0
                    case UInt32(SPAR_WM_DESTROY):
                        popup.finish()
                    default:
                        break
                    }
                    return nil
                }
                guard let answer else { return 0 }
                handled?.pointee = 1
                return answer
            }
    }

    /// One menu bar item of the app: its icon in the notification area, and the popup with a
    /// page of its own.
    ///
    /// The page's runtime starts when the item is inserted and lives until it's removed, so the
    /// popup opens at once and keeps its state while it's hidden. The popup is as wide as the
    /// content makes itself and as tall as the content is, which the page reports through the
    /// `resize` event of an element behind the content (`docs/desktop.md`).
    @MainActor
    package final class Win32MenuBarExtraItem {
        /// The size a popup has until the page has reported the content's size, in points.
        package static let initialSize = Size(width: 320, height: 200)
        /// The least height a popup has, in points, so an empty page doesn't close it up.
        package static let minimumHeight: Double = 1
        /// How long after the user's click on the icon dismissed the popup that a selection of
        /// the icon is taken for that same click, and ignored, so the click doesn't open it again.
        package static var clickGuard: Duration = .milliseconds(500)
        private static let trayID: UInt32 = 1

        package let title: String
        package let imageName: String
        package let shell: any TrayShell
        package let popup: Win32Popup
        /// The hidden window that owns the icon and hears its messages.
        package let trayHandle: UnsafeMutableRawPointer
        package private(set) var icon: TrayIcon
        /// The size the page reported for its content, once it has.
        package private(set) var measuredSize: Size?
        /// Whether the popup is open.
        package private(set) var isOpen = false
        /// Whether the shell has the icon now.
        package private(set) var isIconAdded = false
        private var anchor: TrayRect?
        private var ignoresSelectionUntil: ContinuousClock.Instant?
        private let number: Int

        /// Each item, by the number its tray window's procedure carries.
        private static var items: [Int: Win32MenuBarExtraItem] = [:]
        private static var nextNumber = 1

        /// Puts the item's icon in the notification area, and starts the page. `nil` when
        /// Windows can't make the item's windows.
        package init?(
            extra: any MenuBarExtraProtocol, application: Win32DesktopApplication,
            shell: any TrayShell
        ) {
            title = extra.extraTitle
            imageName = extra.extraImage
            self.shell = shell
            number = Self.nextNumber
            Self.nextNumber += 1
            guard
                let tray = spar_tray_window_new(
                    Self.procedure, UnsafeMutableRawPointer(bitPattern: number))
            else {
                StandardError.write(
                    "[Spar] warning: Windows couldn't make a window for the menu bar item \(extra.extraTitle): \(String(cString: spar_wv2_error()))\n"
                )
                return nil
            }
            let owner = ExtraOwner()
            let content = extra.makeExtraView()
            let quit = application.quitAction
            let openURL = application.openURL
            guard
                let popup = Win32Popup(
                    plugins: application.plugins, extensions: application.extensions,
                    userData: application.userData, appAssets: application.appAssets,
                    openURL: openURL,
                    root: withExtraEnvironment(
                        content, application: application, openURL: openURL, quit: quit,
                        close: { owner.item?.close() },
                        openPanel: { types, multiple in
                            owner.item?.popup.openPanel(types: types, allowsMultiple: multiple)
                                ?? []
                        },
                        savePanel: { name, types in
                            owner.item?.popup.savePanel(name: name, types: types)
                        },
                        resized: { owner.item?.pageResized(to: $0) }))
            else {
                spar_win_destroy(tray)
                return nil
            }
            trayHandle = tray
            self.popup = popup
            let loaded = TrayIcon.load(
                extra.extraImage, from: application.appAssets, light: shell.usesLightTaskbar)
            if loaded == nil {
                StandardError.write(
                    "[Spar] warning: the menu bar image \(extra.extraImage) isn't in the app's Assets or can't be read; showing the default icon, with \(extra.extraTitle) as its tooltip\n"
                )
            }
            icon = loaded ?? TrayIcon.standard()
            owner.item = self
            Self.items[number] = self
            popup.onDeactivate = { [weak self] in self?.popupDeactivated() }
            addIcon()
        }

        /// Puts the icon in the notification area, as when the item is inserted, and again when
        /// the shell has lost it.
        private func addIcon() {
            isIconAdded = shell.add(
                window: trayHandle, id: Self.trayID, tip: title, icon: icon)
            if !isIconAdded {
                StandardError.write(
                    "[Spar] warning: the shell wouldn't take the menu bar icon for \(title); it is added again when the taskbar is created\n"
                )
            }
        }

        /// The system's colors changed: a template icon is made again in the color the taskbar
        /// now needs, and the shell is given it.
        private func themeChanged() {
            let light = shell.usesLightTaskbar
            guard light != icon.isLight, let fresh = icon.tinted(light: light) else { return }
            icon = fresh
            if isIconAdded {
                isIconAdded = shell.modify(
                    window: trayHandle, id: Self.trayID, tip: title, icon: fresh)
            }
            if !isIconAdded {
                addIcon()
            }
        }

        /// The size the popup has now, in points.
        private var contentSize: Size {
            let size = measuredSize ?? Self.initialSize
            return Size(width: size.width, height: max(size.height, Self.minimumHeight))
        }

        /// The user selected the icon, with the mouse or the keyboard: the popup opens if it's
        /// closed, and closes if it's open. `point` is where the shell says the selection was,
        /// for when it can't say where the icon is.
        package func select(near point: TrayRect? = nil) {
            if let until = ignoresSelectionUntil {
                ignoresSelectionUntil = nil
                if ContinuousClock.now < until { return }
            }
            isOpen ? close() : open(near: point)
        }

        package func open(near point: TrayRect? = nil) {
            guard !isOpen else { return }
            let rect =
                shell.rect(of: trayHandle, id: Self.trayID) ?? point
                ?? TrayRect(left: 0, top: 0, right: 0, bottom: 0)
            anchor = rect
            isOpen = true
            popup.place(beside: rect, size: contentSize, show: true)
            popup.activate()
        }

        package func close() {
            guard isOpen else { return }
            isOpen = false
            popup.hide()
        }

        /// Takes the icon out of the notification area and ends the item's page.
        package func remove() {
            close()
            Self.items[number] = nil
            shell.remove(window: trayHandle, id: Self.trayID)
            spar_win_destroy(trayHandle)
            popup.close()
        }

        /// The popup stopped being the active window: it closes. If the user did that by clicking
        /// the item's own icon, the selection that click is about to send mustn't open it again.
        private func popupDeactivated() {
            guard isOpen else { return }
            if let anchor,
                spar_cursor_in_rect(
                    Int32(clamping: anchor.left), Int32(clamping: anchor.top),
                    Int32(clamping: anchor.right), Int32(clamping: anchor.bottom)) != 0
            {
                ignoresSelectionUntil = ContinuousClock.now + Self.clickGuard
            }
            close()
        }

        /// The page reported the size of its content: the popup takes it.
        fileprivate func pageResized(to size: Size) {
            guard size.width.isFinite, size.height.isFinite, size.width > 0 else { return }
            measuredSize = size
            if isOpen, let anchor {
                popup.place(beside: anchor, size: contentSize, show: false)
            }
        }

        // MARK: Messages

        /// What the icon's window hears: the icon's notifications, and the shell's broadcast that
        /// its taskbar was created again.
        private func heard(_ message: UInt32, wparam: UInt, lparam: Int) {
            if message == UInt32(SPAR_WM_TRAY) {
                switch UInt32(truncatingIfNeeded: lparam) & 0xFFFF {
                case UInt32(SPAR_NIN_SELECT), UInt32(SPAR_NIN_KEYSELECT):
                    // Version 4 puts the click's position in `wparam`, a signed word each.
                    let x = Int(Int16(truncatingIfNeeded: wparam & 0xFFFF))
                    let y = Int(Int16(truncatingIfNeeded: (wparam >> 16) & 0xFFFF))
                    select(near: TrayRect(left: x, top: y, right: x, bottom: y))
                default:
                    break
                }
            } else if message == UInt32(SPAR_WM_SETTINGCHANGE) {
                // The system's colors changed when lparam names "ImmersiveColorSet".
                guard lparam != 0, let name = UnsafePointer<UInt16>(bitPattern: lparam),
                    String(decodingCString: name, as: UTF16.self) == "ImmersiveColorSet"
                else { return }
                themeChanged()
            } else if message == spar_tray_created_message() {
                // Explorer started again, and every icon is gone.
                addIcon()
            }
        }

        private static let procedure:
            @convention(c) (
                UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UInt32, UInt, Int,
                UnsafeMutablePointer<Int32>?
            ) -> Int = { context, _, message, wparam, lparam, _ in
                let number = Int(bitPattern: context)
                MainActor.assumeIsolated {
                    if let item = items[number] {
                        item.heard(message, wparam: wparam, lparam: lparam)
                    }
                }
                return 0
            }
    }

    /// Reaches an item from the closures its page holds, which are made before it exists.
    @MainActor
    private final class ExtraOwner {
        weak var item: Win32MenuBarExtraItem?
    }

    /// A popup's content with the actions a page in it can use, and an element behind it that
    /// reports the content's size.
    @MainActor
    private func withExtraEnvironment(
        _ content: any View, application: Win32DesktopApplication, openURL: OpenURLService,
        quit: QuitAction, close: @escaping @MainActor () -> Void,
        openPanel: @escaping @MainActor ([String], Bool) -> [String],
        savePanel: @escaping @MainActor (String, [String]) -> String?,
        resized: @escaping @MainActor (Size) -> Void
    ) -> any View {
        let openPanelAction = OpenPanelAction { types, multiple in openPanel(types, multiple) }
        let savePanelAction = SavePanelAction { name, types in savePanel(name, types) }
        let files = LocalFiles.actions(openPanel: openPanelAction, savePanel: savePanelAction)
        func wrap<Content: View>(_ content: Content) -> any View {
            content
                .environment(
                    \.openWindow,
                    OpenWindowAction { [weak application] id, value in
                        application?.open(id: id, value: value)
                    }
                )
                .environment(\.dismissWindow, DismissWindowAction { close() })
                .environment(\.openPanel, openPanelAction)
                .environment(\.savePanel, savePanelAction)
                .environment(\.openFiles, files.0)
                .environment(\.saveFile, files.1)
                .environment(\.openURL, openURL.action)
                .environment(\.quit, quit)
                .environment(\.openSettings, application.openSettingsAction)
                // The layer is exactly the content's box, so the width and the height it
                // reports are the content's.
                .background {
                    MeasuredBox<EmptyView>(onResize: resized, content: nil)
                }
        }
        return wrap(content)
    }
#endif
