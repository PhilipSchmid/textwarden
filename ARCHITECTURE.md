# TextWarden Architecture

TextWarden is a native macOS writing assistant. It checks spelling, grammar, punctuation, readability, and optional writing style while someone types in another application or in TextWarden's own Sketch Pad. The app combines Swift and SwiftUI, the macOS Accessibility API, a choice of bundled Harper or user-configured LanguageTool, and Apple's on-device Foundation Models framework.

This document explains the current code boundaries and the safest places to extend them.

## System Overview

The main application target supports macOS 14 and later. Grammar checking works locally on that baseline. With the default Apple provider, style suggestions, text generation, and AI-assisted readability tips require macOS 26, an eligible Apple Silicon Mac, and Apple Intelligence enabled in System Settings.

```mermaid
flowchart LR
    App["Active macOS app"] --> Monitor["ApplicationTracker + TextMonitor"]
    Monitor --> Parser["ContentParserFactory"]
    Parser --> Coordinator["AnalysisCoordinator"]
    Coordinator --> Grammar["Harper via Swift-Rust bridge or LanguageTool via HTTP(S)"]
    Coordinator --> Readability["ReadabilityCalculator"]
    Coordinator --> AI["Apple Foundation Models"]
    Grammar --> Presentation["Underlines, indicator, popovers"]
    Readability --> Presentation
    AI --> Presentation
    Presentation --> Replacement["TextReplacementCoordinator"]
    Replacement --> App
```

Harper runs in process by default. Selecting LanguageTool routes grammar checks to the explicitly saved server (localhost by default). Apple Foundation Models run on device. Sparkle handles app updates separately.

## Repository Layout

```text
Sources/
├── Accessibility/      Active-app tracking, AX permissions, and text monitoring
├── App/                Application lifecycle and AnalysisCoordinator extensions
├── AppConfiguration/   Per-app capabilities, behaviors, quirks, and timing
├── ContentParsers/     App-specific extraction and positioning adjustments
├── GrammarBridge/      Swift models and the generated Rust FFI boundary
├── Models/             Preferences, vocabulary, statistics, logging, and domain data
├── Overlay/            Overlay rendering and visibility state
├── Positioning/        AX helpers, coordinate conversion, and geometry strategies
├── SketchPad/          TextWarden's built-in editor
├── TextReplacement/    Validated AX or keyboard-based replacements
├── UI/                 Menu bar, settings, indicator, popovers, and windows
└── Utilities/          Index conversion, filtering, retries, metrics, and diagnostics

GrammarEngine/
├── src/                Rust analyzer, FFI bridge, language filter, and wordlist loader
├── wordlists/          Dictionaries embedded into the Rust static library
└── generated/          swift-bridge generated headers and Swift bindings

Tests/
├── Contract/           Swift-Rust boundary tests
├── Integration/        Coordinator, monitor, and popover behavior tests
├── Performance/        Opt-in performance benchmarks
└── Unit/               Focused Swift unit tests

Scripts/                Build, release, signing, and documentation tooling
Resources/              Help Book resources and packaged assets
```

## Runtime Data Flow

### 1. Find the text source

`ApplicationTracker` reports the frontmost application as an `ApplicationContext`. `AnalysisCoordinator` checks global, application, and temporary-pause preferences before asking `TextMonitor` to observe the focused editable element.

`TextMonitor` uses Accessibility notifications for focus and value changes. The relevant callbacks are:

- `onImmediateTextChange`, used to react to typing before slower extraction completes
- `onTextChange`, used after the current text has been extracted and preprocessed

Accessibility implementations vary widely. TextWarden sets a one-second AX messaging timeout, records call latency through `AXWatchdog`, and temporarily skips calls to an application after a slow or hung request. Apps marked with `AppFeatures.defersTextExtraction`, plus apps whose measured average AX latency exceeds 0.3 seconds, wait for the 0.8-second slow-app debounce before extracting text.

### 2. Parse the application content

`ContentParserFactory` asks `AppRegistry` which `ParserType` belongs to the active bundle identifier. It returns one of the dedicated parsers or `GenericContentParser`.

The `ContentParser` protocol covers more than string cleanup. A parser can:

- extract text from a non-standard accessibility tree;
- reject elements that are not editable content;
- remove quoted messages, signatures, or other app-owned text before analysis;
- adjust selection offsets and UTF-16 handling;
- provide custom bounds or app-specific geometry adjustments;
- disable visual underlines when reliable positioning is not possible.

