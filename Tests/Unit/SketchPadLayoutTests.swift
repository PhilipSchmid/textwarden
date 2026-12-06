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
