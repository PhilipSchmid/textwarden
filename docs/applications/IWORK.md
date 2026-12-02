# Apple Numbers and Keynote

TextWarden follows the insertion point in the active cell or slide text. Double-click a text cell in Numbers, or double-click text inside a Keynote title or text box. Leaving text edit mode clears suggestions. Formatting controls, selected cells, and slide thumbnails are outside the writing surface.

| App | Creator Studio bundle ID | Earlier bundle ID | Writing surface |
| --- | --- | --- | --- |
| Numbers | `com.apple.Numbers` | `com.apple.iWork.Numbers` | Text inside the cell being edited |
| Keynote | `com.apple.Keynote` | `com.apple.iWork.Keynote` | Title or text box being edited |

## Live check

Use an empty spreadsheet or presentation. Type `This are a definitly bad sentnce with wrong worrds zqxvtestt` in B2 or in a slide title. While the caret is inside the text, check for grammar findings and underlines. Apply the correction for `definitly` and undo it. Repeat with `First definitly. Then 🙂 definitly.` and choose the second underline. The first spelling must remain unchanged, and Undo Paste must restore both misspellings. Leave the editor, select a formatting field, then return and verify that suggestions follow the text.

Creator Studio 16.0 exposes these editors as an `AXTextArea` under an `AXLayoutArea` on macOS 27.2.1. A selected cell exposes table navigation until editing starts. See the [Pages integration guide](PAGES.md) for document bodies, headers, and focus recovery.
