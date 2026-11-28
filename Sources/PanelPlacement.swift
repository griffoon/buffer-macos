import AppKit
import ApplicationServices

enum PanelMode: Equatable {
    case compact, history
}

struct PanelPlacement {
    let anchor: CGRect
    let visibleFrame: CGRect

    func frame(for mode: PanelMode) -> CGRect {
        let inset: CGFloat = 12
        if mode == .history {
            return CGRect(x: visibleFrame.minX + inset, y: visibleFrame.minY + inset,
                          width: visibleFrame.width - 2 * inset, height: min(270, visibleFrame.height - 2 * inset))
        }

        let width = min(502, visibleFrame.width - 2 * inset)
        let height = min(72, visibleFrame.height - 2 * inset)
        let gap: CGFloat = 9
        let x = min(max(anchor.midX - width / 2, visibleFrame.minX + inset),
                    visibleFrame.maxX - width - inset)
        let above = anchor.maxY + gap
        let below = anchor.minY - height - gap
        let fitsAbove = above + height <= visibleFrame.maxY - inset
        let fitsBelow = below >= visibleFrame.minY + inset
        let preferred = fitsAbove || !fitsBelow ? above : below
        let y = min(max(preferred, visibleFrame.minY + inset), visibleFrame.maxY - height - inset)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    @MainActor
    static func current(in application: NSRunningApplication?) -> PanelPlacement? {
        let screens = NSScreen.screens
        guard let primary = screens.first else { return nil }

        func cocoa(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX, y: primary.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        }

        let app = AXIsProcessTrusted() ? application.map { EditorAccess.application($0.processIdentifier) } : nil
        let editor = app.flatMap(EditorAccess.anchor(in:))
        let anchor: CGRect?
        switch editor {
        case .caret(let rect):
            anchor = cocoa(rect)
        case .field(let rect):
            anchor = CGRect(x: rect.minX + 10, y: cocoa(rect).maxY - min(rect.height, 24), width: 0,
                            height: min(rect.height, 24))
        case nil:
            let window = app.flatMap(EditorAccess.focusedWindow(in:))
                ?? application.flatMap { frontWindow(of: $0.processIdentifier) }
            anchor = window.map {
                let frame = cocoa($0)
                return CGRect(x: frame.midX, y: frame.midY, width: 0, height: 0)
            }
        }

        let screen = anchor.flatMap { rect in
            screens.first { $0.frame.contains(CGPoint(x: rect.midX, y: rect.midY)) }
        } ?? NSScreen.main ?? primary
        let fallback = CGRect(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY, width: 0, height: 0)
        return PanelPlacement(anchor: anchor ?? fallback, visibleFrame: screen.visibleFrame)
    }

    private static func frontWindow(of pid: pid_t) -> CGRect? {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]] else { return nil }
        for window in windows {
            guard (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
                  (window[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  rect.width > 120, rect.height > 80 else { continue }
            return rect
        }
        return nil
    }
}
