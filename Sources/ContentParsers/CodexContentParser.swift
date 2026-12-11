import ApplicationServices

struct CodexContentParser: ContentParser {
    let bundleIdentifier = "com.openai.codex"
    let parserName = "Codex"

    func detectUIContext(element _: AXUIElement) -> String? { nil }
    func estimatedFontSize(context _: String?) -> CGFloat { AppConfiguration.codex.fontConfig.defaultSize }
    func spacingMultiplier(context _: String?) -> CGFloat { AppConfiguration.codex.fontConfig.spacingMultiplier }
    func horizontalPadding(context _: String?) -> CGFloat { AppConfiguration.codex.horizontalPadding }

    func shouldMonitorElement(_ element: AXUIElement) -> Bool {
        let attributes = [kAXRoleAttribute, "AXDOMClassList", kAXParentAttribute] as CFArray
        var result: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, attributes, [], &result) == .success,
              let values = result as? [AnyObject], values.count == 3,
              CFGetTypeID(values[2]) == AXUIElementGetTypeID()
        else { return false }

        var parentClasses: CFTypeRef?
        let parent = values[2] as! AXUIElement
        var pid: pid_t = 0
        guard AXUIElementCopyAttributeValue(parent, "AXDOMClassList" as CFString, &parentClasses) == .success,
              Self.isPrompt(role: values[0] as? String, classes: values[1] as? [String], parentClasses: parentClasses as? [String]),
              AXUIElementGetPid(element, &pid) == .success
        else { return false }

        // An editor in a background Codex window can also report AXFocused.
        let context = ApplicationContext(bundleIdentifier: bundleIdentifier, processID: pid, applicationName: parserName)
        return AccessibilityBridge.isFocusedElement(element, in: context) == true
    }

    static func isPrompt(role: String?, classes: [String]?, parentClasses: [String]?) -> Bool {
        // Other Codex editors also use ProseMirror. Only the prompt has a composer body
        // as its AX parent. The CSS module adds a build-specific suffix to its class.
        role == kAXTextAreaRole as String && classes?.contains("ProseMirror") == true
            && parentClasses?.contains(where: { $0.hasPrefix("ComposerLayoutBody-") }) == true
    }
}
