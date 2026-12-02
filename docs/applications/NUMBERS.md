# TextWarden for Apple Numbers on macOS

Double-click a cell containing text to edit it. TextWarden checks the text while the insertion point is in the cell. Selecting a cell for navigation or moving into the Format sidebar clears the cell’s suggestions.

## Support summary

| Item | Current behavior |
| --- | --- |
| Creator Studio bundle ID | `com.apple.Numbers` |
| Earlier bundle ID | `com.apple.iWork.Numbers` |
| Checked content | Text in the cell being edited |
| Visual underlines | Positioned using the cell editor’s text ranges |
| Correction method | Select the chosen occurrence in the cell editor and paste the correction |

## Live check

1. In a blank spreadsheet, enter `This are a definitly bad sentnce with wrong worrds zqxvtestt` in B2. Double-click the cell to place the caret in its text. With Harper, expect four findings and four underlines.
2. Replace the cell text with `First definitly. Then 🙂 definitly.` and apply `definitely` to the second underline. The first `definitly` should stay underlined. Choose Edit → Undo Paste to restore both misspellings.
3. Leave cell editing, select a formatting field, then double-click B2 again. The suggestions should return when the caret is back in the cell.

## Implementation

In Numbers 16.0 on macOS 27.2.1, the active cell editor exposes an `AXTextArea` beneath an `AXLayoutArea`. The registry maps both identifiers to the same editing behavior. [App registry](../../Sources/AppConfiguration/AppRegistry.swift) · [iWork editing behavior](../../Sources/AppConfiguration/Behaviors/IWorkBehavior.swift)
