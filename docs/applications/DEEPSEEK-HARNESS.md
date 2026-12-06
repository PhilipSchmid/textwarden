# DeepSeek Harness for macOS

TextWarden checks the prompt composer in DeepSeek Harness (`com.deepseek.dsh`). Select a suggestion to replace that occurrence in the draft. The integration targets the composer and skips the session search and settings fields.

DeepSeek Harness 0.2.2-rc.5 on macOS 27.2.1 exposes the draft and its selection on the editable text area. Its static-text children supply the exact bounds for individual words. TextWarden uses those child ranges for underlines and selects the correction on the editor using UTF-16 offsets. Suggestions that span a soft wrap can still be applied from the indicator.

Verified in the desktop composer: hovering the second of two identical misspellings after an emoji opened the suggestion popover beside that occurrence. Clicking the correction changed only that word and removed its underline. DeepSeek’s **Edit → Undo** restored the original draft and both underlines.

## Live check

1. In an unsent prompt, enter `This is a sentnce. 🧪 This is a sentnce.` and wait for both underlines.
2. Apply `sentence` to the second occurrence. Verify the complete draft reads `This is a sentnce. 🧪 This is a sentence.`. Use **Edit → Undo** and check the original draft.
3. Paste enough paragraphs to scroll. Put a typo at each end and check the visible underline while scrolling. Focus session search, return to the prompt, then clear the draft. The empty prompt should have no underlines.