The current factory includes dedicated parsers for Slack, Claude, browsers, Notion, Mail, Word, PowerPoint, Outlook, Teams, and Webex.

### 3. Run grammar analysis

`AnalysisCoordinator` stores the current `TextSegment`, captures the user's grammar settings on the main actor, then dispatches Harper analysis to `analysisQueue` or schedules a cancellable LanguageTool check. Sketch Pad and the browser extension use the same engine selection.

`GrammarTextLimit` defines the inclusive 100,000 UTF-16-unit editor limit. The Mac app advertises it during the extension handshake. Local LanguageTool requests run sequentially within the configured request size, and each response is mapped back to the original document’s Unicode-scalar offsets. Off-device checks enforce the configured whole-document cap before sending any text.

Each background request carries a `GrammarAnalysisRequest` with four identity checks:

- generation number;
- source text;
- application context;
- monitored `AXUIElement` identity.

When work returns to the main actor, all four values must still match. A focus change, new edit, stopped monitor, or newer request invalidates the old result. This prevents a result from one field or document from appearing in another.

`Sources/GrammarBridge/GrammarEngine.swift` converts the captured settings to swift-bridge values. `GrammarEngine/src/bridge.rs` exposes the FFI-safe API, and `GrammarEngine/src/analyzer.rs` builds a Harper `Document`, configures its linter, and returns Unicode-scalar ranges with messages and suggestions.

The Rust dictionary combines Harper's curated dictionary with whichever bundled wordlists the user enabled:

- internet abbreviations;
- Gen Z slang;
- IT terminology;
- brands and product names;
- first names;
- surnames.

The merged dictionary is cached by that six-flag configuration. Harper linters are checked out from a small process-wide pool keyed by the dictionary instance, dialect, and punctuation rules; checks run outside the pool lock. Only texts up to 4,096 bytes are eligible, and each linter is discarded after 16 checks. At most two idle linters are retained. Harper caches misspelled words, suggestions, and lint data in memory: entries idle for 60 seconds are discarded on the next pool access, so data can remain until another check or process exit. Larger texts use a fresh linter. `whatlang` provides optional detection across its full 70-language catalog. Swift receives that catalog through the Rust FFI and persists selected non-English languages as ISO 639-3 codes rather than maintaining a second detector list.

For each analysis, Rust detects the language of semantic segments once and records both UTF-8 byte ranges and Unicode-scalar ranges. The same summary drives the early Harper skip, readability decision, and post-analysis error filtering. Only reliable detections matching a selected language are ignored; unknown or unreliable segments fail open. Harper is skipped for the complete document only when selected languages cover more than 60% of all substantive segments.

### 4. Filter and enrich results

`LanguageToolProfile` snapshots the writing language, preferred regional dictionaries, enabled categories, ignored server rules, language exclusions and six wordlist switches. `LanguageToolClient` posts directly to the configured server and maps UTF-16 matches to validated Unicode-scalar ranges. The client bounds the response while reading and refuses redirects. `LanguageToolConnection` shares failure state among editors and Settings. After a transient failure it uses a fixed sample to probe the selected server with backoff, then invalidates editor results on recovery. The profile uses the bundled word lists to suppress spelling matches and the local detector to suppress findings in excluded passages.

`GrammarErrorFilter` runs in Swift after either engine. It removes disabled categories and ignored rules, then checks the user's custom vocabulary, the macOS learned-word dictionary, and globally ignored error text. Keeping these user-controlled filters outside the Rust dictionary makes changes visible without rebuilding the merged dictionary.

`ReadabilityCalculator` calculates Flesch Reading Ease for English text. `AnalysisCoordinator` only runs the document readability path when the feature is enabled and the text has at least 30 words. Sentence-level results are evaluated against the selected target audience.

Optional style work is debounced and sent to `FoundationModelsEngine`. It uses structured `@Generable` output on macOS 26 and supports the Consistent, Balanced, and Creative presets. Style results have their own LRU cache, generation guard, and `SuggestionTracker` filtering.

### 5. Present suggestions

`UnifiedSuggestion` gives grammar, style, and readability items a common UI shape while preserving engine-specific fields such as Harper lint IDs, alternative corrections, AI confidence, and readability scores.

The floating indicator can show three sections:

