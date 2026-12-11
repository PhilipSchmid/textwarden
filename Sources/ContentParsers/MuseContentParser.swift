import ApplicationServices

final class MuseContentParser: TextRunComposerParser {
    static let hostBundleID = "com.meta.endo"
    let bundleIdentifier = hostBundleID
    let parserName = "Meta Muse"
    var scrollAnchor: (editor: AXUIElement, run: AXUIElement, range: NSRange, bounds: CGRect)?

    private static func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    private static func parameterized(_ name: String, _ parameter: CFTypeRef, in element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, name as CFString, parameter, &value) == .success else { return nil }
        return value
    }

    private static func element(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func firstElement(in range: CFTypeRef?, of owner: AXUIElement) -> AXUIElement? {
        guard let range, CFGetTypeID(range) == AXTextMarkerRangeGetTypeID() else { return nil }
        let start = AXTextMarkerRangeCopyStartMarker(range as! AXTextMarkerRange)
        return element(parameterized("AXUIElementForTextMarker", start, in: owner))
    }

    static func isComposerButton(role: String?, classes: [String]?) -> Bool {
        role == kAXButtonRole as String && classes?.contains("cursor-text") == true
    }

    private static func isComposerButton(_ element: AXUIElement) -> Bool {
        isComposerButton(role: attribute(kAXRoleAttribute, of: element) as? String,
                         classes: attribute("AXDOMClassList", of: element) as? [String])
    }

    /// WebKit reports the enclosing button as focused and omits the textarea from its AXChildren.
    /// Its selection marker still points into the actual textarea, even when the draft is empty.
    static func focusedEditor(from focus: AXUIElement) -> AXUIElement? {
        if isPrompt(focus) { return focus }
        guard isComposerButton(focus),
              let leaf = firstElement(in: attribute("AXSelectedTextMarkerRange", of: focus), of: focus),
              let editor = element(attribute("AXEditableAncestor", of: leaf)), isPrompt(editor),
              let parent = element(attribute(kAXParentAttribute, of: editor)), CFEqual(parent, focus)
        else { return nil }
        return editor
    }

    private static func isPrompt(_ element: AXUIElement) -> Bool {
        guard attribute(kAXRoleAttribute, of: element) as? String == kAXTextAreaRole as String,
              attribute(kAXFocusedAttribute, of: element) as? Bool == true,
              let parent = Self.element(attribute(kAXParentAttribute, of: element))
        else { return false }
        return isComposerButton(parent)
    }

    func shouldMonitorElement(_ element: AXUIElement) -> Bool {
        Self.isPrompt(element)
    }

    /// The textarea has no child nodes or usable range bounds. Its own marker range exposes
    /// the static text run with editor-local UTF-16 offsets and exact bounds, including soft wraps.
    func textRun(in editor: AXUIElement) -> AXUIElement? {
        guard let run = Self.firstElement(in: Self.parameterized("AXTextMarkerRangeForUIElement", editor, in: editor), of: editor),
              Self.attribute(kAXRoleAttribute, of: run) as? String == kAXStaticTextRole as String,
              let owner = Self.element(Self.attribute("AXEditableAncestor", of: run)), CFEqual(owner, editor)
        else { return nil }
        return run
    }
}
