# TextWarden Configuration Guide

Click the TextWarden menu bar icon and choose **Preferences** to open Settings. With TextWarden active, you can also press **⌘,**.

## Find a setting

Choose a page in the sidebar, or press **⌘F** to search across all pages. For example, search for **Always show indicator**, then press **Return** to jump to that control in Appearance. When several results match, use the arrow keys to select one before pressing Return. Search also finds installed applications, website rules, and dictionary entries. If a control depends on another setting, the result tells you what to enable.

Use the toolbar arrows, **⌘[** / **⌘]**, or your mouse’s Back and Forward buttons to revisit pages and search results. Settings also accepts the horizontal swipe gestures that mouse drivers can send for Back and Forward. If you use a custom shortcut profile for TextWarden, assign **⌘[** and **⌘]** to those buttons.

## General

### Display language

Choose **Settings → General → Display language**, or choose your language on the first onboarding screen. **Follow macOS** uses the first supported app language in your Mac’s preferences, with English as the fallback. Language choices show the English name followed by the native name in parentheses.

`Arabic (العربية)`, `Bengali (বাংলা)`, `Brazilian Portuguese (Português do Brasil)`, `Dutch (Nederlands)`, `Egyptian Arabic (العربية المصرية)`, `English`, `European Portuguese (Português de Portugal)`, `Filipino`, `French (Français)`, `German (Deutsch)`, `Hausa`, `Hindi (हिन्दी)`, `Indonesian (Bahasa Indonesia)`, `Italian (Italiano)`, `Japanese (日本語)`, `Malay (Bahasa Melayu)`, `Marathi (मराठी)`, `Nigerian Pidgin (Naijá)`, `Persian (فارسی)`, `Russian (Русский)`, `Simplified Chinese (简体中文)`, `Spanish (Español)`, `Swahili (Kiswahili)`, `Telugu (తెలుగు)`, `Thai (ไทย)`, `Ukrainian (Українська)`, `Urdu (اردو)`, `Vietnamese (Tiếng Việt)`.

This choice applies to TextWarden’s interface, including its menus, suggestion controls, Sketch Pad, and browser popup. Harper checks English only. For multilingual proofreading, choose **Settings → Grammar → LanguageTool** and a writing language offered by your server. Engine explanations and suggested corrections come from the selected engine.

### TextWarden status

In **General → Text checking**, use **TextWarden status** to pause or resume automatic grammar and style suggestions across apps. The menu bar offers the same four choices:

- **Active**
- **Paused for 1 Hour**
- **Paused for 24 Hours**
- **Paused Until Resumed**

The same pause durations are available per app under **Settings → Applications**.

### Launch at login

Enable **Launch at login** to start TextWarden when you sign in to your Mac. This uses the standard macOS login-item mechanism.

### Accessibility permission

TextWarden needs Accessibility permission to read editable text, position overlays, and apply corrections in other apps. Choose **Open Accessibility Settings…** to go directly to **System Settings → Privacy & Security → Accessibility**, where you can grant or review access. TextWarden does not need this permission to edit text inside its own Sketch Pad.

## Updates