| Section | Content |
|---|---|
| Grammar | Spelling, grammar, and punctuation results |
| Style and clarity | Foundation Models style suggestions and readability state |
| Text generation | On-device Foundation Models generation action |

`ErrorOverlayWindow` owns the transparent overlay used for inline marks. `UnderlineStateManager` updates grammar, style, and readability underlines as one immutable `UnderlineState`, including hover and locked-highlight indices.

Visual underlines are shown only when every relevant gate passes:

1. The global and per-app underline preferences are enabled.
2. The app configuration allows visual underlines.
3. The visible error count does not exceed `UserPreferences.maxErrorsForUnderlines`, whose default is 10. When the host does not provide a usable visible range, the limit applies to the full error count.
4. Apps that require a typing pause are no longer in an active typing state.
5. Positioning returns usable bounds with confidence of at least 0.5.

The floating indicator can still show a result count when inline positioning is unavailable.

## Application Configuration

TextWarden intentionally separates technical capabilities from interaction behavior.

### AppRegistry

`Sources/AppConfiguration/AppRegistry.swift` is the source of truth for `AppConfiguration`. It selects:

- the content parser;
- preferred and disabled positioning strategies;
- standard or browser-style replacement;
- font assumptions;
- feature flags such as typing pauses, deferred extraction, formatted text, and frame validation.

The registry also assigns one default product policy to every bundle identifier: supported,
safe trial, paused by default, or ignored. `UserPreferences` stores only the user's overrides;
settings views must not change application state merely by listing an app.

Unknown applications can be probed by `StrategyProfiler`. `StrategyRecommendationEngine` turns the observed AX capabilities into a configuration, and `StrategyProfileCache` stores the result in `~/Library/Application Support/TextWarden/strategy-profiles.json`. Profiles expire after seven days.

### AppBehaviorRegistry

`Sources/AppConfiguration/AppBehaviorRegistry.swift` stores the full overlay behavior for each known bundle identifier. Every `AppBehavior` supplies:

```swift
protocol AppBehavior {
    var bundleIdentifier: String { get }
    var displayName: String { get }
    var underlineVisibility: UnderlineVisibilityBehavior { get }
    var popoverBehavior: PopoverBehavior { get }
    var scrollBehavior: ScrollBehavior { get }
    var mouseBehavior: MouseBehavior { get }
    var coordinateSystem: CoordinateSystemBehavior { get }
    var timingProfile: TimingProfile { get }
    var knownQuirks: Set<AppQuirk> { get }
    var usesUTF16TextIndices: Bool { get }
}
```

Known applications get explicit behavior files under `Sources/AppConfiguration/Behaviors/`. Unknown bundle identifiers receive a conservative `DefaultBehavior`. Keeping Slack, Notion, Mail, Office, and browser behavior separate prevents a fix for one accessibility implementation from changing another.

## Position Resolution

`PositionResolver` chooses geometry providers from the active app configuration. The registered strategies are sorted into four tiers:

1. `precise`: dedicated app strategies, text markers, Chromium, and AX range bounds;
2. `reliable`: insertion point, element tree, line index, origin, and anchor search;
3. `estimated`: font metrics;
4. `fallback`: reserved for last-resort implementations.

Each `GeometryProvider` reports a `GeometryResult` containing Cocoa screen bounds, optional per-line bounds, confidence, a strategy name, and debug metadata. A result is usable only when its confidence is at least 0.5 and its bounds have positive width and height.

The resolver checks visibility and the AX watchdog before trying a strategy. It validates returned bounds against the editable area, caches successful geometry, and clears both the shared cache and strategy-owned caches when the text layout changes. If the range is off-screen or every safe strategy fails, it returns an unavailable result instead of drawing in the wrong place.

### Coordinate systems and text indices

Accessibility geometry normally arrives in Quartz coordinates, whose origin is at the top left. AppKit and SwiftUI use Cocoa screen coordinates, whose origin is at the bottom left. Use `CoordinateMapper` for those conversions.

The grammar bridge supplies Unicode-scalar offsets for both engines. Target AX APIs may expect grapheme-cluster or UTF-16 offsets. Use `TextIndexConverter`; do not duplicate conversion code. Emoji and zero-width-joiner sequences are the common failure cases.

## Text Replacement

`TextReplacementCoordinator` is the narrow replacement entry point. It creates a `ReplacementContext`, asks `ReplacementValidator` to confirm the element, bounds, and expected source text, then routes by `AppFeatures.textReplacementMethod`:

