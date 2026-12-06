import ApplicationServices

final class T3CodeContentParser: TextRunComposerParser {
    let bundleIdentifier = "com.t3tools.t3code"
    let parserName = "T3 Code"

    /// TipTap can scroll without a wheel event or an accessibility notification.
    var scrollAnchor: (editor: AXUIElement, run: AXUIElement, range: NSRange, bounds: CGRect)?

    func shouldMonitorElement(_ element: AXUIElement) -> Bool {
        var classes: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, "AXDOMClassList" as CFString, &classes) == .success else { return false }
        return (classes as? [String])?.contains("composer-tiptap") == true
    }
}
