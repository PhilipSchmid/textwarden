import ApplicationServices

final class DeepSeekHarnessContentParser: TextRunComposerParser {
    let bundleIdentifier = "com.deepseek.dsh"
    let parserName = "DeepSeek Harness"
    var scrollAnchor: (editor: AXUIElement, run: AXUIElement, range: NSRange, bounds: CGRect)?

    func shouldMonitorElement(_ element: AXUIElement) -> Bool {
        var role: CFTypeRef?
        var parent: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role) == .success,
              role as? String == kAXTextAreaRole as String,
              AXUIElementCopyAttributeValue(element, kAXParentAttribute as CFString, &parent) == .success,
              let parent, CFGetTypeID(parent) == AXUIElementGetTypeID()
        else { return false }

        return Self.isComposer(inputClasses: classes(of: element), parentClasses: classes(of: parent as! AXUIElement))
    }

    private func classes(of element: AXUIElement) -> [String] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, "AXDOMClassList" as CFString, &value) == .success else { return [] }
        return value as? [String] ?? []
    }

    static func isComposer(inputClasses: [String], parentClasses: [String]) -> Bool {
        // The CSS module prefix changes between builds. The input and its grow container share it.
        inputClasses.contains { name in
            name.hasSuffix("_input") && parentClasses.contains(name.dropLast("_input".count) + "_grow")
        }
    }
}
