# TextWarden for browsers

Adds browser underlines and TextWarden’s native writing tools to Chrome, Brave, Vivaldi, Firefox, Zen, and Safari. The Mac app uses the grammar engine selected in **Settings → Grammar**. Harper checks English out of the box. To check another language, choose LanguageTool in the Mac app and connect your server. Both engines work offline when the server runs on your Mac. Browser editors share the writing language, dialect, spelling lists and ignored rules with native editors. If checking fails, the indicator explains how to recover. [Multilingual setup and examples](../CONFIGURATION.md#proofread-in-another-language)

## Install

Install the TextWarden release. TextWarden Dev does not register browser hosts or use the release’s browser connections. Open **Settings → Browser Extensions** and choose **Install Extension…** next to your browser. Connected browsers show **Manage Extension…**. Safari connects automatically. For other browsers, pair each profile once.

1. In the Mac app’s setup window, choose **Copy Pairing Code**.
2. Open the TextWarden toolbar menu in that browser profile, paste the code under **Pair with this Mac**, and choose **Pair browser**.
3. To disconnect that profile, open **Paired Mac** and choose **Forget this Mac**.

If you’re upgrading from an earlier version, reload or reinstall the bundled extension as shown below before pairing.

| Browser | Installation | Updates |
| --- | --- | --- |
| Chrome / Brave / Vivaldi | In Chrome or Brave, choose **Copy Extensions Address**, paste `chrome://extensions` or `brave://extensions` into that browser’s address bar, then press Return. In Vivaldi, click **Open Vivaldi Extensions**. Enable **Developer mode**, choose **Load unpacked**, then use **Open Extension Folder** in TextWarden to locate the `BrowserExtension` folder to select. | Reload the extension and affected pages after an update. |
| Firefox / Zen | In a release build, click Install in Firefox/Zen and approve the browser prompt. Development builds use Load Temporary Add-on in `about:debugging`. | Install the included copy again after a TextWarden update. |
| Safari | Enable TextWarden in Safari → Settings → Extensions. | Updates with the Mac app. |

Signed, notarized Safari builds need no Developer mode. Unsigned builds require [Apple’s development setup](https://developer.apple.com/documentation/safariservices/running-your-safari-web-extension). Firefox and Zen use the same unlisted, Mozilla-signed XPI; there is no public store listing.

## Use

The toolbar menu and suggestion controls follow the Mac app’s display language. Choose one of 28 languages in **Settings → General → Display language**. Connected controls update immediately. Before the first connection, the toolbar menu uses the browser’s language. It remembers the Mac app’s choice for subsequent visits. Choose your writing language separately under **Grammar**. [Display language settings](../CONFIGURATION.md#display-language)

Click the toolbar feather on a page, then focus an editor. Access uses temporary `activeTab` permission: a different origin, including a different port, needs another click. Returning through browser history may also require one. Saved rules do not grant browser access.

- Check this page saves a rule for its scheme, host, port, and case-sensitive path. Queries and fragments are ignored.
- Pause site covers every path on that origin, for one hour, 24 hours, or until resumed.
- Show underlines applies to the current document. Global and per-browser pauses remain in the Mac app.

<picture>
  <source media="(max-width: 600px) and (prefers-color-scheme: dark)" srcset="../docs/screenshots/firefox-toolbar-dark-mobile.webp">
  <source media="(prefers-color-scheme: dark)" srcset="../docs/screenshots/firefox-toolbar-dark.webp">
  <source media="(max-width: 600px)" srcset="../docs/screenshots/firefox-toolbar-mobile.webp">
  <img src="../docs/screenshots/firefox-toolbar.webp" width="720" alt="TextWarden’s connected browser popup with controls for the current page and website.">
</picture>

Text fields and simple rich-text editors support corrections and Undo. Google Docs, ProseMirror, Quill, Lexical, cross-origin frames, and shadow-root editors are not supported yet. Enable Style checking and choose a [writing provider](../docs/WRITING_PROVIDERS.md) for AI Compose, Quick Rewrite and Style & Clarity. Apple Intelligence requires macOS 26 or later. Ollama can run a [local model](../docs/WRITING_PROVIDER_MODELS.md). Compose and style panels use TextWarden’s Accessibility permission to locate the active page.

Opening the toolbar starts TextWarden when needed. A lost connection clears stale indicators and disables writing actions; recovery requests fresh text rather than replaying old edits. Use Open TextWarden & reconnect if automatic recovery fails. TextWarden checks native-host registration when a supported browser launches or becomes active.

## Security and privacy

- No network listener. Chrome, Brave, Vivaldi, Firefox, and Zen use Native Messaging with an exact extension allowlist, then an owner-only Unix socket (`0700` directory, `0600` socket). The app and helper verify the peer user and code signature; the helper also verifies the launching browser. Safari uses a private app-group socket and replies only to the requesting extension context.
- Passwords, revealed-password fields, one-time codes, PINs, credential-labelled fields, payment autocomplete fields, and private or spellcheck-disabled editors are excluded before reading. Private tabs and privileged browser pages are excluded too. Eligibility is rechecked before sending text or applying edits.
- Corrections require the active page, matching session, revision, and source text. The Mac app supplies the editor limit, currently 100,000 UTF-16 units for both engines, shared with native fields and Sketch Pad. Larger editors display a size notice and resume checking when shortened. Older app or extension versions retain the 20,000-unit browser limit. Messages are capped at 1 MiB. Text stays in memory and is released when the session ends.

Ordinary fields can still contain sensitive writing; pause those pages or sites. Saved page paths can contain sensitive identifiers even though queries and fragments are discarded. These protections do not cover a compromised browser or operating system. The extension’s public manifest key fixes its identity; it does not authenticate its publisher.

## Development and distribution

Run `make test-browser` for automated checks. Serve the editor fixtures with:

```sh
python3 -m http.server 8766 --bind 127.0.0.1 --directory BrowserExtension/tests
```

Open `http://127.0.0.1:8766/editors.html`. Reload the extension and page after JavaScript changes.

`Info.plist` supplies the version. `make release` uses `web-ext` with `WEB_EXT_API_KEY` and `WEB_EXT_API_SECRET` to request an unlisted Mozilla signature, embeds the resulting XPI in the app, and packages the Chromium ZIP. Safari is embedded in the app. `make release-upload` verifies the ZIP and signed XPI against the release tag before uploading them with the DMG.

Chrome, Brave, and Vivaldi continue to load the copy bundled with the Mac app. Firefox and Zen require a [Mozilla-signed XPI](https://extensionworkshop.com/documentation/publish/signing-and-distribution-overview/), which TextWarden embeds and opens for the browser. No remote update manifest is configured, so the browser never advances ahead of the installed Mac app; users install the included XPI again after an app update. Keep extension IDs stable when preparing signed releases.

See [BUILD.md](../BUILD.md) for build prerequisites and [ARCHITECTURE.md](../ARCHITECTURE.md) for the app integration.

## Vivaldi

When Vivaldi is installed, TextWarden shows its installation controls in Settings → Browser Extensions and registers the existing Chromium extension. Open Vivaldi Extensions, enable Developer mode, and load the bundled BrowserExtension folder. Extension checking uses the same workflow as Chrome.

Without the extension, native checking remains opt-in safe checking with the floating indicator and copy-only fixes. TextWarden also registers Vivaldi when you first launch it after installation.
