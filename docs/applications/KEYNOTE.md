# TextWarden for Apple Keynote on macOS

Double-click the text in a slide title or text box to place the insertion point. TextWarden shows suggestions for that editor. Moving focus to a slide thumbnail or a formatting control clears the suggestions.

## Support summary

| Item | Current behavior |
| --- | --- |
| Creator Studio bundle ID | `com.apple.Keynote` |
| Earlier bundle ID | `com.apple.iWork.Keynote` |
| Checked content | The slide title or text box being edited |
| Visual underlines | Positioned using the slide editor’s text ranges |
| Correction method | Select the chosen occurrence in the slide text and paste the correction |

## Live check

1. In a blank presentation, double-click a slide title and enter `This are a definitly bad sentnce with wrong worrds zqxvtestt`. With the caret in the title and Harper selected, expect four findings and four underlines.
2. Replace the title with `First definitly. Then 🙂 definitly.` and apply `definitely` to the second underline. The first `definitly` should stay underlined. Choose Edit → Undo Paste to restore both misspellings.
3. Select a slide thumbnail, then double-click the title text again. The suggestions should return when the caret is back in the title.

## Implementation

In Keynote 16.0 on macOS 27.2.1, the active slide text editor exposes an `AXTextArea` beneath an `AXLayoutArea`. The registry maps both identifiers to the same editing behavior. [App registry](../../Sources/AppConfiguration/AppRegistry.swift) · [iWork editing behavior](../../Sources/AppConfiguration/Behaviors/IWorkBehavior.swift)
