import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Combine
import OSLog
import SwiftUI
#if SPARKLE
import Sparkle
#endif

enum HistoryKey {
    case move(Int), tab(Int), paste, copy, search, settings, dismiss, showHistory
}

enum PanelCorners {
    static let compact: CGFloat = 17
    static let history: CGFloat = 22
}

private final class PanelContent<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

extension NSWindow {
    func hostRounded<Content: View>(_ root: Content, radius: CGFloat) {
        let container = NSView(frame: contentView?.bounds ?? contentLayoutRect)
        container.wantsLayer = true
        container.layer?.cornerCurve = .continuous
        container.layer?.cornerRadius = radius
        container.layer?.masksToBounds = true

        let hosted = PanelContent(rootView: root)
        hosted.frame = container.bounds
        hosted.autoresizingMask = [.width, .height]
        container.addSubview(hosted)
        contentView = container
    }
}

final class HistoryWindow: NSPanel {
    let keys = PassthroughSubject<HistoryKey, Never>()

    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, attachedSheet == nil, NSApp.modalWindow == nil,
           let command = historyKey(for: event) {
            keys.send(command)
            return
        }
        super.sendEvent(event)
    }

    private func historyKey(for event: NSEvent) -> HistoryKey? {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let editor = firstResponder as? NSTextView
        let editing = editor?.isFieldEditor == true
        let composing = editing && editor?.hasMarkedText() == true

        if flags == .command {
            switch Int(event.keyCode) {
            case kVK_ANSI_F: return .search
            case kVK_ANSI_Comma: return .settings
            case kVK_Return, kVK_ANSI_KeypadEnter: return composing ? nil : .copy
            default: return nil
            }
        }
        if Int(event.keyCode) == kVK_Tab, flags.isEmpty || flags == .shift {
            return .tab(flags == .shift ? -1 : 1)
        }
        guard flags.isEmpty, !composing else { return nil }
        switch Int(event.keyCode) {
        case kVK_LeftArrow: return editing ? nil : .move(-1)
        case kVK_RightArrow: return editing ? nil : .move(1)
        case kVK_UpArrow: return .move(-1)
        case kVK_DownArrow: return .move(1)
        case kVK_Return, kVK_ANSI_KeypadEnter: return editing ? nil : .paste
        case kVK_Escape: return .dismiss
        default: return nil
        }
    }
}

@MainActor
final class AppController: NSObject, NSApplicationDelegate {
    private var store: ClipboardStore!
    private var statusItem: NSStatusItem!
    private var pauseItem: NSMenuItem!
    private var window: HistoryWindow?
    private let hoverPreview = HoverPreview()
    private var toast: NSPanel?
    private let accessLog = Logger(subsystem: "local.srez.clipboard", category: "access")
    private let placementLog = Logger(subsystem: "local.srez.clipboard", category: "placement")
    private var target: NSRunningApplication?
    private var placement: PanelPlacement?
    private var mode: PanelMode = .compact
    private var lastExternalApp: NSRunningApplication?
    private var timer: Timer?
    private var hotkey: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private var hotkeyLabel: String?
    private var nextPrune = Date()
    private var menuPaused: Bool?
    #if SPARKLE
    private var updater: SPUStandardUpdaterController?
    private var automaticChecks: NSMenuItem?
    private var automaticInstall: NSMenuItem?
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if openInstalledCopy() { return }

        reportAccess()
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        // Preserve the history directory used before the app was renamed.
        store = ClipboardStore(directory: support.appendingPathComponent("Srez", isDirectory: true))

