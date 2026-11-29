import AppKit
import ApplicationServices

enum PanelMode: Equatable {
    case compact, history
}

enum CompactMenuMetrics {
    static let width: CGFloat = 274
    static let rowHeight: CGFloat = 31
    static let rowSpacing: CGFloat = 2
    static let padding: CGFloat = 7
    static let footerHeight: CGFloat = 30
    static let footerSpacing: CGFloat = 4
    static let maxRows = 4

    static func height(for entries: Int) -> CGFloat {
        let rows = CGFloat(min(max(entries, 1), maxRows))
        return 2 * padding + rows * rowHeight + (rows - 1) * rowSpacing + footerHeight + 2 * footerSpacing + 1
    }
}

struct PanelPlacement {
    let anchor: CGRect
    let visibleFrame: CGRect

    func frame(for mode: PanelMode, entries: Int) -> CGRect {
        let inset: CGFloat = 12
        let available = visibleFrame.insetBy(dx: inset, dy: inset)
        if mode == .history {
            return CGRect(x: available.minX, y: available.minY, width: available.width, height: min(270, available.height))
        }

        let size = CGSize(width: min(CompactMenuMetrics.width, available.width),
                          height: min(CompactMenuMetrics.height(for: entries), available.height))
        return beside(anchor, top: anchor.midY + size.height / 2, size: size, gap: 12, in: available)
    }

    func previewFrame(beside menu: CGRect, row: Int, size: CGSize) -> CGRect {
        let available = visibleFrame.insetBy(dx: 12, dy: 12)
        let rowTop = menu.maxY - CompactMenuMetrics.padding
            - CGFloat(row) * (CompactMenuMetrics.rowHeight + CompactMenuMetrics.rowSpacing)
        let size = CGSize(width: min(size.width, available.width), height: min(size.height, available.height))
        return beside(menu, top: rowTop + 5, size: size, gap: 5, in: available)
    }

    private func beside(_ rect: CGRect, top: CGFloat, size: CGSize, gap: CGFloat, in available: CGRect) -> CGRect {
        let right = rect.maxX + gap
        let left = rect.minX - gap - size.width
        let y = min(max(top - size.height, available.minY), available.maxY - size.height)
        if right + size.width <= available.maxX {
            return CGRect(origin: CGPoint(x: max(available.minX, right), y: y), size: size)
        }
        if left >= available.minX {
            return CGRect(origin: CGPoint(x: min(left, available.maxX - size.width), y: y), size: size)
        }

        let x = min(max(rect.midX - size.width / 2, available.minX), available.maxX - size.width)
        let above = rect.maxY + gap
        let below = rect.minY - gap - size.height
        let avoidOverlap = above + size.height <= available.maxY ? above : below
        return CGRect(origin: CGPoint(x: x, y: min(max(avoidOverlap, available.minY), available.maxY - size.height)),
                      size: size)
    }

    @MainActor
    static func current(in application: NSRunningApplication?) -> PanelPlacement? {
        let screens = NSScreen.screens
        guard let primary = screens.first else { return nil }

        func cocoa(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX, y: primary.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        }

        let app = AXIsProcessTrusted() ? application.map { EditorAccess.application($0.processIdentifier) } : nil
        let anchor: CGRect?
        switch app.flatMap(EditorAccess.anchor(in:)) {
        case .caret(let rect), .line(let rect):
            anchor = cocoa(rect)
        case .field(let rect):
            let lineHeight = min(rect.height, 24)
            anchor = CGRect(x: rect.minX + 10, y: cocoa(rect).maxY - lineHeight, width: 0, height: lineHeight)
        case nil:
            anchor = nil
        }
        if let anchor, let screen = screens.first(where: { $0.frame.contains(CGPoint(x: anchor.midX, y: anchor.midY)) }) {
            return PanelPlacement(anchor: anchor, visibleFrame: screen.visibleFrame)
        }

        let editorWindow = app.flatMap(EditorAccess.focusedWindow(in:))
            ?? application.flatMap { frontWindow(of: $0.processIdentifier) }
        if let editorWindow {
            let frame = cocoa(editorWindow)
            let placements = screens.compactMap { screen -> (CGRect, CGRect)? in
                let visible = screen.visibleFrame
                let overlap = visible.intersection(frame)
                return overlap.isEmpty ? nil : (visible, overlap)
            }
            if let (visible, overlap) = placements.max(by: { $0.1.width * $0.1.height < $1.1.width * $1.1.height }) {
                return PanelPlacement(anchor: CGRect(x: overlap.midX, y: overlap.midY, width: 0, height: 0),
                                      visibleFrame: visible)
            }
        }

        let frame = (NSScreen.main ?? primary).visibleFrame
        return PanelPlacement(anchor: CGRect(x: frame.midX, y: frame.midY, width: 0, height: 0),
                              visibleFrame: frame)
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
