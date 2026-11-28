import AppKit
import ApplicationServices
import Carbon.HIToolbox

enum EditorAccess {
    enum Anchor {
        case caret(CGRect)
        case field(CGRect)
    }

    static func application(_ pid: pid_t) -> AXUIElement {
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.075)
        return element
    }

    static func anchor(in app: AXUIElement) -> Anchor? {
        guard let focused = element(attribute(kAXFocusedUIElementAttribute, of: app)) else { return nil }
        AXUIElementSetMessagingTimeout(focused, 0.075)
        guard attribute(kAXSubroleAttribute, of: focused) as? String != kAXSecureTextFieldSubrole else { return nil }

        if let selection = range(attribute(kAXSelectedTextRangeAttribute, of: focused)) {
            if let rect = textBounds(CFRange(location: selection.location, length: 0), in: focused) {
                return .caret(rect)
            }
            if selection.length > 0, let rect = textBounds(selection, in: focused) {
                return .caret(CGRect(x: rect.minX, y: rect.minY, width: 0, height: rect.height))
            }
            let line = attribute(kAXInsertionPointLineNumberAttribute, of: focused) as? NSNumber
            let lineRange = line.flatMap { range(parameter(kAXRangeForLineParameterizedAttribute, $0, of: focused)) }
            let atLineStart = selection.location == 0 || selection.location == lineRange?.location
            let adjacent = CFRange(location: atLineStart ? selection.location : selection.location - 1, length: 1)
            if let rect = textBounds(adjacent, in: focused) {
                return .caret(CGRect(x: atLineStart ? rect.minX : rect.maxX, y: rect.minY,
                                     width: 0, height: rect.height))
            }
        }

        // Web editors can publish geometry through an opaque text marker range.
        if let markers = attribute("AXSelectedTextMarkerRange", of: focused),
           let rect = rect(parameter("AXBoundsForTextMarkerRange", markers, of: focused)),
           !rect.isNull, rect.height > 0 {
            return .caret(CGRect(x: rect.minX, y: rect.minY, width: 0, height: rect.height))
        }

        let role = attribute(kAXRoleAttribute, of: focused) as? String
        if role == kAXTextFieldRole || role == kAXTextAreaRole || role == kAXComboBoxRole,
           let field = bounds(of: focused) {
            return .field(field)
        }
        return nil
    }

    static func focusedWindow(in app: AXUIElement) -> CGRect? {
        element(attribute(kAXFocusedWindowAttribute, of: app)).flatMap(bounds(of:))
    }

    @MainActor
    static func pasteFromMenu(in pid: pid_t, isCurrent: () -> Bool) -> Bool {
        let app = application(pid)
        guard let bar = element(attribute(kAXMenuBarAttribute, of: app)) else { return false }

        let menus = children(of: bar)
        let editTitles: Set<String> = ["Edit", "Правка", "Редактирование"]
        let edit = menus.first { menu in
            (attribute(kAXTitleAttribute, of: menu) as? String).map(editTitles.contains) == true
        }
        let ordered = edit.map { item in [item] + menus.filter { !CFEqual($0, item) } } ?? menus

        let deadline = ProcessInfo.processInfo.systemUptime + 0.22
        for menu in ordered {
            let items = children(of: menu).flatMap(children(of:))
            for item in items {
                guard ProcessInfo.processInfo.systemUptime < deadline else { return false }
                let key = (attribute(kAXMenuItemCmdCharAttribute, of: item) as? String)?.lowercased()
                if key != "v" && key != "м" {
                    guard key != nil,
                          (attribute(kAXMenuItemCmdVirtualKeyAttribute, of: item) as? NSNumber)?.intValue == kVK_ANSI_V else {
                        continue
                    }
                }
                guard (attribute(kAXMenuItemCmdModifiersAttribute, of: item) as? NSNumber)?.intValue == 0,
                      (attribute(kAXEnabledAttribute, of: item) as? NSNumber)?.boolValue == true else { continue }
                guard isCurrent() else { return false }
                return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
            }
        }
        return false
    }

    private static func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var output: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &output) == .success else { return nil }
        return output
    }

    private static func parameter(_ name: String, _ argument: CFTypeRef, of element: AXUIElement) -> CFTypeRef? {
        var output: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, name as CFString, argument, &output) == .success else { return nil }
        return output
    }

    private static func element(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func children(of element: AXUIElement) -> [AXUIElement] {
        attribute(kAXChildrenAttribute, of: element) as? [AXUIElement] ?? []
    }

    private static func value(_ value: CFTypeRef?) -> AXValue? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        return (value as! AXValue)
    }

    private static func range(_ raw: CFTypeRef?) -> CFRange? {
        var result = CFRange()
        guard let value = value(raw), AXValueGetValue(value, .cfRange, &result), result.location >= 0 else { return nil }
        return result
    }

    private static func rect(_ raw: CFTypeRef?) -> CGRect? {
        var result = CGRect.zero
        guard let value = value(raw), AXValueGetValue(value, .cgRect, &result),
              result.minX.isFinite, result.minY.isFinite, !result.isInfinite else { return nil }
        return result
    }

    private static func textBounds(_ request: CFRange, in element: AXUIElement) -> CGRect? {
        var request = request
        guard let argument = AXValueCreate(.cfRange, &request),
              let rect = rect(parameter(kAXBoundsForRangeParameterizedAttribute, argument, of: element)),
              rect.height > 0 else { return nil }
        return rect
    }

    private static func bounds(of element: AXUIElement) -> CGRect? {
        guard let position = value(attribute(kAXPositionAttribute, of: element)),
              let size = value(attribute(kAXSizeAttribute, of: element)) else { return nil }
        var origin = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(position, .cgPoint, &origin), AXValueGetValue(size, .cgSize, &dimensions),
              dimensions.width > 0, dimensions.height > 0, origin.x.isFinite, origin.y.isFinite else { return nil }
        return CGRect(origin: origin, size: dimensions)
    }
}
