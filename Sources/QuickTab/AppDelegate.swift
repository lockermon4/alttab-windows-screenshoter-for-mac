import AppKit
import SwiftUI
import Combine
import ServiceManagement
import UniformTypeIdentifiers
import Sparkle

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, ObservableObject {
    private var settingsWindow: NSWindow?
    let objectWillChange = ObservableObjectPublisher()
    private lazy var updates = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: self)
    private var availableVersion: String?
    private var updateNotes: String?
    private var updateBanner: NSPanel?
    private var bannerTimer: Timer?
    private let tap = HotkeyTap()
    private let controller = SwitcherController()
    private var statusItem: NSStatusItem!
    private var started = false
    private var permissionTimer: Timer?

    private let useCommandKey = "useCommandTab"
    private var useCommand: Bool {
        get { UserDefaults.standard.bool(forKey: useCommandKey) }
        set { UserDefaults.standard.set(newValue, forKey: useCommandKey); applyModifier() }
    }

    private let switcherKey = "switcherEnabled"
    private var switcherEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: switcherKey) }
        set { UserDefaults.standard.set(newValue, forKey: switcherKey); applyModifier() }
    }

    private var signalSources: [DispatchSourceSignal] = []

    /// Если QuickTab убивают (pkill, Ctrl+C, выход из системы), applicationWillTerminate
    /// не вызывается — и системный ⌘Tab остался бы выключенным. Ловим сигналы сами.
    private func restoreCommandTabOnSignals() {
        for sig in [SIGTERM, SIGINT, SIGHUP, SIGQUIT] {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            src.setEventHandler {
                SkyLight.setSystemCommandTab(enabled: true)
                exit(0)
            }
            src.resume()
            signalSources.append(src)
        }
        atexit { SkyLight.setSystemCommandTab(enabled: true) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        restoreCommandTabOnSignals()
        ScreenshotSettings.registerDefaults()
        UserDefaults.standard.register(defaults: [switcherKey: true])
        setupStatusItem()
        if Bundle.main.bundleURL.pathExtension == "app" { updates.startUpdater() }
        applyModifier()
        tap.onQuit = { [weak self] in
            if !HotkeyRecorder.shared.isRecording { self?.quitQuickTab() }
        }
        tap.onScreenshot = { ScreenshotController.shared.capture() }
        tap.onFullScreenshot = { ScreenshotController.shared.captureFullScreen() }
        applyScreenshotHotkey()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { _ in
            ScreenshotController.shared.screensChanged()
        }
        // Ничего не запрашиваем при запуске: разрешения выдаются по шагам в окне настройки.
        let needsScreen = (Previews.shared.enabled || (ScreenshotSettings.enabled && ScreenshotController.shared.isSupported))
            && !PermissionsWindow.screenGrantedAtLaunch
        if (!AXIsProcessTrusted() || needsScreen) && !UserDefaults.standard.bool(forKey: PermissionsWindow.doneKey) {
            PermissionsWindow.shared.show()
        }

        if AXIsProcessTrusted() {
            startIfNeeded()
        } else {
            // Ждём, пока пользователь выдаст «Универсальный доступ».
            permissionTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                if AXIsProcessTrusted() { self?.startIfNeeded() }
            }
        }
    }

    private func startIfNeeded() {
        guard !started else { return }
        permissionTimer?.invalidate()
        permissionTimer = nil

        WindowTracker.shared.onChange = { [weak self] in self?.controller.update($0) }
        WindowTracker.shared.start()
        tap.onAction = { [weak self] in self?.controller.handle($0) }
        if tap.start() {
            started = true
            applyModifier()
        } else {
            // Тап мог не создаться, если права только что выданы — повторим.
            permissionTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in
                self?.retryTap()
            }
        }
        rebuildMenu()
    }

    private func retryTap() {
        if tap.start() { started = true; applyModifier(); rebuildMenu() }
        else {
            permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: false) { [weak self] _ in
                self?.retryTap()
            }
        }
    }

    private func applyModifier() {
        let m: CGEventFlags = useCommand ? .maskCommand : .maskAlternate
        tap.modifier = m
        controller.modifier = m
        tap.switcherEnabled = switcherEnabled
        // Переключатель выключен — системный ⌘Tab всегда на месте.
        // Пока тап не запущен (нет Accessibility) — тоже; заодно чинит состояние после краша/SIGKILL.
        SkyLight.setSystemCommandTab(enabled: !(started && tap.isRunning && AXIsProcessTrusted() && switcherEnabled && useCommand))
    }

    private func applyScreenshotHotkey() {
        if ScreenshotSettings.enabled && ScreenshotController.shared.isSupported {
            tap.screenshotHotkey = HotkeyTap.Combo(
                keyCode: Int64(ScreenshotSettings.keyCode),
                flags: CGEventFlags(rawValue: UInt64(ScreenshotSettings.mods.rawValue)))
            tap.fullScreenshotHotkey = HotkeyTap.Combo(
                keyCode: Int64(ScreenshotSettings.fullKeyCode),
                flags: CGEventFlags(rawValue: UInt64(ScreenshotSettings.fullMods.rawValue)))
        } else {
            clearScreenshotHotkeys()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        SkyLight.setSystemCommandTab(enabled: true)
    }

    // MARK: - Меню в строке меню

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let img = NSImage(systemSymbolName: "rectangle.stack", accessibilityDescription: "QuickTab")
        img?.isTemplate = true
        statusItem.button?.image = img
        menu.delegate = self // пункты пересобираются при каждом открытии — состояние всегда свежее
        rebuildMenu()
    }

    private let menu = NSMenu()

    func menuNeedsUpdate(_ menu: NSMenu) { rebuildMenu() }

    private func rebuildMenu() {
        objectWillChange.send()
        menu.removeAllItems()
        if let version = availableVersion {
            let card = NSMenuItem()
            card.view = updateCard(version: version)
            menu.addItem(card)
            item(String(format: NSLocalizedString("Install QuickTab %@…", comment: ""), version),
                 #selector(checkUpdates), in: menu).image = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: nil)
            menu.addItem(.separator())
        }
        if !started {
            item(NSLocalizedString("Accessibility access required…", comment: ""), #selector(showPermissions), in: menu)
        }
        let preferences = item(NSLocalizedString("Settings…", comment: ""), #selector(showSettings), in: menu)
        preferences.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        preferences.keyEquivalent = ","
        if ScreenshotController.shared.isSupported && ScreenshotSettings.enabled {
            let shots = submenu(NSLocalizedString("Screenshots", comment: ""), in: menu)
            showHotkey(item(NSLocalizedString("Capture area", comment: ""), #selector(takeScreenshot), in: shots),
                       keyName: ScreenshotSettings.keyName, mods: ScreenshotSettings.mods, description: ScreenshotSettings.hotkeyDescription)
            showHotkey(item(NSLocalizedString("Capture full screen", comment: ""), #selector(takeFullScreenshot), in: shots),
                       keyName: ScreenshotSettings.fullKeyName, mods: ScreenshotSettings.fullMods, description: ScreenshotSettings.fullHotkeyDescription)
            shots.addItem(.separator())
            item(NSLocalizedString("Edit image…", comment: ""), #selector(editFile), in: shots)
            item(NSLocalizedString("Edit clipboard image", comment: ""), #selector(editClipboard), in: shots)
            if ShotHistory.shared.enabled {
                item(NSLocalizedString("Search screenshots", comment: ""), #selector(searchShots), in: shots)
            }
            item(NSLocalizedString("Open folder", comment: ""), #selector(openScreenshotFolder), in: shots)
        }
        if availableVersion == nil {
            item(NSLocalizedString("Check for updates…", comment: ""), #selector(checkUpdates), in: menu)
        }
        menu.addItem(.separator())
        let quit = item(NSLocalizedString("Quit QuickTab", comment: ""), #selector(quitQuickTab), in: menu)
        if tap.isRunning && tap.screenshotHotkey != HotkeyTap.quitCombo && tap.fullScreenshotHotkey != HotkeyTap.quitCombo {
            quit.keyEquivalent = "q"
            quit.keyEquivalentModifierMask = HotkeyTap.quitMods
        }
        statusItem.menu = menu
    }

    @discardableResult
    private func item(_ title: String, _ action: Selector?, in m: NSMenu) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
        i.target = self
        m.addItem(i)
        return i
    }

    private func submenu(_ title: String, in m: NSMenu) -> NSMenu {
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let sub = NSMenu()
        parent.submenu = sub
        m.addItem(parent)
        return sub
    }

    /// Показывает сочетание справа, как системный key equivalent; если клавишу так не выразить (F5, стрелки…) — в заголовке.
    private func showHotkey(_ i: NSMenuItem, keyName: String, mods: NSEvent.ModifierFlags, description: String) {
        if keyName.count == 1, let c = keyName.unicodeScalars.first, c.isASCII, c.properties.isGraphemeBase {
            i.keyEquivalent = keyName.lowercased()
            i.keyEquivalentModifierMask = mods.intersection([.command, .option, .control, .shift])
        } else {
            i.title += "   " + description
        }
    }

    @objc private func toggleSwitcher() {
        switcherEnabled.toggle()
        if !switcherEnabled { controller.handle(.cancel) } // закрыть открытую панель
        rebuildMenu()
    }

    @objc private func resetScreenRecording() {
        ScreenshotController.shared.resetPermission()
    }

    @objc private func toggleScreenshots() {
        ScreenshotSettings.enabled.toggle()
        if !ScreenshotSettings.enabled { ScreenshotController.shared.dismissPreview() }
        if ScreenshotSettings.enabled && !ScreenshotController.shared.hasPermission {
            Previews.shared.requestPermission()
        }
        applyScreenshotHotkey()
        rebuildMenu()
    }

    @objc private func takeScreenshot() {
        // Даём меню закрыться, чтобы оно не попало в кадр.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            ScreenshotController.shared.capture()
        }
    }

    @objc private func takeFullScreenshot() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            ScreenshotController.shared.captureFullScreen()
        }
    }

    @objc private func changeScreenshotHotkey() {
        clearScreenshotHotkeys() // пока записываем — старые сочетания не срабатывают
        HotkeyRecorder.shared.record { [weak self] result in
            if let r = result {
                ScreenshotSettings.keyCode = r.keyCode
                ScreenshotSettings.mods = r.mods
                ScreenshotSettings.keyName = r.name
                Toast.show(String(format: NSLocalizedString("Screenshot: %@", comment: ""), ScreenshotSettings.hotkeyDescription))
            }
            self?.applyScreenshotHotkey()
            self?.rebuildMenu()
        }
    }

    @objc private func changeFullScreenshotHotkey() {
        clearScreenshotHotkeys()
        HotkeyRecorder.shared.record(title: NSLocalizedString("Full-screen screenshot hotkey", comment: ""),
                                     current: ScreenshotSettings.fullHotkeyDescription) { [weak self] result in
            if let r = result {
                ScreenshotSettings.fullKeyCode = r.keyCode
                ScreenshotSettings.fullMods = r.mods
                ScreenshotSettings.fullKeyName = r.name
                Toast.show(String(format: NSLocalizedString("Full-screen screenshot: %@", comment: ""), ScreenshotSettings.fullHotkeyDescription))
            }
            self?.applyScreenshotHotkey()
            self?.rebuildMenu()
        }
    }

    private func clearScreenshotHotkeys() {
        tap.screenshotHotkey = nil
        tap.fullScreenshotHotkey = nil
    }

    @objc private func chooseScreenshotFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = NSLocalizedString("Choose", comment: "")
        panel.message = NSLocalizedString("Where to save screenshots", comment: "")
        panel.directoryURL = ScreenshotSettings.saveDir
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            ScreenshotSettings.saveDir = url
        }
        rebuildMenu()
    }

    @objc private func openScreenshotFolder() {
        let dir = ScreenshotSettings.saveDir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    @objc private func togglePreviews() {
        Previews.shared.setEnabled(!Previews.shared.enabled)
        rebuildMenu()
    }

    @objc private func openScreenRecording() {
        Previews.shared.requestPermission()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func relaunch() { Self.relaunch() }

    static func relaunch() {
        let path = Bundle.main.bundlePath
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 0.5; open \"$0\"", path]
        try? task.run()
        NSApp.terminate(nil)
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSLog("QuickTab: login item error: \(error)")
        }
        rebuildMenu()
    }

    @objc private func quitQuickTab() {
        menu.cancelTracking()
        NSApp.terminate(nil)
    }

    @objc private func showPermissions() { PermissionsWindow.shared.show() }
}

extension AppDelegate: SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem,
                                                              andInImmediateFocus immediateFocus: Bool) -> Bool {
        update.isCriticalUpdate || update.isMajorUpgrade
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                  state: SPUUserUpdateState) {
        availableVersion = update.displayVersionString
        updateNotes = update.itemDescription
        statusItem.button?.imagePosition = .imageLeading
        statusItem.button?.title = " ✦"
        statusItem.button?.toolTip = String(format: NSLocalizedString("Install QuickTab %@…", comment: ""), update.displayVersionString)
        statusItem.length = NSStatusItem.variableLength
        if !handleShowingUpdate { showUpdateBanner(version: update.displayVersionString) }
    }

    private func showUpdateBanner(version: String) {
        dismissUpdateBanner()
        guard let screen = statusItem.button?.window?.screen ?? NSScreen.main else { return }
        let card = updateCard(version: version)
        let area = screen.visibleFrame
        let frame = CGRect(x: area.maxX - card.frame.width - 10, y: area.maxY - card.frame.height - 8,
                           width: card.frame.width, height: card.frame.height)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.sharingType = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.contentView = card
        let open = NSButton(title: "", target: self, action: #selector(checkUpdates))
        open.frame = card.bounds
        open.isBordered = false
        open.setAccessibilityLabel(String(format: NSLocalizedString("Install QuickTab %@…", comment: ""), version))
        open.toolTip = open.accessibilityLabel()
        card.addSubview(open)
        let close = NSButton(image: NSImage(systemSymbolName: "xmark.circle.fill",
                                           accessibilityDescription: NSLocalizedString("Close", comment: ""))!,
                             target: self, action: #selector(dismissUpdateBanner))
        close.frame = CGRect(x: 290, y: 70, width: 24, height: 24)
        close.isBordered = false
        close.contentTintColor = .white
        card.addSubview(close)
        updateBanner = panel
        panel.orderFrontRegardless()
        bannerTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: false) { [weak self] _ in
            self?.dismissUpdateBanner()
        }
    }

    @objc private func dismissUpdateBanner() {
        bannerTimer?.invalidate()
        bannerTimer = nil
        updateBanner?.orderOut(nil)
        updateBanner = nil
    }

    func standardUserDriverWillFinishUpdateSession() {
        dismissUpdateBanner()
        availableVersion = nil
        updateNotes = nil
        statusItem.button?.imagePosition = .imageOnly
        statusItem.button?.toolTip = nil
        statusItem.button?.title = ""
        statusItem.length = NSStatusItem.squareLength
    }

    private func updateCard(version: String) -> NSView {
        let view = NSView(frame: CGRect(x: 0, y: 0, width: 330, height: 108))
        let gradient = CAGradientLayer()
        gradient.frame = view.bounds.insetBy(dx: 6, dy: 4)
        gradient.cornerRadius = 13
        gradient.colors = [NSColor(srgbRed: 0.13, green: 0.09, blue: 0.33, alpha: 1).cgColor,
                           NSColor(srgbRed: 0.36, green: 0.21, blue: 0.78, alpha: 1).cgColor]
        gradient.startPoint = CGPoint(x: 0, y: 0.5)
        gradient.endPoint = CGPoint(x: 1, y: 1)
        view.wantsLayer = true
        view.layer?.addSublayer(gradient)
        let title = NSTextField(labelWithString: "✦  QuickTab " + version)
        title.font = .systemFont(ofSize: 18, weight: .bold)
        title.textColor = .white
        title.frame = CGRect(x: 20, y: 65, width: 285, height: 26)
        view.addSubview(title)
        let notes = updateNotes?.replacingOccurrences(of: "<[^>]*>", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let summary = NSTextField(wrappingLabelWithString: notes ?? NSLocalizedString("An update is ready to install.", comment: ""))
        summary.font = .systemFont(ofSize: 12, weight: .medium)
        summary.textColor = .white
        summary.maximumNumberOfLines = 3
        summary.lineBreakMode = .byTruncatingTail
        summary.frame = CGRect(x: 20, y: 12, width: 290, height: 48)
        view.addSubview(summary)
        return view
    }

    @objc private func checkUpdates() {
        dismissUpdateBanner()
        updates.checkForUpdates(nil)
    }

    @objc private func toggleUpdates() { updates.updater.automaticallyChecksForUpdates.toggle() }

    @objc private func editFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url { ScreenshotController.shared.openFile(url) }
    }

    @objc private func editClipboard() {
        guard let image = NSImage(pasteboard: .general),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            Toast.show(NSLocalizedString("No image on clipboard", comment: ""))
            return
        }
        ScreenshotController.shared.edit(cg)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard ScreenshotController.shared.isSupported else { return }
        for url in urls where url.isFileURL { ScreenshotController.shared.openFile(url) }
    }

    @objc private func searchShots() { HistorySearch.shared.show() }

    @objc private func toggleHistory() {
        if ShotHistory.shared.enabled && !confirmClear() { return }
        ShotHistory.shared.enabled.toggle()
        rebuildMenu()
    }

    @objc private func clearHistory() {
        if confirmClear() { ShotHistory.shared.clear() }
    }

    private func confirmClear() -> Bool {
        let alert = NSAlert()
        alert.messageText = NSLocalizedString("Delete all screenshots from history?", comment: "")
        alert.addButton(withTitle: NSLocalizedString("Clear history", comment: ""))
        alert.addButton(withTitle: NSLocalizedString("Cancel", comment: ""))
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }
}

extension AppDelegate {
    @objc private func showSettings() {
        if settingsWindow == nil {
            let settings = Preferences(app: self)
            let window = NSWindow(contentViewController: NSHostingController(rootView: settings))
            window.title = NSLocalizedString("QuickTab Settings", comment: "")
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.center()
            window.setFrameAutosaveName("QuickTabPreferences")
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        objectWillChange.send()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private struct Preferences: View {
        @ObservedObject var app: AppDelegate
        @AppStorage("livePreviews") private var live = true
        @AppStorage("glassSwitcher") private var glass = true
        @AppStorage("animateSwitcher") private var motion = true
        @AppStorage("panelTransparency") private var transparency = 0.18

        private func name(_ key: String) -> String { NSLocalizedString(key, comment: "") }
        private func flag(_ read: @escaping () -> Bool, _ toggle: @escaping () -> Void) -> Binding<Bool> {
            Binding(get: read, set: { if $0 != read() { toggle() } })
        }

        var body: some View {
            TabView {
                switching.tabItem { Label(name("Window switcher"), systemImage: "rectangle.stack") }
                if ScreenshotController.shared.isSupported {
                    screenshots.tabItem { Label(name("Screenshots"), systemImage: "camera.viewfinder") }
                }
                general.tabItem { Label(name("General"), systemImage: "gearshape") }
            }
            .formStyle(.grouped)
            .padding(14)
            .frame(width: 550, height: 510)
        }

        private var switching: some View {
            Form {
                Section {
                    Toggle(name("Window switcher"), isOn: flag({ app.switcherEnabled }, app.toggleSwitcher))
                    Picker(name("Shortcut"), selection: Binding(get: { app.useCommand }, set: {
                        app.useCommand = $0
                        app.rebuildMenu()
                    })) {
                        Text("⌥ Tab").tag(false)
                        Text(name("⌘Tab (replaces system one)")).tag(true)
                    }.disabled(!app.switcherEnabled)
                }
                if Previews.shared.isSupported {
                    Section {
                        Toggle(name("Window previews"), isOn: flag({ Previews.shared.enabled }, app.togglePreviews))
                        Toggle(name("Live previews"), isOn: $live).disabled(!Previews.shared.enabled)
                        Text(name("Only while switching. Paused in Low Power Mode."))
                            .font(.caption).foregroundStyle(.secondary)
                        if Previews.shared.enabled && !Previews.shared.hasPermission {
                            Button(name("Allow Screen Recording…"), action: app.openScreenRecording)
                        }
                    }.disabled(!app.switcherEnabled)
                }
                Section(name("Appearance")) {
                    #if compiler(>=6.2)
                    if #available(macOS 26, *) { Toggle("Liquid Glass", isOn: $glass) }
                    #endif
                    HStack {
                        Text(name("Background transparency"))
                        Slider(value: $transparency, in: 0...0.65)
                        Text(transparency, format: .percent.precision(.fractionLength(0)))
                            .monospacedDigit().frame(width: 48)
                    }.disabled(NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)
                    Toggle(name("Animations"), isOn: $motion)
                        .disabled(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
                }
            }
        }

        private var screenshots: some View {
            Form {
                Toggle(name("Screenshots"), isOn: flag({ ScreenshotSettings.enabled }, app.toggleScreenshots))
                Section(name("Hotkeys")) {
                    LabeledContent(name("Capture area")) {
                        Button(ScreenshotSettings.hotkeyDescription, action: app.changeScreenshotHotkey)
                    }
                    LabeledContent(name("Capture full screen")) {
                        Button(ScreenshotSettings.fullHotkeyDescription, action: app.changeFullScreenshotHotkey)
                    }
                }.disabled(!ScreenshotSettings.enabled)
                Section {
                    Picker(name("After capture"), selection: Binding(get: { ScreenshotSettings.after }, set: {
                        ScreenshotSettings.after = $0
                        app.rebuildMenu()
                    })) {
                        Text(name("Copy immediately")).tag(AfterSelect.copy)
                        Text(name("Copy and save to folder")).tag(AfterSelect.save)
                        Text(name("Open drawing panel")).tag(AfterSelect.editor)
                    }
                    LabeledContent(name("Folder")) {
                        Button(ScreenshotSettings.saveDir.lastPathComponent, action: app.chooseScreenshotFolder)
                            .help(ScreenshotSettings.saveDir.path)
                    }
                }.disabled(!ScreenshotSettings.enabled)
                Section {
                    Toggle(name("Keep 20 recent screenshots for search"), isOn: flag({ ShotHistory.shared.enabled }, app.toggleHistory))
                    Button(name("Clear screenshot history…"), action: app.clearHistory)
                }
            }
        }

        private var general: some View {
            Form {
                Section {
                    LabeledContent("QuickTab", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                    Toggle(name("Launch at login"), isOn: flag({ SMAppService.mainApp.status == .enabled }, app.toggleLogin))
                    Toggle(name("Automatically check for updates"), isOn: flag({
                        app.updates.updater.automaticallyChecksForUpdates
                    }, { app.toggleUpdates(); app.objectWillChange.send() }))
                    Button(name("Check for updates…"), action: app.checkUpdates)
                }
                Section(name("Screen Recording")) {
                    HStack {
                        Button(name("Permissions…"), action: app.showPermissions)
                        Button(name("Allow Screen Recording…"), action: app.openScreenRecording)
                    }
                    Button(name("Restart QuickTab (after granting permission)"), action: app.relaunch)
                    Button(name("Reset Screen Recording permission…"), action: app.resetScreenRecording)
                }
            }
        }
    }
}
