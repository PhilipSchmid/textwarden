# TextWarden app integrations for macOS

TextWarden is a private macOS grammar checker and writing assistant. These guides explain the app-specific Accessibility API work needed to show grammar underlines and apply corrections in supported desktop apps.

## Integration guides

| Application | TextWarden integration |
|-------------|------------------------|
| [ChatGPT](CHATGPT.md) | ChatGPT and Codex prompt editors, with direct or child-frame positioning |
| [Claude](CLAUDE.md) | Child-element positioning in Claude Desktop |
| [DeepSeek Harness](DEEPSEEK-HARNESS.md) | In-place corrections and underlines in the desktop prompt composer |
| [Meta Muse](MUSE.md) | Spelling and grammar in the focused message composer |
| [Apple Mail](MAIL.md) | Subject and compose-body checking with WebKit-aware replacement |
| [Mimestream](MIMESTREAM.md) | Native subject and WebKit compose-body checking |
| [Apple Messages](MESSAGES.md) | Catalyst positioning and conversation-change handling |
| [Notion](NOTION.md) | Block-aware filtering with partial visual underline coverage |
| [Obsidian](OBSIDIAN.md) | Grammar checking and underlines in the Markdown note editor |
| [Microsoft Outlook](OUTLOOK.md) | Subject and message-body checking with Office-safe replacement |
| [Apple Pages](PAGES.md) | Native document positioning with focused clipboard replacement |
| [Apple Numbers](NUMBERS.md) | Text checking and corrections in the active cell editor |
| [Apple Keynote](KEYNOTE.md) | Text checking and corrections in slide titles and text boxes |
| [Perplexity](PERPLEXITY.md) | Anchor-based positioning in the Perplexity prompt editor |
| [Microsoft PowerPoint](POWERPOINT.md) | Grammar checking in speaker notes |
| [Slack](SLACK.md) | Rich-text exclusions and format-aware replacement in the message composer |
| Vivaldi | [Extension setup and testing](VIVALDI.md), including the opt-in copy-only native fallback |
| [T3 Code](T3CODE.md) | Grammar checking and child-element underline positioning in the prompt composer |
| [Microsoft Teams](TEAMS.md) | Child-element positioning and formatted-content exclusions |
| [Telegram](TELEGRAM.md) | Native range positioning in the message composer |
| [Cisco Webex](WEBEX.md) | Compose-field detection that ignores sent messages |
| [WeChat](WECHAT.md) | Draft-only checking with native range positioning |
| [WhatsApp](WHATSAPP.md) | Catalyst positioning with stale-text protection |
| [Microsoft Word](WORD.md) | Direct document-range positioning with Office-safe replacement |

TextWarden also supports apps that work through shared native or browser configurations. The main [README](../../README.md#supported-apps) has the full support table.

For repeatable host-application checks, driver preflights, cleanup rules, and the prioritized test sequence, see [macOS live end-to-end testing](../testing/README.md).

## Adding an integration guide

Document behavior that is backed by `AppRegistry`, an `AppBehavior`, a content parser, or a positioning strategy. Include the bundle identifier, monitored editing surface, correction method, known limits, and implementation files. Avoid version guarantees unless the application enforces them at runtime.

Include a repeatable manual check with sample text and the expected result. Link the guide in the table above and update the [Supported Apps table](../../README.md#supported-apps). See the [app contribution checklist](../../CONTRIBUTING.md#adding-or-fixing-app-support).