Update controls live under **Settings → About**. TextWarden uses [Sparkle](https://sparkle-project.org/) with an HTTPS appcast, EdDSA update signatures, Apple code signing, and notarized release builds.

- **Automatically check for updates on launch:** Enables Sparkle's scheduled checks. When enabled, the interval is 24 hours.
- **Include experimental releases:** Adds the `experimental` channel, which carries alpha, beta, and release-candidate builds as well as stable releases.
- **Check for Updates:** Runs a manual check immediately.

Onboarding asks whether to enable automatic checks and saves that choice. Update checks do not send the text you write.

## Grammar and Spell Checking

### Grammar engine

Open **Settings → Grammar → Grammar engine** and choose **Harper** or **LanguageTool**. The choice applies to supported apps, the browser extension, and Sketch Pad. If you enabled the external server in an earlier preview, TextWarden selects LanguageTool and keeps your server settings.

- **Harper** is the default. It checks English on your Mac and is ready to use immediately.
- **LanguageTool** is the opt-in engine for multilingual spelling and grammar. The server you choose receives the text being checked. With the server installed and running at `localhost`, both engines work without internet access. If you enter a server address on another machine, text travels to that machine and it must be reachable.

Open **Compare grammar engines** beneath the picker to see setup effort, engine memory, speed in TextWarden and accuracy. The comparison starts collapsed. More dots mean easier setup, faster checks or better accuracy. Harper is built in (5/5 for setup). Running LanguageTool locally involves installing and starting a server (3/5). Engine memory is rounded to the nearest 25 MB. Both engines checked the same English passages. LanguageTool also has German, French and Spanish ratings. Its speed ratings use a local server with pipeline caching off, the default in LanguageTool 6.8. Enabling `pipelineCaching=true` on your server can make repeated checks much faster, especially in German and French. [Full results and scoring](docs/testing/GRAMMAR-ENGINE-COMPARISON.md#measured-results)

#### Set up LanguageTool on macOS

If you already have a LanguageTool-compatible server, enter its address in Grammar settings, choose **Save Address**, then **Test Connection**. To set up a new local server, install [Homebrew](https://brew.sh/#install) first, then run these commands in Terminal:

```sh
brew install languagetool
brew services start languagetool
```

Choose **LanguageTool** in Grammar settings. Under **LanguageTool server**, click the **Set up a local server** row, then **Copy commands**. Click the row again to collapse it. Leave **Server address** at `http://localhost:8081`, then click **Test Connection**. TextWarden checks a sample sentence and displays the result with its date and time. A connected server can return zero suggestions depending on the selected language and rules.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/settings-languagetool-dark.webp">
  <img src="docs/screenshots/settings-languagetool.webp" width="655" alt="LanguageTool server settings showing Server address, Test Connection, and Copy commands inside the expanded setup instructions.">
</picture>

Homebrew starts the service again at login. For the current login only, use `brew services run languagetool`. Stop it with `brew services stop languagetool`. TextWarden leaves the server under your control when you switch engines or quit. Other installation methods are described in the [LanguageTool HTTP server guide](https://dev.languagetool.org/http-server).

| Setting | How LanguageTool uses it |
| --- | --- |
| Server address | Keep `http://localhost:8081` for on-device checking. If you edit the address, choose **Save Address** to use it. The saved server receives the text being checked. TextWarden accepts a base URL or the full `/v2/check` path and refuses redirects. |
| Writing language | **Automatic** asks the server to choose one language per request. Choose a language or region from the server’s list to use it for every request. Previously saved language overrides remain selected. |
| English dialect | Appears beneath **Writing language** when **Automatic** or **English** is selected. It controls regional spelling and usage when checking English, such as American `color` or British `colour`. American, British, Canadian and Australian English use their corresponding variants. LanguageTool uses British English for Indian English. Harper supports all five dialects. |
| Size per request | On localhost the default is 20,000 UTF-16 units per request. LanguageTool checks longer text in consecutive parts. TextWarden places each suggestion at its original position and displays results once all parts succeed. Rules that depend on context across a split can miss a suggestion. |
| Maximum document size | For an off-device server, the same saved number limits the entire document. Above it, TextWarden sends none of the document. Both size settings accept 1,000–100,000 UTF-16 units. |

#### Proofread in another language

After **Test Connection** succeeds, open **Language preferences → Writing language**. The choices come from your saved server. Its version, dictionaries, and rules determine what it can catch. To try French, choose **French** and type `Les enfants mange une pomme avant de partir.` A standard LanguageTool 6.8 server suggests `mangent`. After applying it, the sentence reads `Les enfants mangent une pomme avant de partir.`

- **One language per draft.** Automatic works best with a few sentences in the same language. It can misidentify a short message or apply one language’s spelling rules to another paragraph in a bilingual draft. For predictable results, check the passages in separate fields or Sketch Pad documents and select the language for each.
- **Regional spelling.** Automatic uses your saved English dialect. For German it uses the macOS region in Austria and Switzerland, with Germany as the fallback. For Portuguese it uses the regional dictionary in Brazil, Angola, and Mozambique, with Portugal as the fallback. When you select a language explicitly, choose a specific region for regional spelling. Plain **German** can return grammar findings while missing spelling errors. For example, Swiss Standard German uses `Strasse`, and German as written in Germany uses `Straße`.
- **Ignored languages and words.** Leave the language you want to check off **Languages to ignore**. The 69 entries in that list belong to TextWarden’s exclusion detector. Under **Settings → Dictionary**, enabled word lists can also hide a spelling finding. For example, the first-name list contains `Farrad`. To try German spelling with the default lists, use `Heute fahren wir mit dem Fahhrad zur Arbeit.` and look for `Fahrrad`.
- **Other writing tools.** Readability uses the English Flesch formula. You can turn it off under **Style & Readability**. Quick Rewrite and AI Compose use Apple Intelligence, which has its own language support.

#### How much text can TextWarden check?

Harper and LanguageTool check up to **100,000 UTF-16 units** per native text field, browser-extension editor or Sketch Pad document, inclusive. Most letters count as one unit. Some emoji use two or more. Above the limit, grammar checking pauses for the whole editor. Your writing stays intact, and Sketch Pad can still save the draft and show its readability score. Grammar checking resumes when the text fits again. For longer drafts, work in separate sections or Sketch Pad documents.

For example, a 25,000-letter draft is eligible for Harper in one check. With the default local LanguageTool settings it takes multiple requests. With a 20,000-unit off-device cap the same draft stays on your Mac.

TextWarden keeps up to 2,000 LanguageTool findings per check. In a draft with more findings, correcting some lets later suggestions appear on the next check.

TextWarden waits for a pause in typing and checks the current text. A later edit, field change or engine switch discards obsolete answers. If the server stops or is still starting, the indicator shows that grammar checking is unavailable. TextWarden tries a sample sentence after 2 seconds, then 4, 8, 16 and up to 30 seconds between attempts. A server-requested wait can be longer. When the sample succeeds, TextWarden checks the current text again, even if you have stopped typing. **Test Connection** retries immediately unless the server has asked TextWarden to wait.

#### Which preferences carry over?

Both engines respect enabled categories, ignored rules and text, custom vocabulary, enabled word lists, and optional macOS learned words. With LanguageTool, TextWarden sends the text being checked, the language and dialect, disabled server categories and ignored LanguageTool rule IDs. TextWarden applies dictionary membership on your Mac. The server sees accepted words when they occur in the passage being checked. TextWarden filters spelling suggestions locally, so adding a project name still lets LanguageTool flag a grammar mistake in a phrase containing that name. The API’s `dicts` parameter selects dictionaries already configured on the server. [LanguageTool API reference](https://languagetool.org/http-api/languagetool-swagger.json)

### Grammar categories

Under **Settings → Grammar**, you can enable or disable grammar categories individually. They cover spelling, typos, grammar and agreement, punctuation, capitalization, repetition, word choice, usage, regional forms, formatting, and style-related rules.

All categories are enabled by default. The list shows categories used by the selected engine. Switching engines preserves hidden category choices. With Harper selected, the punctuation category also exposes four rule switches:

- Oxford comma
- Ellipsis formatting
- Unclosed quotes
- Dash usage

### Custom vocabulary

Add project terms, product names, or proper nouns to the custom dictionary so they are no longer flagged. You can also add a flagged term from its suggestion popover.

**Settings → Dictionary** includes optional predefined word lists. They are enabled by default:

| Word list | Included terms |
| --- | --- |
| Internet Abbreviations | More than 3,200 common abbreviations |
| Gen Z Slang | More than 270 modern terms |
| IT & Tech Terminology | More than 10,000 technical terms |
| Brand & Company Names | More than 2,400 names |
| Person Names | More than 100,000 international first names |
| Surnames | More than 150,000 US Census surnames |

Word lists match case-insensitively. LanguageTool can still suggest capitalizing a lowercase word that also occurs in a name list, such as `tuesday` → `Tuesday`. You can also enable **Import macOS learned words**, which asks `NSSpellChecker` about words learned through the system **Learn Spelling** command. TextWarden's own custom words remain separate from the macOS dictionary.

### Language detection

Under **Settings → Grammar → Language preferences**, LanguageTool shows **Writing language** first. Both engines share your saved English dialect and ignored languages. Harper checks English, so it shows the dialect directly.

**Ignore selected languages** is off by default. Enable it to hide grammar suggestions in passages confidently detected as a selected language. Choose **Edit…** beside **Languages to ignore** to search by name or code and select languages. Changes apply as you select them. Click **Done**, press **Escape**, or click the dimmed Settings window to close the list.

The searchable selector contains all 69 non-English languages supported by the bundled detector. Search by English name, native name, or ISO 639-3 code. Selected languages appear first when the search field is empty.

TextWarden detects language once per semantic segment, such as a sentence, paragraph, or list item. If more than 60% of all substantive segments are reliably detected as any selected language, it skips the selected grammar engine and English readability analysis for the document. Otherwise it suppresses grammar findings inside reliably matched segments. English and unselected passages in mixed-language documents remain checked.

TextWarden keeps checking when detection is uncertain. This is most likely with very short samples or closely related languages. To proofread in a language other than English, choose LanguageTool and leave that language off the exclusion list. Grammar settings show a warning below the writing-language picker if its language is also on the list.

With LanguageTool, a document skipped in full does not produce a checking request. Mixed documents are sent as a whole for context. TextWarden suppresses findings in excluded passages locally.

### LanguageTool categories

LanguageTool groups its rules differently from Harper, so each match is folded into a category TextWarden already has. No new category appears in **Settings → Grammar**, and the category switches you have already set apply to both engines.

| LanguageTool category | TextWarden category | Severity |
|---|---|---|
| `TYPOS`, `MISSPELLING`, `COMPOUNDING` | Spelling | Error |
| `GRAMMAR` | Grammar | Error |
| `CONFUSED_WORDS`, `FALSE_FRIENDS`, `COLLOCATIONS` | WordChoice | Warning |
| `CASING` | Capitalization | Warning |
| `PUNCTUATION` | Punctuation | Warning |
| `TYPOGRAPHY` | Formatting | Warning |
| `SEMANTICS`, `IDIOMS` | Usage | Warning |
| `NONSTANDARD_PHRASES`, `BARBARISM` | Nonstandard | Warning |
| `REDUNDANCY` | Redundancy | Info |
| `REPETITIONS`, `REPETITIONS_STYLE` | Repetition | Info |
| `REGIONALISMS` | Regionalism | Info |
| `STYLE`, `PLAIN_ENGLISH`, `CREATIVE_WRITING` | Style | Info |
| Anything else | See below | Warning |

A rule whose category is not in that table, which is mostly custom rule packs and server-specific groupings, is classified a second time by its `issueType`, which LanguageTool sets per rule: `misspelling` becomes Spelling, `grammar` becomes Grammar, `terminology` becomes WordChoice, `typographical`, `whitespace` and `formatting` become Formatting, `duplication` becomes Repetition, `style` and `register` become Style, `locale-violation` and `locale-specific-content` become Regionalism, and `non-conformance` becomes Nonstandard. Anything still unclassified becomes Miscellaneous.

LanguageTool sends no severity of its own, so the severity above is derived from the category the match ends up in.

These Harper categories have no LanguageTool equivalent and stay Harper-only: Agreement, BoundaryError, Eggcorn, Enhancement, Malapropism, Typo, and WordOrder.

## Readability

In **Settings → Style & Readability**, readability analysis is on by default and uses English Flesch scoring with either grammar engine. Choosing another LanguageTool language changes grammar and spelling. You can turn off readability separately when writing in another language. For text with at least 30 words, TextWarden calculates a Flesch Reading Ease score and checks sentence complexity against the selected audience.

### Target audience

| Audience | Minimum score | Intended reader |
| --- | ---: | --- |
| Accessible | 65 | Broad audience, roughly eighth-grade reading level |
| General | 50 | Average adult reader |
| Professional | 40 | Business and professional readers |
| Technical | 30 | Readers familiar with specialized material |
| Academic | 20 | Graduate-level or academic readers |

**General** is the default. A sentence is eligible for a complexity underline when it has at least 12 words and scores more than 10 points below the selected threshold.

Turn off **Show Complexity Underlines** if you want the overall score without violet dashed sentence underlines.

## Apple Intelligence Features

AI Style Suggestions and AI Compose require macOS 26 or later, a supported Apple Silicon Mac, and Apple Intelligence enabled in System Settings. TextWarden uses Apple's Foundation Models framework on-device. The feature is unavailable on Intel Macs, but Harper grammar checking and readability scoring continue to work.

### AI Style Suggestions

AI style suggestions are off by default. Once enabled, TextWarden runs style analysis after grammar analysis with a three-second debounce, a 50-character minimum, and a 30-second minimum interval between automatic checks. You can trigger a check immediately with `⌥⌃S`; selected text is checked by itself, otherwise TextWarden checks the full field.

Choose one writing style:

- **Default:** Clear, natural writing
- **Concise:** Less repetition and filler
- **Formal:** Professional vocabulary and complete sentences
- **Casual:** Conversational phrasing
- **Business:** Direct, action-oriented writing

The **Creativity** control has three presets:

- **Consistent:** Greedy sampling for repeatable output
- **Balanced:** Temperature `0.3` and the default setting
- **Creative:** Temperature `0.5` for more variation

The selected preset is used for manual style checks. Automatic style checks currently use Balanced.

These presets control variation, not correctness. Even Consistent can miss errors or change meaning, and output can change after model or operating-system updates.

TextWarden filters model output before showing it. Suggestions must point to exact source text, change that text, avoid overlapping ranges, and pass app-level safety checks before replacement.

### Quick Rewrite

Select a passage in a supported application and press `⌥⇧R` to rewrite it in place with Apple Intelligence. TextWarden uses your writing style and creativity preset from **Settings → Style & Readability** and asks the on-device model to preserve the original language and meaning. Style checking must be enabled, and TextWarden must be active for the application.

Quick Rewrite is not a translation command. It declines selections whose language is uncertain and discards changed results whose detected language does not confidently match the source. If asked, select a longer passage. Detection can still be wrong, especially for short phrases shared by multiple languages or mixed-language text, so review the result before applying it. Your writing style does not select a different output language.

Every changed AI result appears in a compact **Original / Rewrite** comparison at the bottom of the screen. Your selection stays unchanged until you choose **Apply** or press **Return**; **Cancel** or **Escape** leaves it untouched. The review cancels automatically after 45 seconds, with the countdown inside **Cancel**. Hover anywhere over the review to pause the countdown; a pause mark appears beside the remaining seconds. Press **Space** to remove the time limit. VoiceOver reviews have no time limit. An unchanged result simply reports that no rewrite was suggested. Review the meaning before applying: AI can miss corrections or change facts, and formatting is not guaranteed. Existing grammar correction actions remain separate from AI rewriting.

If Apple Intelligence blocks the first attempt, TextWarden can try Apple's text-transformation mode once and label that alternative in the review. Exact quotation extractions also receive a context-loss warning; this warning does not detect every omission. Press the shortcut again to cancel; changing focus or selection while it is working or awaiting review also cancels the rewrite. With no selection, TextWarden asks you to select text; it never reads clipboard text as input. Selections over 4,000 UTF-8 bytes are rejected rather than truncated. Use your editor's Undo command to undo a replacement where the editor supports it.

Change **Quick Rewrite Selected Text** under **Settings → Keyboard Shortcuts** if another app, such as Raycast, already uses `⌥⇧R`.

### AI Compose

AI Compose generates text from an instruction. Open it from the writing section of the floating indicator or press `⌥⌃W`. With text selected, describe how to rewrite that selection. Without a selection, describe a new draft; nearby document text is not used. Choose a writing style, generate, review the result, then insert it. To change existing text, select it before opening Compose.

Generated text can be inserted into the active field or copied. Retry uses a different sampling seed and a higher temperature to produce another version.

## Sketch Pad

Sketch Pad is TextWarden's built-in editor. Open it from the menu bar or press `⌥⌃N`.

It provides:

- Real-time grammar and spell checking with your selected grammar engine
- Readability scores and sentence analysis
- Apple Intelligence style suggestions and quick rewrites when available
- An insights sidebar grouped by correctness, style, and clarity
- Undo and redo
- Line-number, current-line, invisible-character, and line-wrapping controls
- Automatic document saving

AI quick actions apply to the selection when one exists, or the full document otherwise. The current actions are Professional, Friendly, Concise, and Refine.

## Appearance

Choose **System**, **Light**, or **Dark** under **Settings → Appearance**. The separate **Overlay theme** applies to popovers and indicators. Each System setting follows macOS.

### Suggestion popover

- **Position:** Auto, Above, or Below
- **Show on hover:** Opens suggestions when the pointer rests over an underline or indicator
- **Text size:** 10–20 pt; 13 pt by default

### Underlines

**Show error underlines** controls grammar and spelling underlines globally. Thickness ranges from 1 to 5 pt and defaults to 2 pt. TextWarden hides underlines when the error count exceeds the configured threshold; the threshold ranges from 1 to 20 and defaults to 10.

An app must expose usable character geometry for underlines to appear. The floating indicator remains available when only error counts and suggestions can be shown.

### Floating indicator

The default position can be Top Left, Top Right, Center Left, Center Right, Bottom Left, or Bottom Right. It defaults to Center Right. Drag the indicator along the window edge to remember a different position for a specific app.

**Always show indicator** keeps a green checkmark visible when there are no issues. **Hover delay** ranges from 0 to 1,000 ms in 50 ms steps and defaults to instant.

## Browser Extension

Open **Settings → Browser Extensions** for Chrome, Brave, Vivaldi, Firefox, Zen, or Safari. Choose **Install Extension…** beside your browser for its setup steps. For a connected browser, choose **Manage Extension…**. Click **Done** or the dimmed Settings window to close the instructions. **Manage Websites…** opens individual page and site rules. **Manage Applications…** opens controls for an entire browser.

- **Chrome / Brave:** Choose **Copy Extensions Address**, paste `chrome://extensions` or `brave://extensions` into that browser’s address bar, and press Return. Enable **Developer mode**, choose **Load unpacked**, then use **Open Extension Folder** in TextWarden to locate the folder to select.
- **Vivaldi:** Choose **Open Vivaldi Extensions**, then follow the same **Load unpacked** steps.
- **Firefox / Zen:** Install the bundled signed add-on using **Install in Firefox** or **Install in Zen**. Development builds use **Load Temporary Add-on** in `about:debugging`.
- **Safari:** Enable **TextWarden** in Safari’s Extensions settings. The extension is bundled with the Mac app; signed, notarized builds need no Developer mode.

Keep TextWarden running and click the feather on the web page to grant temporary access. Repeat on another website or port. The extension supports standard fields and basic rich text, not Google Docs or complex editors. Sensitive fields and private windows are excluded.

The toolbar menu provides **Suggestions**, **AI Compose**, and **Rewrite**. **Check this page** remembers a pause for its exact address and path; **Pause site** offers one hour, 24 hours, or until resumed. Scheme and port are preserved, while queries and fragments are ignored. **Show underlines** applies to the current document. Global and per-browser pauses still apply.

After an app update, reload unpacked extensions and affected web pages. Firefox and Zen temporary add-ons must be loaded again after a browser restart. Safari updates with the app. Full setup and development-build notes are in the [browser extension guide](https://github.com/PhilipSchmid/textwarden/blob/main/BrowserExtension/README.md).

## Application and Website Controls

### Supported applications

Apps with dedicated TextWarden configurations are enabled by default. The registry includes Slack, Teams, Claude, ChatGPT, Perplexity, supported browsers, Notion, Apple Mail, Messages, Notes, TextEdit, Reminders, Calendar, Pages, WhatsApp, Telegram, Microsoft Word, PowerPoint, Outlook, Webex, and Proton Mail.

See the [supported-app matrix](README.md#supported-apps) and [application notes](docs/applications/README.md) for known limitations.

### Other applications

For an eligible app without a dedicated configuration, TextWarden asks whether to **Try Safely** or **Keep Paused**. A safe trial uses the floating indicator and copy-only fixes; underlines and direct edits stay off. You can change this choice under **Settings → Applications**. TextWarden can profile the app's Accessibility capabilities locally and cache a strategy recommendation for seven days, but results still depend on the editor.

### Apps paused by default

Terminal, iTerm2, Hyper, Warp, Alacritty, Kitty, WezTerm, Ghostty, Rex, and Terax are paused until resumed by default. Choose **Try Safely** to opt in. Existing explicit per-app choices are preserved; command output and code can produce noisy suggestions.

### Per-app controls

All three application lists show only apps found on this Mac. Uninstalled apps are hidden, even when TextWarden has a built-in rule or saved preference for them.

Eligible apps can be Active, paused for one hour, paused for 24 hours, or paused until resumed. For supported apps, **More → Show Underlines** is checked when underlines are enabled for that app. Turn it off to hide underlines without turning off grammar checking; global underline settings still apply.

To exclude an app, open **Settings → Applications** and choose **Paused Until Resumed**. **Pause Another App…** lets you select an installed app without opening it first. For an app awaiting approval, its **More** menu also offers **Pause Until Resumed**. This choice stays saved across restarts; **Try Safely** lets you opt in later.

**Excluded by TextWarden** lists apps that are never checked. This includes system and credential utilities, plus selected media, viewer, and reporting apps such as 1Password, Photos, Preview, and PDF Expert. **Always Excluded** is read-only: these apps cannot be resumed, even if they were previously enabled. Search by app name or bundle identifier to find one.

If another utility should be excluded for everyone, choose **More → Suggest Default Exclusion…** beside it. TextWarden opens a GitHub draft with only the app name and bundle identifier; explain its purpose and submit it yourself. See the [default exclusion policy](https://github.com/PhilipSchmid/textwarden/blob/main/docs/APPLICATION_EXCLUSIONS.md).

### Website exclusions

Under **Settings → Websites**, add a domain to disable TextWarden in browser text fields on that site. Exact domains such as `github.com` and wildcard patterns such as `*.google.com` cover all ports and schemes. Rules created by the extension can pause a specific page or site, including its port, and expire automatically. Remove a rule here to resume checking.

## Keyboard Shortcuts

In **Settings → Keyboard Shortcuts**, click a shortcut recorder to change its key combination. Use **Enable keyboard shortcuts** to turn the listed actions on or off together.

| Action | Default shortcut |
| --- | --- |
| Toggle TextWarden | `⌥⌃T` |
| Fix all grammar errors with one suggestion | `⌥⌃A` |
| Show grammar suggestions | `⌥⌃G` |
| Show style suggestions | `⌥⌃Y` |
| Show AI Compose | `⌥⌃W` |
| Quick Rewrite Selected Text | `⌥⇧R` |
| Show readability | `⌥⌃R` |
| Run style check | `⌥⌃S` |
| Open or close Sketch Pad | `⌥⌃N` |

When a suggestion popover is open:

| Action | Default shortcut |
| --- | --- |
| Accept the current suggestion | `Tab` |
| Dismiss the popover | `⌥Esc` |
| Previous suggestion | `⌥←` |
| Next suggestion | `⌥→` |
| Apply suggestions 1 through 9 | `⌥1` through `⌥9` |
| Choose by number (10 or more suggestions) | `⌥0`, type the number, then press Return |

Harper and LanguageTool show every available correction in engine order. Scroll longer lists or use the shortcut shown beside a suggestion. In the numbered menu, Escape cancels. Clearing a Quick Apply shortcut removes its hint.

## Diagnostics and Logging

### Runtime health

Open **Settings → Diagnostics** to see TextWarden's current state for the active application. The runtime-health card shows whether checking is active, limited, recovering, or paused, along with the last successful check and detected support capabilities. When TextWarden can recover automatically or needs an action from you, the relevant control appears in the same card.

### Log levels

TextWarden writes to macOS Unified Logging at these levels: Trace, Debug, Info, Warning, Error, and Critical. Info is the default.

File logging is optional. Its default path is:

```text
~/Library/Logs/TextWarden/textwarden.log
```

Most Info-level messages record metadata, but warning and error diagnostics for failed or stale replacements can include short text fragments. Debug and Trace logs may contain more analyzed text. Use verbose logging only while investigating a problem, and review any log before sharing it.

### Debug overlays

The Diagnostics page can draw text-field bounds, CGWindow coordinates, Cocoa coordinates, and character-position markers. These tools help identify Accessibility and coordinate-conversion problems. Leave them off during normal use.

### Export Diagnostics

**Settings → Diagnostics → Export Diagnostics** creates a ZIP containing:

- `diagnostic_overview.json` with system, permission, settings, application-state, statistics, performance, and Apple Intelligence metadata
- Sanitized current and rotated TextWarden log files, when present
- Up to ten recent TextWarden `.crash` or `.ips` reports, when present

The settings dump omits custom-dictionary entries and ignored rule or error text. Website and per-app underline overrides are recorded as counts, while the selected language exclusions are listed by name. Log sanitization anonymizes `/Users/<name>/` paths and removes lines containing common secret keywords. Logs and Apple crash reports can still contain sensitive context, so extract and inspect the ZIP before sharing it.

### Reset options

The Diagnostics page can reset all settings, clear the custom dictionary, clear ignored rules or error text, and reset milestone prompts. Statistics have a separate reset control under **Settings → Statistics**. **Reset All Settings** relaunches TextWarden and shows onboarding again.

## Getting Help

- Choose **Settings → About → Replay Tutorial** to review the floating control, suggestions, and quick actions.
- Read [Troubleshooting](TROUBLESHOOTING.md).
- [Open a bug report](https://github.com/PhilipSchmid/textwarden/issues/new/choose).
- Use [GitHub Discussions](https://github.com/PhilipSchmid/textwarden/discussions) for feature requests and questions.
