import AppKit
import ApplicationServices
import Carbon.HIToolbox

enum EditorAccess {
    private static let webAreaRole = "AXWebArea"

    enum Anchor {
        case caret(CGRect)
        case line(CGRect)
        case field(CGRect)
    }

    static func application(_ pid: pid_t) -> AXUIElement {
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.075)
        return element
    }

    static func anchor(in app: AXUIElement) -> Anchor? {
        let deadline = ProcessInfo.processInfo.systemUptime + 0.16
        var pid: pid_t = 0
        AXUIElementGetPid(app, &pid)

        let system = AXUIElementCreateSystemWide()
        let systemFocus = element(attribute(kAXFocusedUIElementAttribute, of: system))
        let appFocus = element(attribute(kAXFocusedUIElementAttribute, of: app))
        var candidates: [AXUIElement] = []
        if let systemFocus, belongsToApplication(systemFocus, pid: pid) { candidates.append(systemFocus) }
        if let appFocus, !candidates.contains(where: { CFEqual($0, appFocus) }) { candidates.append(appFocus) }

        var approximate: Anchor?
        for focused in candidates {
            var candidate = focused
            for _ in 0..<3 {
                guard ProcessInfo.processInfo.systemUptime < deadline else { break }
                AXUIElementSetMessagingTimeout(candidate, 0.06)
                switch anchor(of: candidate) {
                case .caret(let rect): return .caret(rect)
                case .line(let rect):
                    if case .line = approximate { break }
                    approximate = .line(rect)
                case .field(let rect): approximate = approximate ?? .field(rect)
                case nil: break
                }
                guard let child = element(attribute(kAXFocusedUIElementAttribute, of: candidate))
                          ?? focusedDescendant(of: candidate, deadline: deadline),
                      !CFEqual(candidate, child) else { break }
                candidate = child
            }
        }
        return approximate
    }

    private static func belongsToApplication(_ element: AXUIElement, pid: pid_t) -> Bool {
        var actual: pid_t = 0
        return AXUIElementGetPid(element, &actual) == .success && actual == pid
    }

    private static func focusedDescendant(of parent: AXUIElement, deadline: TimeInterval) -> AXUIElement? {
        let containers = [kAXGroupRole, kAXScrollAreaRole, kAXWindowRole, webAreaRole]
        guard let role = attribute(kAXRoleAttribute, of: parent) as? String, containers.contains(role) else { return nil }
        var queue = visibleChildren(of: parent)
        var index = 0
        while index < queue.count, index < 12, ProcessInfo.processInfo.systemUptime < deadline {
            let candidate = queue[index]
            index += 1
            AXUIElementSetMessagingTimeout(candidate, 0.025)
            let metadata = attributes([kAXFocusedAttribute, kAXRoleAttribute], of: candidate)
            if metadata[kAXFocusedAttribute] as? Bool == true { return candidate }
            if queue.count < 12, let role = metadata[kAXRoleAttribute] as? String, containers.contains(role) {
                queue.append(contentsOf: visibleChildren(of: candidate).prefix(12 - queue.count))
            }
        }
        return nil
    }

    private static func visibleChildren(of parent: AXUIElement) -> [AXUIElement] {
        var output: CFArray?
        if AXUIElementCopyAttributeValues(parent, kAXVisibleChildrenAttribute as CFString, 0, 12, &output) == .success,
           let children = output as? [AXUIElement], !children.isEmpty {
            return children
        }
        output = nil
        guard AXUIElementCopyAttributeValues(parent, kAXChildrenAttribute as CFString, 0, 12, &output) == .success
        else { return [] }
        return output as? [AXUIElement] ?? []
    }

    private static func anchor(of field: AXUIElement) -> Anchor? {
        let names = [kAXSubroleAttribute, kAXRoleAttribute, kAXSelectedTextRangeAttribute,
                     kAXVisibleCharacterRangeAttribute, kAXInsertionPointLineNumberAttribute,
                     kAXPositionAttribute, kAXSizeAttribute, "AXFrame"]
        let metadata = attributes(names, of: field)
        guard !metadata.isEmpty, metadata[kAXSubroleAttribute] as? String != kAXSecureTextFieldSubrole else { return nil }

        let role = metadata[kAXRoleAttribute] as? String
        let editable = role == kAXTextFieldRole || role == kAXTextAreaRole || role == kAXComboBoxRole
        guard editable || role == webAreaRole || role == kAXGroupRole else { return nil }
        let selection = range(metadata[kAXSelectedTextRangeAttribute] as CFTypeRef?)
        let bounds = rect(metadata["AXFrame"] as CFTypeRef?).flatMap { $0.isEmpty ? nil : $0 }
            ?? bounds(position: metadata[kAXPositionAttribute], size: metadata[kAXSizeAttribute])
        let viewport = bounds?.insetBy(dx: -8, dy: -12)
        func isNearField(_ rect: CGRect) -> Bool {
            guard rect.height > 0, rect.height < 150 else { return false }
            return viewport?.contains(CGPoint(x: rect.minX, y: rect.midY)) ?? true
        }

        let line = metadata[kAXInsertionPointLineNumberAttribute] as? NSNumber
        let visible = range(metadata[kAXVisibleCharacterRangeAttribute] as CFTypeRef?)
        if let selection, let offset = insertionOffset(selection, visible: visible),
           offset != 0 || (line?.intValue ?? 0) <= 0,
           let rect = caretBounds(at: offset, in: field), isNearField(rect) {
            return .caret(rect)
        }

        // Browser editors can expose the selection through an opaque marker instead of an integer range.
        if let markers = attribute("AXSelectedTextMarkerRange", of: field),
           let rect = rect(parameter("AXBoundsForTextMarkerRange", markers, of: field)), isNearField(rect) {
            return .caret(CGRect(x: rect.minX, y: rect.minY, width: 0, height: rect.height))
        }

        if let line, line.intValue >= 0,
           let lineRange = range(parameter(kAXRangeForLineParameterizedAttribute, line, of: field)),
           let rect = textBounds(CFRange(location: lineRange.location, length: min(1, lineRange.length)), in: field),
           isNearField(rect) {
            return .line(CGRect(x: rect.minX, y: rect.minY, width: 0, height: rect.height))
        }
        if editable {
            return bounds.map(Anchor.field)
        }
        return nil
    }

    private static func caretBounds(at offset: Int, in field: AXUIElement) -> CGRect? {
        if let rect = textBounds(CFRange(location: offset, length: 0), in: field),
           rect.width <= max(8, rect.height * 0.75) {
            return rect
        }

        // The next glyph gives the new line at a wrap. At the end, use the previous glyph.
        if let next = textBounds(CFRange(location: offset, length: 1), in: field) {
            return CGRect(x: next.minX, y: next.minY, width: 0, height: next.height)
        }
        if offset > 0, let previous = textBounds(CFRange(location: offset - 1, length: 1), in: field) {
            return CGRect(x: previous.maxX, y: previous.minY, width: 0, height: previous.height)
        }
        return nil
    }

    static func insertionOffset(_ selection: CFRange, visible: CFRange?) -> Int? {
        guard selection.location >= 0, selection.location < Int.max, selection.length >= 0 else { return nil }
        guard let visible else { return selection.location }
        guard visible.location >= 0, visible.length >= 0,
              selection.location >= visible.location,
              selection.location - visible.location <= visible.length else { return nil }
        return selection.location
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

    private static func attributes(_ names: [String], of element: AXUIElement) -> [String: Any] {
        var output: CFArray?
        let result = AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &output)
        if result == .success, let values = output as? [Any], values.count == names.count {
            return Dictionary(uniqueKeysWithValues: zip(names, values))
        }
        if result == .cannotComplete || result == .invalidUIElement || result == .apiDisabled { return [:] }
        return Dictionary(uniqueKeysWithValues: names.compactMap { name in
            attribute(name, of: element).map { (name, $0) }
        })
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
        guard let value = value(raw), AXValueGetValue(value, .cfRange, &result),
              result.location >= 0, result.length >= 0 else { return nil }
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
        let geometry = attributes([kAXPositionAttribute, kAXSizeAttribute], of: element)
        return bounds(position: geometry[kAXPositionAttribute], size: geometry[kAXSizeAttribute])
    }

    private static func bounds(position: Any?, size: Any?) -> CGRect? {
        guard let position = value(position as CFTypeRef?),
              let size = value(size as CFTypeRef?) else { return nil }
        var origin = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(position, .cgPoint, &origin), AXValueGetValue(size, .cgSize, &dimensions),
              dimensions.width > 0, dimensions.width.isFinite, dimensions.height > 0, dimensions.height.isFinite,
              origin.x.isFinite, origin.y.isFinite else { return nil }
        return CGRect(origin: origin, size: dimensions)
    }
}
