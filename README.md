# TextWarden: Private Grammar Checker for macOS

[![CI](https://github.com/PhilipSchmid/textwarden/actions/workflows/ci.yml/badge.svg)](https://github.com/PhilipSchmid/textwarden/actions/workflows/ci.yml)
[![Latest release](https://img.shields.io/github/v/release/PhilipSchmid/textwarden)](https://github.com/PhilipSchmid/textwarden/releases/latest)
[![License](https://img.shields.io/badge/License-Apache%202.0-blue.svg)](LICENSE)
[![macOS](https://img.shields.io/badge/macOS-14%2B-brightgreen.svg)](https://github.com/PhilipSchmid/textwarden/releases/latest)

[TextWarden](https://textwarden.io/) is a free, open-source writing assistant for macOS. It checks English as you type with bundled Harper. For spelling and grammar in other languages, opt in to LanguageTool and connect a server running on your Mac. [Multilingual setup](CONFIGURATION.md#set-up-languagetool-on-macos)

**Your writing stays on your Mac by default.** Harper and a locally installed LanguageTool server both check grammar without internet access. Apple Intelligence runs on-device. TextWarden is free and open source. No account or subscription is required.

<p align="center">
  <img src="Assets/textwarden_logo.svg" alt="TextWarden macOS grammar checker logo" width="180" height="180">
</p>

<p align="center">
  <a href="https://github.com/PhilipSchmid/textwarden/releases/latest">
    <img src="Assets/download-macos-button.png" alt="Download TextWarden for macOS" width="180">
  </a>
</p>

<p align="center">Or install with <a href="https://github.com/PhilipSchmid/homebrew-tap">Homebrew</a></p>

```sh
brew install --cask philipschmid/tap/textwarden
```

> [!NOTE]
> TextWarden is in active development. We’re currently focused on stability, so bug fixes and small usability improvements take priority over major new features.
>
> [Bug reports](https://github.com/PhilipSchmid/textwarden/issues/new?template=bug_report.yml) are especially helpful. If underlines or corrections behave unexpectedly, please tell us which app you were using. We also welcome [feature requests](https://github.com/PhilipSchmid/textwarden/discussions/categories/ideas).

## Why TextWarden?

- **On-device proofreading:** Use built-in Harper for English. For more languages, open **Settings → Grammar** and connect a local LanguageTool server.
- **Works in many Mac apps:** Apple Mail, WeChat, and Firefox are a few of the [supported apps](#supported-apps).
- **Fast feedback:** TextWarden underlines errors when an app provides the location of each word. In apps without word locations, use the [optional floating pill](docs/SCREENSHOTS.md#the-floating-pill) to review suggestions.
- **Quick Rewrite:** Select a passage, review a rewrite in your preferred style, and apply it in the same app.
- **No account or subscription:** Download the app and grant Accessibility permission. Your usage statistics and custom dictionary stay on your Mac.
- **Display language:** Choose from 28 interface locales during onboarding or in **Settings → General → Display language**, or follow your Mac’s language. Both European and Brazilian Portuguese are available. [All display languages](CONFIGURATION.md#display-language)

<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-color-scheme: dark)" srcset="docs/screenshots/benefits-dark-mobile.webp">
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/benefits-dark.webp">
    <source media="(max-width: 600px)" srcset="docs/screenshots/benefits-mobile.webp">
    <img src="docs/screenshots/benefits.webp" width="720" alt="Harper checks English out of the box. A local LanguageTool server adds multilingual proofreading. See corrections as you type. Quick Rewrite revises selected text, and AI Compose drafts from a prompt using on-device Apple Intelligence. Works in supported Mac apps, browser text fields, and Sketch Pad without an account or subscription.">
  </picture>
</p>

## Features

- Real-time grammar and spelling suggestions in English with Harper or in languages supported by your local LanguageTool server
- One-click corrections and a Fix All command for clear-cut errors
- American, British, Canadian, Australian, and Indian English dialects
- Custom vocabulary, the macOS learned-word dictionary, and optional word lists for technical terms, names, brands, abbreviations, and slang
- Optional exclusions for 69 languages to hide suggestions in passages you want to skip
- English readability scores and sentence-complexity underlines for text with at least 30 words
- [Browser extension](#browser-extension) with precise underlines and native writing tools
- Per-app pause controls, per-app underline controls, and website exclusions
- A built-in Sketch Pad for focused drafting and revision
- Optional automatic updates, with a separate channel for experimental releases

### Apple Intelligence writing tools

On macOS 26 or later, a compatible Mac with an Apple M-series chip can use Apple's built-in, on-device AI for:

- Style suggestions for clear, concise, formal, casual, or business writing
- Quick Rewrite, which proposes improvements to selected text using your configured writing style
- AI Compose, which drafts from your instructions or rewrites selected text with a specific instruction
- Sentence simplification and readability tips
- Quick actions in Sketch Pad for professional, friendly, concise, or refined rewrites

For style review, sentence simplification, Quick Rewrite, and AI Compose you can also choose Ollama, a custom OpenAI-compatible server, or a priced model from OpenAI, Anthropic, xAI or OpenRouter. The four hosted providers share a monthly allowance. Remote Ollama and custom servers require explicit consent to manage billing yourself. Automatic paragraph review has a separate opt-in. [Writing provider setup and usage controls](docs/WRITING_PROVIDERS.md)

These features are off by default. Grammar checking, spell checking, custom dictionaries, language detection, and readability scoring do not require Apple Intelligence.

### Quick Rewrite

With style checking enabled, select a passage in your app and press **Option–Shift–R** (⌥⇧R) to get a rewrite in your chosen style. Compare the wording and check that it keeps your meaning. Choose **Apply** to replace the selection or **Cancel** to keep the original. You can change the [style and shortcut](CONFIGURATION.md#quick-rewrite).

<p align="center">
  <a href="docs/screenshots/quick-rewrite.webp">
    <picture>
      <source media="(max-width: 600px) and (prefers-color-scheme: dark)" srcset="docs/screenshots/quick-rewrite-dark-mobile.webp">
      <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/quick-rewrite-dark.webp">
      <source media="(max-width: 600px)" srcset="docs/screenshots/quick-rewrite-mobile.webp">
      <img src="docs/screenshots/quick-rewrite.webp" width="720" alt="Quick Rewrite compares two versions of the update about reviewing 17 reports by tomorrow, with Cancel and Apply controls.">
    </picture>
  </a><br>
  <a href="docs/screenshots/quick-rewrite-dark.webp">Dark</a> · <a href="docs/screenshots/quick-rewrite.webp">Light</a><br>
  <em>The rewrite keeps the count of 17 reports and tomorrow’s deadline.</em>
</p>

## Requirements

- macOS 14 Sonoma or later
- An Intel or Apple Silicon Mac
- Accessibility permission, so TextWarden can read and update text in other apps

Apple Intelligence features additionally require macOS 26, a supported Mac with an Apple M-series chip, and Apple Intelligence enabled in System Settings.

## Install TextWarden

1. Download the latest TextWarden installer (`.dmg`) from [GitHub Releases](https://github.com/PhilipSchmid/textwarden/releases/latest).
2. Drag TextWarden into the Applications folder and open it.
3. Choose **Open System Settings…** in onboarding and turn on TextWarden. The guide confirms access automatically. Return to onboarding and choose **Continue**.
4. Start typing in a supported app.

If you use Homebrew, you can skip the first two steps and run

```sh
brew install --cask philipschmid/tap/textwarden
```

Open TextWarden from Applications and grant Accessibility access. The [personal tap](https://github.com/PhilipSchmid/homebrew-tap) installs the same signed app. If Homebrew asks you to trust the cask, review it first. Use TextWarden’s built-in updater or disable automatic updates and run `brew upgrade --cask textwarden`.

The download works on both Intel and Apple Silicon Macs. To avoid overlapping suggestions, turn off the other app's built-in spelling and grammar checker when you use TextWarden there.

Choose **Preferences** from the TextWarden menu bar icon to open Settings. Press **⌘F** to find a setting by name, or select a page in the sidebar. See the [Configuration Guide](CONFIGURATION.md) for each control and the [Troubleshooting Guide](TROUBLESHOOTING.md) if the app, indicator, or underlines do not behave as expected.

<p align="center">
  <a href="docs/screenshots/settings-general-full.webp">
    <picture>
      <source media="(prefers-color-scheme: dark) and (max-width: 600px)" srcset="docs/screenshots/settings-general-dark-mobile.webp">
      <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/settings-general-dark.webp">
      <source media="(max-width: 600px)" srcset="docs/screenshots/settings-general-mobile.webp">
      <img src="docs/screenshots/settings-general.webp" width="720" alt="General settings showing TextWarden status, launch at login, and the link to Accessibility settings.">
    </picture>
  </a><br>
  <em>General settings · Full size in <a href="docs/screenshots/settings-general-full.webp">Light</a> · <a href="docs/screenshots/settings-general-dark-full.webp">Dark</a>.</em>
</p>

### Choose a grammar engine

**Harper** checks English and is ready on first launch. To opt in to proofreading in German, French, Spanish, or another language your server offers, open **Settings → Grammar**, choose **LanguageTool**, and expand **Set up a local server**. Run the Homebrew commands on your Mac, keep the address at `http://localhost:8081`, then choose **Test Connection**. With the server running at that address, grammar checks stay on your Mac even when you disconnect from the internet.

**Writing language → Automatic** works best with a passage in one language. For a short message or a particular spelling convention, choose a language from the server’s list, such as German (Switzerland) or Portuguese (Brazil). The same choice applies in supported Mac apps, browser-extension editors, and Sketch Pad. [Multilingual proofreading and examples](CONFIGURATION.md#proofread-in-another-language)

## Browser Extension

The extension adds precise underlines and TextWarden’s writing tools to Chrome, Brave, Vivaldi, Firefox, Zen, and Safari. It uses the grammar engine selected in TextWarden. Google Docs and complex web editors are not supported yet.

<p align="center">
  <a href="docs/screenshots/firefox-toolbar.webp">
    <picture>
      <source media="(max-width: 600px) and (prefers-color-scheme: dark)" srcset="docs/screenshots/firefox-toolbar-dark-mobile.webp">
      <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/firefox-toolbar-dark.webp">
      <source media="(max-width: 600px)" srcset="docs/screenshots/firefox-toolbar-mobile.webp">
      <img src="docs/screenshots/firefox-toolbar.webp" width="720" alt="The browser toolbar popup shows the connection status, page and underline switches, and website pause durations.">
    </picture>
  </a><br>
  <a href="docs/screenshots/firefox-toolbar-dark.webp">Dark</a> · <a href="docs/screenshots/firefox-toolbar.webp">Light</a><br>
  <em>The toolbar feather opens checking and underline controls for the current page.</em>
</p>

In TextWarden, open **Settings → Browser Extensions** and choose **Install Extension…** next to your browser.

- Chrome / Brave / Vivaldi: Enable Developer mode and Load unpacked from the revealed folder.
- Firefox / Zen: Choose **Install in Firefox** or **Install in Zen** and approve the signed add-on. Development builds use a temporary add-on that must be reloaded after a browser restart.
- Safari: Enable the bundled extension in Safari → Settings → Extensions. Signed, notarized builds need no Developer mode.

Except in Safari, choose **Copy Pairing Code** in the Mac app and paste it into the extension’s **Pair with this Mac** form once per browser profile. Click the toolbar feather on a page to start checking. To draft from an instruction, [open AI Compose from the pill](docs/SCREENSHOTS.md#compose-in-firefox). The extension is bundled with the Mac app. See the [extension guide](BrowserExtension/README.md) for setup and privacy details.

## How It Works

After you grant permission, TextWarden reads the text field you are typing in and checks it with the grammar engine selected in Settings → Grammar (Harper by default). Suggestions appear as underlines or in a small floating indicator beside the app. If you enable **Ignore selected languages**, TextWarden hides grammar suggestions in passages it confidently identifies as one of those languages.

<p align="center">
  <a href="docs/screenshots/mail-underline.webp">
    <picture>
      <source media="(max-width: 600px) and (prefers-color-scheme: dark)" srcset="docs/screenshots/mail-underline-dark-mobile.webp">
      <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/mail-underline-dark.webp">
      <source media="(max-width: 600px)" srcset="docs/screenshots/mail-underline-mobile.webp">
      <img src="docs/screenshots/mail-underline.webp" width="720" alt="The spelling popover offers “recommend” for “reccomend,” with an Add to dictionary button.">
    </picture>
  </a><br>
  <a href="docs/screenshots/mail-underline-dark.webp">Dark</a> · <a href="docs/screenshots/mail-underline.webp">Light</a><br>
  <em>Apple Mail · Hover over the underlined word to see the correction in your draft.</em>
</p>

Both engines check up to **100,000 UTF-16 units** per native text field, browser-extension editor, or Sketch Pad document. Most letters count as one unit. Some emoji count as several. Above the limit, checking pauses and your writing stays intact. Local LanguageTool checks eligible drafts in parts of up to 20,000 units by default. For off-device servers, that setting limits the whole document and oversized drafts stay on your Mac. [Grammar checking limits](CONFIGURATION.md#how-much-text-can-textwarden-check)

Writing actions send the relevant selection, instruction, or reviewed passage to your chosen provider. Apple Intelligence processes it on-device. With LanguageTool selected, TextWarden sends the current text to the server saved in Grammar settings.

## Supported Apps

TextWarden is tuned for the apps below. Some apps give macOS less information about their text fields than others, so the exact experience varies.

| Application | Grammar checking | Visual underlines |
| --- | --- | --- |
| Slack | Full | Full |
| Claude | Full | Full |
| ChatGPT | Full | Full |
| [Codex](docs/applications/CHATGPT.md) | Prompt only | Prompt only |
| DeepSeek Harness | Full | Full |
| Meta Muse | Full | Full |
| Perplexity | Full | Full |
| T3 Code | Full | Full |
| Safari | Full | Full[^extension] |
| Google Chrome | Full | Full[^extension] |
| Brave | Full | Full[^extension] |
| Vivaldi | Full | Full[^extension][^vivaldi] |
| Firefox | Full | Full[^extension][^gecko] |
| Zen | Full | Full[^extension][^gecko] |
| Comet | Partial[^comet] | Indicator only |
| Apple Mail | Full | Full |
| [Mimestream](docs/applications/MIMESTREAM.md) | Subject and compose body | Subject and compose body |
| Apple Notes | Full | Full |
| Apple Messages | Full | Full |
| Apple Calendar | Full | Full |
| Apple Pages | Full | Full |
| Apple Numbers | Text in the active cell editor | Text in the active cell editor |
| Apple Keynote | Slide text in edit mode | Slide text in edit mode |
| Apple Reminders | Full | Full |
| TextEdit | Full | Full |
| Notion | Full | Partial[^notion] |
| Obsidian | Note editor[^obsidian] | Partial[^obsidian] |
| Telegram | Full | Full |
| WeChat | Full | Full |
| WhatsApp | Full | Full |
| Webex | Full | Full |
| Microsoft Word | Full | Full |
| Microsoft PowerPoint | Notes only[^powerpoint] | Notes only[^powerpoint] |
| Microsoft Outlook | Full | Full |
| Microsoft Teams | Full | Full |
| Proton Mail | Full | Full |
| Microsoft Excel | Not supported | Not available |

[^notion]: Notion does not make every text block available to macOS at once, so some errors appear in the indicator without an underline. See [Notion support notes](docs/applications/NOTION.md).
[^obsidian]: Obsidian exposes the rendered portion of an editable note to macOS. TextWarden checks that text in Live Preview and Source mode and draws underlines where it can locate the affected text. See [Obsidian support notes](docs/applications/OBSIDIAN.md).
[^powerpoint]: PowerPoint lets TextWarden read speaker notes, but not text boxes on slides. See [PowerPoint support notes](docs/applications/POWERPOINT.md).
[^comet]: Comet uses macOS Accessibility for grammar suggestions in the floating indicator. It has no TextWarden browser extension integration.
[^extension]: Full checking and inline underlines require the [browser extension](#browser-extension). Activate it from the toolbar on a page with a text field or a simple rich-text editor. Google Docs and other complex editors are unsupported.
[^vivaldi]: Without the extension, Vivaldi offers an opt-in floating indicator with copy-only fixes.
[^gecko]: Without the extension, Firefox and Zen can also show suggestions in read-only fields because of a [browser accessibility bug](https://bugzilla.mozilla.org/show_bug.cgi?id=1995330).

Website editors vary, especially editors with formatting controls. Before TextWarden reads text in an unrecognized app, it asks whether you want to try it safely or keep it paused. A safe trial uses the floating indicator and copy-only fixes; underlines and direct edits stay off. You can change this choice later in **Settings → Applications**.

Terminal apps are paused by default because command output and source code produce poor grammar-checking results.

## Privacy

TextWarden’s default configuration checks your writing on this Mac. TextWarden has no account, analytics, telemetry, advertising, or automatic crash reporting.

Harper grammar checks, language detection, and readability scoring run inside TextWarden. Apple Intelligence runs on your Mac. External writing providers are optional and receive writing requests directly.

Selecting **LanguageTool** sends the text being checked to your configured server. We recommend keeping the default localhost address. Your custom dictionary and macOS learned words stay local to the app and the system. See [Grammar engine setup and preferences](CONFIGURATION.md#grammar-engine).

If you enable update checks, TextWarden downloads release information from GitHub. The update check does not upload your writing, prompts, usage data, logs, or diagnostics.

Logs can contain parts of your writing, especially with Debug or Trace logging enabled, but they remain on your Mac. TextWarden only creates a diagnostic ZIP when you ask it to, and it never uploads that file for you. Review the file yourself before choosing to share it.

## Known Limitations

- Harper checks English. LanguageTool checks the languages supported by your server. Language detection can suppress suggestions for 69 selected non-English languages. Very short or ambiguous passages remain eligible for checking.
- Some custom text editors do not give macOS enough information for accurate underlines or safe corrections.
- A correction can remove formatting in apps that only let TextWarden replace the entire text field.
- Apple Intelligence style and composition features are unavailable on Intel Macs and on macOS releases before 26.
- TextWarden is a macOS app. There are no Windows, Linux, iOS, or Android versions.

## Project Documentation

- [Browser extension](BrowserExtension/README.md)
- [Configuration](CONFIGURATION.md)
- [Troubleshooting](TROUBLESHOOTING.md)
- [Building from source](BUILD.md)
- [Contributing](CONTRIBUTING.md)
- [Architecture](ARCHITECTURE.md)
- [Apple Foundation Models integration](docs/FOUNDATION_MODELS.md)
- [Application-specific notes](docs/applications/README.md)

## Credits

TextWarden uses [Harper](https://github.com/Automattic/harper), an open-source English grammar checker written in Rust. It also depends on [swift-bridge](https://github.com/chinedufn/swift-bridge), [Whatlang](https://github.com/greyblake/whatlang-rs), [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts), [LaunchAtLogin-Modern](https://github.com/sindresorhus/LaunchAtLogin-Modern), [Sparkle](https://sparkle-project.org), [swift-markdown](https://github.com/apple/swift-markdown), [STTextView](https://github.com/krzyzanowskim/STTextView), and [ConfettiSwiftUI](https://github.com/simibac/ConfettiSwiftUI).

The codebase was developed with substantial AI assistance and human review. The TextWarden logo was created with [Recraft](https://www.recraft.ai/).

## Support the Project

TextWarden is maintained as a side project. If it helps your writing, you can support its development:

<a href="https://buymeacoffee.com/textwarden"><img src="Assets/bmc-button-black.png" alt="Support TextWarden on Buy Me a Coffee" height="40"></a>

- [Report a bug](https://github.com/PhilipSchmid/textwarden/issues/new/choose)
- [Report a security issue privately](SECURITY.md)
- [Request a feature or ask a question](https://github.com/PhilipSchmid/textwarden/discussions)

## License

TextWarden is available under the [Apache License 2.0](LICENSE).
