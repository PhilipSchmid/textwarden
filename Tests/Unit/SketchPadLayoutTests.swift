import AppKit
import STTextView
@testable import TextWarden
import XCTest

@MainActor
final class SketchPadLayoutTests: XCTestCase {
    private final class Editor: PlainTextSTTextView {
        var viewportWidth: CGFloat = 480

        override var visibleRect: NSRect {
            NSRect(x: 0, y: 0, width: viewportWidth, height: 240)
        }
    }

    func testViewportClipsGeometryButPreservesWholeFindingAndPopoverCount() throws {
        let editor = Editor(frame: NSRect(x: 0, y: 0, width: 480, height: 240))
        let text = "👩‍💻 Café mistke.\n" + String(repeating: "Another sentence.\n", count: 100)
        editor.text = text
        let manager = editor.textLayoutManager
        manager.textViewportLayoutController.layoutViewport()
        let layout = STTextLayoutInfo(textLayoutManager: manager, textContentManager: editor.textContentManager,
                                      textView: editor, scrollView: nil)
        let viewport = try XCTUnwrap(layout.viewportRange)
        XCTAssertLessThan(NSMaxRange(viewport), text.utf16.count)
        let start = "👩‍💻 Café ".unicodeScalars.count
        let end = text.unicodeScalars.count
        let errors = [
            GrammarErrorModel(start: start, end: end, message: "Long", severity: .warning, category: "Grammar", lintId: "Long"),
            GrammarErrorModel(start: end - 10, end: end - 2, message: "Hidden", severity: .warning, category: "Grammar", lintId: "Hidden"),
            GrammarErrorModel(start: 1, end: 2, message: "Invalid", severity: .warning, category: "Grammar", lintId: "Invalid"),
        ]
        let rects = UnderlineGeometryCalculator.calculateRectsFromSTLayout(
            for: errors, styleSuggestions: [], using: layout, sourceText: text,
            utf16Offsets: TextIndexConverter.utf16OffsetsByScalarOffset(in: text)
        )
        let first = try XCTUnwrap(rects.first)
        XCTAssertEqual(first.originalText, String(text.dropFirst("👩‍💻 Café ".count)))
        XCTAssertEqual(NSMaxRange(first.range), text.utf16.count)
        XCTAssertTrue(rects.allSatisfy { $0.lintId == "Long" })
        let popover = SuggestionPopover()
        popover.allErrors = Array(errors.prefix(2))
        XCTAssertEqual(popover.totalItemCount, 2)
    }

    func testFindingIndexIncludesLongOverlapsAndExcludesTouchingRanges() {
        let errors = [(0, 90), (5, 10), (40, 50), (55, 60), (100, 110)].map { start, end in
            GrammarErrorModel(start: start, end: end, message: "", severity: .warning, category: "Grammar", lintId: "test")
        }
        let offsets = Dictionary(uniqueKeysWithValues: (0 ... 110).map { ($0, $0) })
        let index = SketchUnderlineRangeIndex(errors: errors, styles: [], offsets: offsets)
        XCTAssertEqual(index.overlapping(NSRange(location: 50, length: 5)).grammar, [0])
        XCTAssertEqual(index.overlapping(NSRange(location: 55, length: 1)).grammar, [0, 3])
        XCTAssertEqual(index.overlapping(NSRange(location: 90, length: 10)).grammar, [])
    }

    func testContainerResizeDoesNotRequestAnotherConstraintPass() {
        let editor = Editor(frame: NSRect(x: 0, y: 0, width: 480, height: 240))
        editor.isHorizontallyResizable = false
        editor.text = String(repeating: "A sentence that wraps. ", count: 12)
        let manager = editor.textLayoutManager
        manager.ensureLayout(for: manager.documentRange)

        editor.updateConstraints()
        XCTAssertFalse(editor.needsUpdateConstraints)
        editor.viewportWidth = 240
        var resized = false
        // Model the synchronous invalidation sent by TextKit as it discards the old fragments.
        let observation = editor.textContainer.observe(\.size) { _, _ in
            MainActor.assumeIsolated {
                resized = true
                editor.needsUpdateConstraints = true
                XCTAssertFalse(editor.needsUpdateConstraints)
            }
        }
        editor.updateConstraints()
        observation.invalidate()
        XCTAssertTrue(resized)
        XCTAssertEqual(editor.textContainer.size.width, 240, accuracy: 1)
        XCTAssertFalse(editor.needsUpdateConstraints)

        editor.needsUpdateConstraints = true
        XCTAssertTrue(editor.needsUpdateConstraints)
    }
}
