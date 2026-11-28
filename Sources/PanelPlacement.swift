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

        let width = min(482, visibleFrame.width - 2 * inset)
        let height = min(122, visibleFrame.height - 2 * inset)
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
        let mouse = NSEvent.mouseLocation
        let caret = application.flatMap { CaretPosition.bounds(in: $0.processIdentifier) }
        let point = caret.map { CGPoint(x: $0.midX, y: $0.midY) } ?? mouse
        let screens = NSScreen.screens
        guard let screen = screens.first(where: { $0.frame.contains(point) })
                ?? screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return nil }
        let anchor: CGRect
        if let caret, screen.frame.contains(point) {
            anchor = caret
        } else if screen.visibleFrame.contains(mouse) {
            anchor = CGRect(origin: mouse, size: .zero)
        } else {
            anchor = CGRect(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY, width: 0, height: 0)
        }
        return PanelPlacement(anchor: anchor, visibleFrame: screen.visibleFrame)
    }
}

private enum CaretPosition {
    @MainActor
    static func bounds(in pid: pid_t) -> CGRect? {
        guard AXIsProcessTrusted(), let desktopTop = NSScreen.screens.first?.frame.maxY else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        guard let focused = read(kAXFocusedUIElementAttribute, of: app),
              CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let field = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(field, 0.08)
        guard read(kAXSubroleAttribute, of: field) as? String != kAXSecureTextFieldSubrole,
              let selection = read(kAXSelectedTextRangeAttribute, of: field),
              CFGetTypeID(selection) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(selection as! AXValue, .cfRange, &range), range.location >= 0 else { return nil }

        var insertion = CFRange(location: range.location, length: 0)
        var rect = bounds(for: &insertion, in: field)
        if rect == nil {
            // Some editors expose character boxes but have no rectangle for a zero-length range.
            var adjacent = CFRange(location: max(0, insertion.location - 1), length: 1)
            if let character = bounds(for: &adjacent, in: field) {
                rect = CGRect(x: insertion.location == 0 ? character.minX : character.maxX,
                              y: character.minY, width: 0, height: character.height)
            }
        }
        guard let rect else { return nil }
        return CGRect(x: rect.minX, y: desktopTop - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func read(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var output: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &output) == .success else { return nil }
        return output
    }

    private static func bounds(for range: inout CFRange, in field: AXUIElement) -> CGRect? {
        guard let value = AXValueCreate(.cfRange, &range) else { return nil }
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(field, kAXBoundsForRangeParameterizedAttribute as CFString,
                                                         value, &result) == .success,
              let result, CFGetTypeID(result) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(result as! AXValue, .cgRect, &rect), rect.height > 0, !rect.isInfinite,
              rect.minX.isFinite, rect.minY.isFinite else { return nil }
        return rect
    }
}
