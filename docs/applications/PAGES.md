# TextWarden for Apple Pages on macOS

TextWarden adds local grammar checking and writing assistance to editable text in Apple Pages. Pages uses the shared native parser and positioning strategies, plus a focused paste path for corrections.

## Support summary

| Item | Current behavior |
|------|------------------|
| Application | Apple Pages |
| Creator Studio bundle ID | `com.apple.Pages` |
| Earlier bundle ID | `com.apple.iWork.Pages` |
| App type | Native macOS |
| Checked content | Focused editable document text |
| Visual underlines | Enabled |
| Content parser | Generic |
| Positioning | `RangeBounds` → `LineIndex` → `FontMetrics` |
| Correction method | Focus the editor, select the range, then paste with `Command-V` |

## Why earlier builds asked to enable Pages

Creator Studio Pages uses `com.apple.Pages`. Earlier TextWarden builds recognized only the older `com.apple.iWork.Pages` identifier, so opening the Creator Studio edition triggered the prompt for an unfamiliar app. TextWarden now recognizes both editions and uses the Pages integration automatically.

## Focus recovery

Pages can report its document scroll container during a focus transition. TextWarden
uses the shared focus-bounce recovery to re-read the focused element and briefly
retry until document text is focused. It accepts editable content beneath the
document layout area and excludes inspector fields such as font size. It does not
choose the first editable descendant of a container, which could be an inactive
header or another independent editor.

## Underline positioning

Pages exposes document text through standard Accessibility text elements. TextWarden starts with `AXBoundsForRange`, including UTF-16 conversion inside the shared strategy, then falls back to line-based and measured positioning when direct geometry is unavailable.

The app behavior uses a 300 ms analysis debounce, does not require an additional typing pause, and hides underlines while scrolling. Formatting shortcuts and formatting controls trigger position refreshes because rich text can move the document layout.

## Corrections and formatting

Pages can report a successful Accessibility replacement even when the document text stays the same. TextWarden selects the occurrence you chose in the focused editor and checks the document text, selection, and clipboard just before sending `Command-V`. After the paste it checks the document again so other occurrences keep their underlines. Edit → Undo Paste restores the previous text.

TextWarden restores the previous clipboard contents if the clipboard still holds its replacement. Pages determines the formatting of the pasted text.

## Troubleshooting

- Click into editable document text. TextWarden follows the focused Accessibility element and does not scan an unfocused page.
- If underlines move after a font or paragraph change, click back into the text or use the formatting shortcut again to trigger a position refresh.
- Keep Pages frontmost until a correction finishes.
- After editing around an existing issue, wait for fresh analysis before applying its correction. Choose the underline for the occurrence you want to change.

## Implementation

- `Sources/AppConfiguration/AppRegistry.swift`
- `Sources/AppConfiguration/Behaviors/IWorkBehavior.swift`
- `Sources/Positioning/Strategies/RangeBoundsStrategy.swift`
- `Sources/App/AnalysisCoordinator+TextReplacement.swift`

The repeatable live scenarios and current validation record are in [Apple Pages live E2E canaries](../testing/PAGES-E2E-CANARIES.md).
