# TextWarden for ChatGPT on macOS

TextWarden adds local grammar checking and writing assistance to OpenAI's macOS desktop app. The app is distributed as ChatGPT, while current builds may present the Codex interface. TextWarden monitors the focused prompt editor, draws grammar underlines, and applies selected corrections through the macOS Accessibility API.

## Support summary

| Item | Current behavior |
|------|------------------|
| Application | ChatGPT for macOS, including Codex-branded builds |
| Bundle IDs | `com.openai.chat`, `com.openai.codex` |
| App type | Electron |
| Checked content | In Codex, only the focused prompt. The Plan pane, conversation history, and other editors are excluded. |
| Visual underlines | Enabled |
| Content parser | Codex prompt filter for `com.openai.codex`, generic for `com.openai.chat` |
| Positioning | `RangeBounds` → `TextMarker` → `ElementTree` → `LineIndex` |
| Correction method | Select the text, then paste with `Command-V` |

## How the integration works

TextWarden starts with direct range positioning and falls back through text-marker and child-tree strategies. Current Codex builds return empty `AXBoundsForRange` rectangles, but expose a tightly fitted `AXStaticText` child. TextWarden lays out the requested scalar range within that frame using the configured font, including emoji offsets and soft-wrapped lines.

ChatGPT batches some accessibility notifications. TextWarden keeps keyboard-based typing detection enabled and performs a full reanalysis after a correction so old Electron offsets are not reused.

The configuration does not require the separate cursor-positioning pause used by some Electron apps. The behavior profile still uses a 1-second analysis debounce to let the editor settle.

## Corrections

The prompt editor is treated as plain text. TextWarden selects the reported range, validates the selection when the accessibility API exposes it, places the correction on the clipboard, activates ChatGPT, and pastes. If selection cannot be trusted, the replacement stops instead of changing the wrong text.

Live no-send coverage includes one-line and wrapped prompts, emoji before errors, correction insertion, focus changes, window movement and resizing, and minimize/restore.

## Check the Codex prompt and Plan pane

In Codex 26.1204.51411 on macOS 27.2.1, the Plan pane and prompt both expose an `AXTextArea`. The prompt is a ProseMirror editor inside the composer body. TextWarden checks its focus and parent before reading the draft. If a future build changes that structure, checking stays off for unrecognized fields.

With a Plan pane open, type `I reccomend this.` in an empty prompt and leave it unsent. Click inside the plan. The prompt suggestions should clear and no suggestions should appear on the plan. Click back in the prompt and verify that the spelling suggestion returns.

## Troubleshooting

- Click inside the prompt editor before expecting an underline. TextWarden only monitors editable focused content.
- In Codex 26.1204.51411, two identical misspellings in one prompt can place both underlines on the first occurrence. Use the arrows in the indicator’s suggestion list to choose the second one. In the live check, this corrected the intended word, but Command-Z left the correction in place.
- If an underline disappears while scrolling, pause briefly. The behavior hides stale overlays during scrolling and recalculates them afterward.
- If a correction reports that the text changed, wait for the new analysis. This is a safety check against replacing stale offsets.

## Implementation

- `Sources/AppConfiguration/AppRegistry.swift`
- `Sources/AppConfiguration/Behaviors/ChatGPTBehavior.swift`
- `Sources/Positioning/Strategies/RangeBoundsStrategy.swift`
- `Sources/Positioning/Strategies/ElementTreeStrategy.swift`
- `Sources/App/AnalysisCoordinator+TextReplacement.swift`