        #if SPARKLE
        updater = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        #endif
        installHotkey()
        installMenu()
        rememberFrontmost()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(applicationActivated), name: NSWorkspace.didActivateApplicationNotification, object: nil
        )
        let clipboardTimer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        clipboardTimer.tolerance = 0.05
        timer = clipboardTimer
        RunLoop.main.add(clipboardTimer, forMode: .common)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard store != nil else { return false }
        openHistory()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        if let hotkey { UnregisterEventHotKey(hotkey) }
        if let eventHandler { RemoveEventHandler(eventHandler) }
    }

    private func installMenu() {
        let mainMenu = NSMenu()
        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: L10n.text("Edit"))
        editItem.submenu = editMenu
        editMenu.addItem(withTitle: L10n.text("Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: L10n.text("Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: L10n.text("Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: L10n.text("Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        NSApp.mainMenu = mainMenu

        if statusItem == nil {
            statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        }
        statusItem.button?.image = NSImage(systemSymbolName: "clipboard", accessibilityDescription: L10n.text("Buffer"))
        statusItem.button?.toolTip = L10n.text("Buffer — clipboard history")
        let menu = NSMenu()
        menu.delegate = self
        let history = menu.addItem(withTitle: L10n.text("Open history"), action: #selector(openHistory), keyEquivalent: "")
        history.target = self
        let compact = menu.addItem(withTitle: L10n.text("Show quick picker"), action: #selector(toggleHistory), keyEquivalent: "")
        compact.target = self
        if let hotkeyLabel {
            compact.title += "    \(hotkeyLabel)"
        } else {
            let unavailable = menu.addItem(withTitle: L10n.text("The global shortcut is unavailable"), action: nil, keyEquivalent: "")
            unavailable.isEnabled = false
        }
        pauseItem = menu.addItem(withTitle: L10n.text("Pause capture"), action: #selector(togglePause), keyEquivalent: "")
        pauseItem.target = self
        menu.addItem(NSMenuItem.separator())
        let access = menu.addItem(withTitle: L10n.text("Accessibility…"), action: #selector(openAccessSettings), keyEquivalent: "")
        access.target = self

        let language = menu.addItem(withTitle: L10n.text("Language"), action: nil, keyEquivalent: "")
        let languageMenu = NSMenu()
        language.submenu = languageMenu
        for option in AppLanguage.allCases {
            let item = languageMenu.addItem(withTitle: option.displayName, action: #selector(setLanguage(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = option.rawValue
            item.state = option == AppLanguage.current ? .on : .off
        }

        if repositoryURL != nil {
            menu.addItem(NSMenuItem.separator())
            let repository = menu.addItem(withTitle: L10n.text("Project on GitHub"), action: #selector(openRepository), keyEquivalent: "")
            repository.target = self
            let releases = menu.addItem(withTitle: L10n.text("Release Notes"), action: #selector(openReleases), keyEquivalent: "")
            releases.target = self
        }
        #if SPARKLE
        if let updater {
            let check = menu.addItem(withTitle: L10n.text("Check for Updates…"),
                                     action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)), keyEquivalent: "")
            check.target = updater
            automaticChecks = menu.addItem(withTitle: L10n.text("Check for Updates Automatically"),
                                           action: #selector(toggleAutomaticChecks), keyEquivalent: "")
            automaticChecks?.target = self
            automaticInstall = menu.addItem(withTitle: L10n.text("Install Updates Automatically"),
                                            action: #selector(toggleAutomaticInstall), keyEquivalent: "")
            automaticInstall?.target = self
        }
        #endif
        menu.addItem(NSMenuItem.separator())
        let quit = menu.addItem(withTitle: L10n.text("Quit Buffer"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        statusItem.menu = menu
    }

    private var repositoryURL: URL? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "BufferRepositoryURL") as? String else { return nil }
        return URL(string: value)
    }

    @objc private func openRepository() {
        if let repositoryURL { NSWorkspace.shared.open(repositoryURL) }
    }

    @objc private func openReleases() {
        if let repositoryURL { NSWorkspace.shared.open(repositoryURL.appendingPathComponent("releases")) }
    }

    @objc private func setLanguage(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String, let language = AppLanguage(rawValue: value) else { return }
        AppLanguage.current = language
        hideHistory()
        menuPaused = nil
        installMenu()
        poll()
    }

    #if SPARKLE
    @objc private func toggleAutomaticChecks() { updater?.updater.automaticallyChecksForUpdates.toggle() }

    @objc private func toggleAutomaticInstall() {
        guard let updater = updater?.updater else { return }
        updater.automaticallyDownloadsUpdates.toggle()
        if updater.automaticallyDownloadsUpdates { updater.automaticallyChecksForUpdates = true }
    }
    #endif

    private func installHotkey() {
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            let controller = Unmanaged<AppController>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { controller.toggleHistory() }
            return noErr
        }, 1, &event, context, &eventHandler)
        guard status == noErr else { return }
        let id = EventHotKeyID(signature: 0x5352455A, id: 1)
        let shortcuts = [(cmdKey | shiftKey, "⇧⌘V"), (cmdKey | shiftKey | optionKey, "⌥⇧⌘V")]
        for (modifiers, label) in shortcuts {
            if RegisterEventHotKey(UInt32(kVK_ANSI_V), UInt32(modifiers), id,
                                   GetApplicationEventTarget(), 0, &hotkey) == noErr {
                hotkeyLabel = label
                return
            }
        }
    }

    private func rememberFrontmost() {
        if let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() {
            lastExternalApp = app
        }
    }

    @objc private func applicationActivated() {
        rememberFrontmost()
        if let panel = window, panel.isVisible, panel.attachedSheet == nil, NSApp.modalWindow == nil,
           let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != getpid(), front.processIdentifier != target?.processIdentifier {
            hideHistory()
        }
    }

    @objc private func poll() {
        let app = NSWorkspace.shared.frontmostApplication
        let source = app?.processIdentifier == getpid() ? nil : app
        store.poll(source: source?.localizedName ?? L10n.text("Clipboard"), bundleID: source?.bundleIdentifier)
        if Date() >= nextPrune {
            store.prune()
            nextPrune = Date().addingTimeInterval(60)
        }
        if menuPaused != store.paused {
            menuPaused = store.paused
            pauseItem.title = store.paused ? L10n.text("Resume capture") : L10n.text("Pause capture")
            statusItem.button?.image = NSImage(systemSymbolName: store.paused ? "pause.circle" : "clipboard",
                                               accessibilityDescription: L10n.text("Buffer"))
        }
    }

    @objc private func togglePause() {
        store.setPaused(!store.paused)
        poll()
    }

    @objc private func toggleHistory() {
        if window?.isVisible == true {
            hideHistory()
        } else {
            showPanel(.compact)
        }
    }

    @objc private func openHistory() {
        if let window, window.isVisible {
            window.keys.send(.showHistory)
        } else {
            showPanel(.history)
        }
    }

    private func showPanel(_ mode: PanelMode) {
        rememberFrontmost()
        dismissCopyStatus()
        target = lastExternalApp.flatMap { $0.isTerminated ? nil : $0 }
        let hasAccessibility = AXIsProcessTrusted()
        placement = PanelPlacement.current(in: target, accessibilityGranted: hasAccessibility)
        if let placement {
            placementLog.info("Placement: app=\(self.target?.bundleIdentifier ?? "none", privacy: .public), accessibility=\(hasAccessibility, privacy: .public), source=\(placement.source.rawValue, privacy: .public)")
        }
        poll()
        self.mode = mode

        let panel: HistoryWindow
        if let window {
            panel = window
        } else {
            panel = HistoryWindow(contentRect: NSRect(x: 0, y: 0, width: CompactMenuMetrics.width,
                                                           height: CompactMenuMetrics.height(for: store.entries.count)),
                                  styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.title = L10n.text("Buffer")
            panel.isReleasedWhenClosed = false
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hidesOnDeactivate = false
            panel.animationBehavior = .none
            panel.level = .floating
            panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            panel.delegate = self
            window = panel
        }
        let root = HistoryView(store: store, keys: panel.keys, initialMode: mode, resize: { [weak self] mode in
            self?.resizePanel(to: mode)
        }, preview: { [weak self, weak panel] clip, row, inside in
            guard let self, let panel, let placement = self.placement else { return }
            self.hoverPreview.hover(clip, row: row, inside: inside, menu: panel, placement: placement)
        }, perform: { [weak self] clip, paste in
            self?.use(clip, paste: paste)
        }, close: { [weak self] in self?.hideHistory() },
           grantCaretAccess: hasAccessibility ? nil : { [weak self] in
               self?.hideHistory()
               self?.openAccessSettings()
           }, destination: target?.localizedName,
           destinationIcon: target?.icon, hotkeyLabel: hotkeyLabel)
        panel.hostRounded(root, radius: mode == .compact ? PanelCorners.compact : PanelCorners.history)
        panel.hasShadow = mode == .history
        if let frame = placement?.frame(for: mode, entries: store.entries.count) {
            panel.setFrame(frame, display: false)
        }
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    private func resizePanel(to mode: PanelMode) {
        guard let window, let frame = placement?.frame(for: mode, entries: store.entries.count) else { return }
        let switchingMode = self.mode != mode
        guard switchingMode || window.frame.integral != frame.integral else { return }
        self.mode = mode
        hoverPreview.dismiss()
        window.contentView?.layer?.cornerRadius = mode == .compact ? PanelCorners.compact : PanelCorners.history
        window.hasShadow = mode == .history
        if !switchingMode || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            window.setFrame(frame, display: true)
        } else {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.19
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                window.animator().setFrame(frame, display: true)
            }
        }
    }

    private func hideHistory() {
        hoverPreview.dismiss()
        guard let window else { return }
        window.orderOut(nil)
        // Let the current SwiftUI action finish before releasing its view tree.
        DispatchQueue.main.async { [weak window] in
            if let window, !window.isVisible { window.contentView = nil }
        }
    }

    private func use(_ clip: Clip, paste: Bool) {
        guard store.copy(clip) else { return }
        hideHistory()
        guard paste, let target, !target.isTerminated else { return }
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() {
            NSApp.yieldActivation(to: target)
            _ = target.activate(options: [])
        }
        pasteWhenActive(in: target, attempts: 14, changeCount: NSPasteboard.general.changeCount)
    }

    private func openInstalledCopy() -> Bool {
        let current = Bundle.main.bundleURL.resolvingSymlinksInPath()
        guard let id = Bundle.main.bundleIdentifier,
              let installed = ["/Applications/Buffer.app", "/Applications/Буфер.app"]
                .map({ URL(fileURLWithPath: $0, isDirectory: true).resolvingSymlinksInPath() })
                .first(where: { Bundle(url: $0)?.bundleIdentifier == id }),
              current != installed else { return false }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: id)
        if running.contains(where: { $0.bundleURL?.resolvingSymlinksInPath() == installed }) {
            NSApp.terminate(nil)
        } else {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.createsNewApplicationInstance = true
            configuration.activates = false
            NSWorkspace.shared.openApplication(at: installed, configuration: configuration) { _, error in
                DispatchQueue.main.async {
                    if let error {
                        self.accessLog.error("Could not start installed copy: \(error.localizedDescription, privacy: .public)")
                    }
                    NSApp.terminate(nil)
                }
            }
        }
        return true
    }

    private func reportAccess() {
        let accessibility = AXIsProcessTrusted()
        let postEvents = CGPreflightPostEventAccess()
        accessLog.notice("Permission check: accessibility=\(accessibility, privacy: .public), postEvents=\(postEvents, privacy: .public), path=\(Bundle.main.bundleURL.path, privacy: .public)")
    }

    @objc private func openAccessSettings() {
        reportAccess()
        dismissCopyStatus()
        if let settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(settings)
        }
    }

    private func showCopyStatus(needsAccess: Bool) {
        guard let placement else { return }
        dismissCopyStatus()
        let label = HStack(spacing: 9) {
            Image(systemName: "doc.on.doc").accessibilityHidden(true)
            Text(L10n.text("Copied · ⌘V"))
            if needsAccess {
                Button(L10n.text("Access Settings")) { [weak self] in self?.openAccessSettings() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial, in: Capsule())

        let compact = placement.frame(for: .compact, entries: store.entries.count)
        let width: CGFloat = needsAccess ? 286 : 160
        let frame = CGRect(x: compact.midX - width / 2, y: compact.midY - 18, width: width, height: 36)
        let overlay = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false)
        overlay.backgroundColor = .clear
        overlay.isOpaque = false
        overlay.level = .floating
        overlay.hasShadow = true
        overlay.isReleasedWhenClosed = false
        overlay.contentView = NSHostingView(rootView: label)
        overlay.orderFrontRegardless()
        toast = overlay
        DispatchQueue.main.asyncAfter(deadline: .now() + (needsAccess ? 6 : 2.5)) { [weak self, weak overlay] in
            guard let self, let overlay, self.toast === overlay else { return }
            self.dismissCopyStatus()
        }
    }

    private func dismissCopyStatus() {
        toast?.close()
        toast = nil
    }

    private func pasteWhenActive(in target: NSRunningApplication, attempts: Int, changeCount: Int) {
        guard attempts > 0, !target.isTerminated else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.035) { [weak self] in
            guard let self, !target.isTerminated, !self.windowIsOpen,
                  NSPasteboard.general.changeCount == changeCount else { return }
            let foreground = NSWorkspace.shared.frontmostApplication?.processIdentifier
            guard foreground == target.processIdentifier else {
                if foreground == nil || foreground == getpid() {
                    self.pasteWhenActive(in: target, attempts: attempts - 1, changeCount: changeCount)
                }
                return
            }
            let trusted = AXIsProcessTrusted()
            let isCurrent = {
                NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier
                    && NSPasteboard.general.changeCount == changeCount && !self.windowIsOpen
            }
            if trusted, EditorAccess.pasteFromMenu(in: target.processIdentifier, isCurrent: isCurrent) { return }
            guard isCurrent() else { return }
            guard CGPreflightPostEventAccess() else {
                self.reportAccess()
                self.showCopyStatus(needsAccess: !trusted)
                return
            }
            let source = CGEventSource(stateID: .combinedSessionState)
            guard let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else { return }
            down.flags = .maskCommand
            up.flags = .maskCommand
            down.post(tap: .cgSessionEventTap)
            up.post(tap: .cgSessionEventTap)
        }
    }

    private var windowIsOpen: Bool { window?.isVisible == true }
}

extension AppController: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) {
        #if SPARKLE
        guard let updater = updater?.updater else { return }
        automaticChecks?.state = updater.automaticallyChecksForUpdates ? .on : .off
        automaticInstall?.state = updater.automaticallyDownloadsUpdates ? .on : .off
        #endif
    }
}

extension AppController: NSWindowDelegate {
    func windowDidResignKey(_ notification: Notification) {
        guard let panel = notification.object as? HistoryWindow else { return }
        DispatchQueue.main.async { [weak self] in
            if panel.isVisible, !panel.isKeyWindow, panel.attachedSheet == nil, NSApp.modalWindow == nil {
                self?.hideHistory()
            }
        }
    }
}

@main
struct BufferApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        let controller = AppController()
        app.delegate = controller
        withExtendedLifetime(controller) { app.run() }
    }
}
