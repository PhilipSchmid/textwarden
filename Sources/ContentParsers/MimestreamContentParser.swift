import ApplicationServices

struct MimestreamContentParser: ContentParser {
    static let hostBundleID = "com.mimestream.Mimestream"

    /// Mimestream 1.10.8's subject cell has an AppKit identifier but no accessible label.
    private static let subjectIdentifier = "_NS:144"

    let bundleIdentifier = Self.hostBundleID
    let parserName = "Mimestream"

    func detectUIContext(element _: AXUIElement) -> String? { nil }

    func estimatedFontSize(context _: String?) -> CGFloat {
        AppConfiguration.mimestream.fontConfig.defaultSize
    }

    func spacingMultiplier(context _: String?) -> CGFloat {
        AppConfiguration.mimestream.fontConfig.spacingMultiplier
    }

    func horizontalPadding(context _: String?) -> CGFloat {
        AppConfiguration.mimestream.horizontalPadding
    }

    func shouldMonitorElement(_ element: AXUIElement) -> Bool {
        let call = AXClient.perform(bundleID: bundleIdentifier, attribute: "MimestreamComposeField") {
            Self.isFocusedComposeField(element)
        }
        return call?.value == true
    }

    private static func isFocusedComposeField(_ element: AXUIElement) -> Bool {
        guard let role = attribute(kAXRoleAttribute, on: element) as? String,
              [kAXTextFieldRole as String, kAXTextAreaRole as String].contains(role),
              attribute(kAXFocusedAttribute, on: element) as? Bool == true,
              let window = axElement(attribute(kAXWindowAttribute, on: element)),
              let children = attribute(kAXChildrenAttribute, on: window) as? [AXUIElement],
              let subject = children.prefix(50).first(where: isSubjectField)
        else { return false }

        if role == kAXTextFieldRole as String {
            return CFEqual(element, subject)
        }

        let parent = axElement(attribute(kAXParentAttribute, on: element))
        let parentRole = parent.flatMap { attribute(kAXRoleAttribute, on: $0) as? String }
        return parentRole == "AXWebArea"
    }

    private static func isSubjectField(_ element: AXUIElement) -> Bool {
        attribute(kAXRoleAttribute, on: element) as? String == kAXTextFieldRole as String
            && attribute(kAXIdentifierAttribute, on: element) as? String == subjectIdentifier
    }

    private static func attribute(_ name: String, on element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    private static func axElement(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeBitCast(value, to: AXUIElement.self)
    }
}
