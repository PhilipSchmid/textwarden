# TextWarden for Meta Muse

TextWarden checks the focused message composer in the Muse desktop app (`com.meta.endo`). Chat history, search, and the attachment picker are outside the integration. This guide covers the main chat window in Muse 16.0 on macOS 27.2.1.

Muse embeds a WebKit editor. macOS reports focus on the button around the prompt. TextWarden follows its selection to the editable text area and uses the text inside that editor to position underlines. If Muse stops exposing the editor or its text ranges, TextWarden skips the affected check or underline.

## Try it without sending a message

1. Click the message field and type `We reccomend it. 🐈 We reccomend it.` Leave the draft unsent.
2. Open the TextWarden indicator, use the forward arrow to reach the second spelling suggestion, and choose **recommend**. The first spelling should stay unchanged. Press Command-Z to undo.
3. Open Search, return to the draft, then clear it. Suggestions should disappear in Search, return in the draft, and clear with the text.

In a long draft, scrolling a misspelling out of view hides its underline. The indicator continues to count it, and the underline returns when the word is visible again.

See the [live testing guide](../testing/README.md) for checking scroll behavior and window movement.