| Method | Implementation | Intended target |
|---|---|---|
| `.standard` | `StandardReplacement` | Apps where AX value replacement works |
| `.browserStyle` | `KeyboardReplacement` | Browser, Electron, WebKit, and Office cases that require selection plus paste |

`ReplacementContext` starts with the grammar engine’s Unicode-scalar range and converts it to UTF-16 or grapheme indices according to `AppBehavior.usesUTF16TextIndices`. A failed conversion or source-text mismatch stops the replacement.

Some applications still need additional coordination in `AnalysisCoordinator+TextReplacement.swift`, including WebKit markers, Slack formatting preservation, focus-bounce recovery, and forced reanalysis after a paste. New code should use `TextReplacementCoordinator` for the common path before adding an app-specific exception.

## Browser Extension

`BrowserExtension` uses temporary page access to extract editor text and UTF-16 ranges, draw browser underlines, and apply edits through the browser’s undo-preserving editing command. Its background context binds each editor session to its originating tab and shares one native connection with the toolbar popup. Reconnection requests fresh snapshots instead of replaying editor text or edits. Explicit popup connections may launch the registered app; background retries do not. `TextWardenBrowserHost`, embedded in the app, relays bounded native-messaging frames over a private, same-user Unix socket to `BrowserIntegration`. The host verifies its launching browser’s vendor signature and derives Chrome, Brave, Vivaldi, Firefox, or Zen identity from that process and overwrites the browser identity and process ID in extension input; the app binds each connection to its running browser process for focus, pause, and replacement routing.

`BrowserIntegration` reuses the grammar engine, filters, preferences, Foundation Models, and native popover views. It owns browser sessions and revision checks; `AnalysisCoordinator` suspends AX monitoring only while the extension owns the active browser editor or a page the user explicitly paused. Paused pages retain a text-free ownership session so the native fallback does not reactivate underneath the page pause. Other fields and applications retain their existing AX path. Replacements require matching text and revision, and AI replacements also require the original selection. The extension honors canceled `beforeinput` events and revalidates before editing.

The toolbar popup owns page controls and reads saved website rules from the Mac app through validated configuration messages. Page activation runs in the background context so it survives the popup closing. The editor indicator shares page state with the popup and uses the native app’s appearance preference.

Browser replacements acknowledge the resulting text and revision before the native popover advances. Shared popover ownership and AX suppression prevent simultaneous native/browser grammar UI. Exact page and origin rules live in the existing native website settings, preserving non-default ports and path case while dropping query strings and fragments.

The browser pill receives native dimensions, colors, visibility, and hover preferences. Underline hover uses the native suggestion popover; dragging snaps to viewport edges. Pill right-click opens the toolbar popup, which owns page controls and the app’s existing pause settings. `Scripts/browser-extension.py` derives manifest versions from `Info.plist` and packages only runtime files for the release workflow.

`BrowserSetup` derives Chrome’s fixed extension ID from the bundled manifest’s public key and registers its exact origin and helper path for the current user at app startup for installed browsers and when a supported browser launches or becomes active. Safari uses its app-group listener. Unchanged registration is left intact; missing or stale registration is repaired automatically. No user-entered ID is needed. The Browser settings tab reports a live connection rather than inferring extension installation from an idle browser. Firefox and Zen use the fixed Gecko extension ID and per-browser native messaging registration. Safari embeds a signed, sandboxed app extension and uses a private app-group socket; requests and replies remain scoped to the originating extension context. Both socket endpoints require the same user and an expected TextWarden code signature. Chromium and Firefox receive separate bundled folders and release manifests; Safari ships inside the app. Google Docs and other complex editors are unsupported. See [the extension guide](BrowserExtension/README.md).

## Sketch Pad

`Sources/SketchPad/` is TextWarden's built-in writing workspace. `SketchPadViewModel` calls `GrammarEngine` directly, calculates document and selection readability, and uses `FoundationModelsEngine` for style suggestions or readability tips when Apple Intelligence is available. Its underline view is separate from the cross-application AX overlay because TextWarden owns the editor and its layout.

Documents and window state live in the Sketch Pad model and store classes. Markdown import, extraction, rendering, and attributed-string formatting are kept in the same module.

## Threading and Ownership

`AnalysisCoordinator`, `TextMonitor`, the dependency protocols that touch application state, and the main UI controllers are isolated to `@MainActor`.

Background work is limited to components that are designed for it:

