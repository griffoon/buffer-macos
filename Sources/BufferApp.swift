import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Combine
import SwiftUI

enum HistoryKey {
    case move(Int), tab(Int), paste, copy, search, settings, dismiss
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
    private var target: NSRunningApplication?
    private var lastExternalApp: NSRunningApplication?
    private var timer: Timer?
    private var hotkey: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private var hotkeyLabel: String?
    private var nextPrune = Date()
    private var menuPaused: Bool?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        // Preserve the history directory used before the app was renamed.
        store = ClipboardStore(directory: support.appendingPathComponent("Srez", isDirectory: true))

        installHotkey()
        installMenu()
        rememberFrontmost()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(applicationActivated), name: NSWorkspace.didActivateApplicationNotification, object: nil
        )
        timer = Timer(timeInterval: 0.25, target: self, selector: #selector(poll), userInfo: nil, repeats: true)
        if let timer { RunLoop.main.add(timer, forMode: .common) }
        showHistory()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showHistory()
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
        let editMenu = NSMenu(title: "Правка")
        editItem.submenu = editMenu
        editMenu.addItem(withTitle: "Вырезать", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Копировать", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Вставить", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Выбрать всё", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        NSApp.mainMenu = mainMenu

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "clipboard", accessibilityDescription: "Буфер")
        statusItem.button?.toolTip = "Буфер — история буфера обмена"
        let menu = NSMenu()
        let history = menu.addItem(withTitle: "Открыть историю", action: #selector(toggleHistory), keyEquivalent: "")
        history.target = self
        if let hotkeyLabel {
            history.title += "    \(hotkeyLabel)"
        } else {
            let unavailable = menu.addItem(withTitle: "Глобальная клавиша занята", action: nil, keyEquivalent: "")
            unavailable.isEnabled = false
        }
        pauseItem = menu.addItem(withTitle: "Приостановить запись", action: #selector(togglePause), keyEquivalent: "")
        pauseItem.target = self
        menu.addItem(NSMenuItem.separator())
        let quit = menu.addItem(withTitle: "Выйти из Буфера", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        statusItem.menu = menu
    }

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
    }

    @objc private func poll() {
        let app = NSWorkspace.shared.frontmostApplication
        let source = app?.processIdentifier == getpid() ? nil : app
        store.poll(source: source?.localizedName ?? "Буфер обмена", bundleID: source?.bundleIdentifier)
        if Date() >= nextPrune {
            store.prune()
            nextPrune = Date().addingTimeInterval(60)
        }
        if menuPaused != store.paused {
            menuPaused = store.paused
            pauseItem.title = store.paused ? "Возобновить запись" : "Приостановить запись"
            statusItem.button?.image = NSImage(systemSymbolName: store.paused ? "pause.circle" : "clipboard",
                                               accessibilityDescription: "Буфер")
        }
    }

    func applicationDidResignActive(_ notification: Notification) {
        if window?.attachedSheet == nil && NSApp.modalWindow == nil { window?.orderOut(nil) }
    }

    @objc private func togglePause() {
        store.setPaused(!store.paused)
        poll()
    }

    @objc private func toggleHistory() {
        if window?.isKeyWindow == true {
            hideHistory()
        } else {
            showHistory()
        }
    }

    private func showHistory() {
        if window?.isKeyWindow == true { return }
        rememberFrontmost()
        poll()
        target = lastExternalApp.flatMap { $0.isTerminated ? nil : $0 }

        let panel: HistoryWindow
        if let window {
            panel = window
        } else {
            panel = HistoryWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 240),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            panel.title = "Буфер"
            panel.isReleasedWhenClosed = false
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = false
            panel.animationBehavior = .none
            panel.level = .floating
            panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            window = panel
        }
        let root = HistoryView(store: store, keys: panel.keys, perform: { [weak self] clip, paste in
            self?.use(clip, paste: paste)
        }, close: { [weak self] in self?.hideHistory() }, destination: target?.localizedName,
           destinationIcon: target?.icon, hotkeyLabel: hotkeyLabel)
        panel.contentView = NSHostingView(rootView: root)
        if let frame = (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main)?.visibleFrame {
            let width = min(1040, frame.width - 32)
            let height: CGFloat = 240
            panel.setFrame(NSRect(x: frame.midX - width / 2, y: frame.minY + 16,
                                  width: width, height: height), display: false)
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    private func hideHistory() {
        window?.orderOut(nil)
        _ = target?.activate(options: [])
    }

    private func use(_ clip: Clip, paste: Bool) {
        guard store.copy(clip) else { return }
        guard paste, let target, !target.isTerminated else {
            hideHistory()
            return
        }
        guard AXIsProcessTrusted() else {
            let alert = NSAlert()
            alert.messageText = "Элемент скопирован"
            alert.informativeText = "Вставьте его вручную через ⌘V. Для автоматической вставки разрешите приложению «Буфер» доступ в разделе «Конфиденциальность и безопасность → Универсальный доступ»."
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Открыть настройки")
            let response = alert.runModal()
            hideHistory()
            if response == .alertSecondButtonReturn {
                let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
            }
            return
        }
        hideHistory()
        pasteWhenActive(in: target, attempts: 15, changeCount: NSPasteboard.general.changeCount)
    }

    private func pasteWhenActive(in target: NSRunningApplication, attempts: Int, changeCount: Int) {
        guard attempts > 0, !target.isTerminated else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.07) { [weak self] in
            guard NSPasteboard.general.changeCount == changeCount else { return }
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier else {
                self?.pasteWhenActive(in: target, attempts: attempts - 1, changeCount: changeCount)
                return
            }
            let source = CGEventSource(stateID: .privateState)
            guard let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else { return }
            down.flags = .maskCommand
            up.flags = .maskCommand
            down.postToPid(target.processIdentifier)
            up.postToPid(target.processIdentifier)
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
