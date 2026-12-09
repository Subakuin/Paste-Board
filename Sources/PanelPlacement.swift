import AppKit
import ApplicationServices

enum PanelPlacement {
    static let preferredSize = NSSize(width: 466, height: 491)

    static func frame(near element: AXUIElement?, pointer: NSPoint) -> NSRect? {
        let screens = NSScreen.screens
        guard let primary = screens.first else { return nil }

        if let element, let target = focusedInputBounds(of: element) {
            // Accessibility measures down from the primary display's top edge.
            let anchor = NSRect(x: target.minX + primary.frame.minX,
                                y: primary.frame.maxY - target.maxY,
                                width: target.width, height: target.height)
            let center = NSPoint(x: anchor.midX, y: anchor.midY)
            if let screen = screens.first(where: { $0.frame.contains(center) }) {
                return frame(near: anchor, in: screen.visibleFrame)
            }
        }

        let screen = screens.first(where: { $0.frame.contains(pointer) }) ?? primary
        return frame(near: NSRect(origin: pointer, size: .zero), in: screen.visibleFrame)
    }

    static func frame(near anchor: NSRect, in visibleFrame: NSRect) -> NSRect {
        let bounds = visibleFrame.insetBy(dx: 12, dy: 12)
        let gap: CGFloat = 8
        let belowEdge = min(max(anchor.minY - gap, bounds.minY), bounds.maxY)
        let aboveEdge = min(max(anchor.maxY + gap, bounds.minY), bounds.maxY)
        let below = belowEdge - bounds.minY
        let above = bounds.maxY - aboveEdge
        let placeBelow = below >= preferredSize.height || (above < preferredSize.height && below >= above)
        let sideHeight = placeBelow ? below : above
        let height = min(preferredSize.height, bounds.height, max(248, sideHeight))
        let width = min(preferredSize.width, bounds.width)
        let x = min(max(anchor.minX, bounds.minX), bounds.maxX - width)
        let y = placeBelow ? belowEdge - height : aboveEdge
        return NSRect(x: x, y: min(max(y, bounds.minY), bounds.maxY - height),
                      width: width, height: height)
    }

    static func focusedElement(in application: NSRunningApplication) -> AXUIElement? {
        guard AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(application.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.15)
        guard let focused = attribute(kAXFocusedUIElementAttribute, of: app),
              CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.15)
        return element
    }

    private static func focusedInputBounds(of element: AXUIElement) -> CGRect? {
        if let selection = attribute(kAXSelectedTextRangeAttribute, of: element),
           CFGetTypeID(selection) == AXValueGetTypeID() {
            var range = CFRange()
            if AXValueGetValue(selection as! AXValue, .cfRange, &range), range.location >= 0 {
                var insertionPoint = CFRange(location: range.location + range.length, length: 0)
                if let value = AXValueCreate(.cfRange, &insertionPoint) {
                    var result: CFTypeRef?
                    let status = AXUIElementCopyParameterizedAttributeValue(
                        element, kAXBoundsForRangeParameterizedAttribute as CFString, value, &result
                    )
                    if status == .success, let result, CFGetTypeID(result) == AXValueGetTypeID() {
                        var rect = CGRect.zero
                        if AXValueGetValue(result as! AXValue, .cgRect, &rect),
                           isValid(rect), rect.height > 0 {
                            return rect
                        }
                    }
                }
            }
        }

        guard let role = attribute(kAXRoleAttribute, of: element) as? String,
              [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role),
              let position = attribute(kAXPositionAttribute, of: element),
              let size = attribute(kAXSizeAttribute, of: element),
              CFGetTypeID(position) == AXValueGetTypeID(),
              CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(size as! AXValue, .cgSize, &dimensions) else { return nil }
        let rect = CGRect(origin: origin, size: dimensions)
        return isValid(rect) && !rect.isEmpty ? rect : nil
    }

    private static func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success ? result : nil
    }

    private static func isValid(_ rect: CGRect) -> Bool {
        rect.origin.x.isFinite && rect.origin.y.isFinite && rect.width.isFinite && rect.height.isFinite
    }
}