- `analysisQueue` runs synchronous Rust grammar calls;
- Swift concurrency runs Foundation Models operations without blocking the main actor;
- `ResourceMonitor` samples on a utility queue;
- `AIRephraseCache` and `StrategyProfileCache` provide their own synchronization.

Keep these rules when extending the code:

- Capture user preferences and AX identity on the main actor before dispatching work.
- Return UI and observable-state mutations to the main actor.
- Treat every AX call as fallible and potentially slow.
- Use weak captures for long-lived callbacks and event monitors.
- Invalidate timers before replacing them, and remove global event monitors during cleanup.
- Reject stale asynchronous results instead of trying to reconcile them with newer text.

## Dependency Injection

`Sources/App/Dependencies.swift` defines the service protocols used by `AnalysisCoordinator` and its extensions. `DependencyContainer.production` wires the real implementations, including `GrammarEngine`, `AppRegistry`, `PositionResolver`, `ContentParserFactory`, `TypingDetector`, and `TextReplacementCoordinator`.

Tests can construct a `DependencyContainer` with mocks for the protocol-backed services. `Services.current` is a small bridge for code that cannot yet receive a dependency through an initializer; constructor injection remains the preferred path.

## Design Rules

### Fail closed around text and geometry

Do not apply a correction unless the source text still matches. Do not draw an underline unless the bounds are visible and usable. A missing suggestion is safer than changing or marking the wrong text.

### Use the shared infrastructure

Before adding a helper, check these locations:

| Need | Existing type |
|---|---|
| Text index conversion | `TextIndexConverter` |
| Quartz/Cocoa conversion | `CoordinateMapper` |
| Safe AX access | `AccessibilityBridge` and `AXAsyncBridge` |
| Position retries | `RetryScheduler` |
| Clipboard preservation | `ClipboardManager` |
| Grammar filtering | `GrammarErrorFilter` |
| Overlay visibility | `OverlayStateMachine` and `UnderlineStateManager` |

### Log through Logger

Use `Logger`, never `print()`. The available categories are `general`, `permissions`, `analysis`, `accessibility`, `ffi`, `llm`, `ui`, `performance`, `errors`, `lifecycle`, and `rust`. Levels run from `trace` through `critical`.

```swift
Logger.info("User accepted suggestion", category: Logger.ui)
Logger.debug("AX bounds unavailable", category: Logger.accessibility)
Logger.error("Style analysis failed: \(error.localizedDescription)", category: Logger.llm)
```

Do not log monitored text. Log identifiers, lengths, categories, timings, and error metadata instead.

## How to Add a New App

Most applications start with `DefaultBehavior` plus an automatically generated capability profile. Add explicit support only when testing shows that the generic path is unreliable.

1. Add an `AppBehavior` under `Sources/AppConfiguration/Behaviors/` and register it in `AppBehaviorRegistry`.
2. If the app needs a parser, dedicated strategy, or feature override, add an `AppConfiguration` to `AppRegistry`.
3. Reuse an existing `ParserType` and positioning strategy when its AX behavior really matches. Otherwise implement the relevant protocol and register the new type.
4. Add regression tests for the discovered AX behavior and for any new app configuration.
5. Run `make run` for manual testing in the target app, then run `make ci-check` before committing.

For host-app testing, the README support table, and the indexed app guide, follow the [new application checklist](CONTRIBUTING.md#adding-or-fixing-app-support).

## Testing and Build Flow

```bash
make run       # Build, install and launch /Applications/TextWarden Dev.app
make test      # Run Rust tests and the selected Swift test suite
make ci-check  # Format checks, lint, Rust tests, Swift tests, and release build
```

`make test` includes the Rust suite plus selected Swift unit, contract, and integration test classes. The performance benchmarks under `Tests/Performance/` are not part of that default Swift invocation.

`make build` builds the Rust static library for Intel and Apple Silicon, combines it into a universal library, rebuilds the Help Book with Pandoc, and then builds the Xcode target. See [BUILD.md](BUILD.md) for prerequisites and [CONTRIBUTING.md](CONTRIBUTING.md) for branch, commit, and pull-request rules.

The main app routes writing actions through `WritingEngine`. The default calls Foundation Models. Optional providers use stateless HTTPS requests or a loopback server, with a separate opt-in for debounced paragraph review. The main app owns credentials, request accounting and source validation. [Writing providers](docs/WRITING_PROVIDERS.md)
