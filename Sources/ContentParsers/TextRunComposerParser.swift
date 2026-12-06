import ApplicationServices

protocol TextRunComposerParser: AnyObject, ContentParser {
    var scrollAnchor: (editor: AXUIElement, run: AXUIElement, range: NSRange, bounds: CGRect)? { get set }
}

extension TextRunComposerParser {
    func detectUIContext(element _: AXUIElement) -> String? {
        nil
    }

    func estimatedFontSize(context _: String?) -> CGFloat {
        14
    }

    func spacingMultiplier(context _: String?) -> CGFloat {
        1
    }

    func horizontalPadding(context _: String?) -> CGFloat {
        0
    }

    func preprocessText(_ text: String) -> String? {
        // An empty composer paragraph can expose just a newline.
        text.allSatisfy(\.isWhitespace) ? "" : text
    }
}
