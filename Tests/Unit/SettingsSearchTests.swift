import AppKit
import SwiftUI
@testable import TextWarden
import XCTest

@MainActor
final class SettingsSearchTests: XCTestCase {
    func testCatalogAndConditionalDestinations() throws {
        let suite = "SettingsSearch-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = UserPreferences(defaults: defaults)
        prefs.selectedGrammarEngine = .harper
        prefs.showUnderlines = false
        prefs.readabilityEnabled = false
        prefs.enabledCategories.remove("Punctuation")
        prefs.disabledWebsites = ["*.example.test"]
        prefs.ignoredErrorTexts = ["Sample"]
        let items = SettingsSearchItem.catalog(preferences: prefs, words: ["Sample", "sample"], writing: WritingConnection(.openAI))
        XCTAssertEqual(Set(items.map(\.id)).count, items.count)
        XCTAssertEqual(Set(items.map(\.page)), Set(SettingsTab.allCases))
        XCTAssertEqual(SettingsTab.groups.flatMap(\.pages).count, SettingsTab.allCases.count)
        for item in items {
            if let parent = item.prerequisite {
                XCTAssertTrue(items.contains { $0.page == item.page && $0.anchor == parent }, item.title)
            }
        }
        func destination(_ query: String) -> String? {
            SettingsSearchItem.matches(items, query: query).first?.destination
        }
        XCTAssertEqual(destination("OpenRouter"), "Writing provider")
        XCTAssertEqual(destination("monthly allowance"), "Monthly allowance")
        XCTAssertEqual(destination("daily review limit"), "Daily review limit")
        XCTAssertEqual(destination("test connection writing"), "Test connection")
        let local = SettingsSearchItem.catalog(preferences: prefs, words: [], writing: WritingConnection(.ollama))
        XCTAssertFalse(local.contains { $0.title == "Monthly allowance" })
        XCTAssertEqual(SettingsSearchItem.matches(local, query: "monthly usage").first?.destination, "Monthly usage")
        let custom = SettingsSearchItem.catalog(preferences: prefs, words: [], writing: WritingConnection(.compatible))
        XCTAssertFalse(custom.contains { $0.title == "Monthly allowance" })
        XCTAssertEqual(SettingsSearchItem.matches(custom, query: "billing").first?.destination, "Monthly usage")
        XCTAssertEqual(SettingsSearchItem.matches(custom, query: "daily review limit").first?.destination, "Daily review limit")
        XCTAssertEqual(destination("UNDERLINE thickness"), "Show error underlines")
        XCTAssertEqual(destination("complexity underlines"), "Enable Readability Analysis")
        XCTAssertEqual(destination("Oxford comma"), "Punctuation")
        XCTAssertEqual(destination("LanguageTool server address"), "Grammar engine")
        XCTAssertEqual(destination("multilingual proofreading"), "Grammar engine")
        XCTAssertEqual(destination("accuracy ratings"), "Compare grammar engines")
        XCTAssertEqual(destination("memory footprint"), "Compare grammar engines")
        XCTAssertEqual(destination("quick rewrite hotkey"), "Quick Rewrite Selected Text")
        XCTAssertEqual(destination("example.test"), "site:*.example.test")
        XCTAssertEqual(Set(SettingsSearchItem.matches(items, query: "Sample").map(\.anchor)), ["word:Sample", "word:sample", "ignored:Sample"])
        XCTAssertTrue(SettingsSearchItem.matches(items, query: "  ").isEmpty)
        XCTAssertFalse(prefs.showUnderlines)

        prefs.showUnderlines = true
        let enabled = SettingsSearchItem.catalog(preferences: prefs, words: [], writing: WritingConnection(.apple))
        XCTAssertEqual(SettingsSearchItem.matches(enabled, query: "underline thickness").first?.destination, "Thickness")
        XCTAssertFalse(enabled.contains { $0.page == .writingProviders && $0.title == "Test connection" })
    }

    func testNavigationHistoryRestoresPagesAndSearchWithoutRecordingKeystrokes() {
        let controller = PreferencesWindowController()
        XCTAssertFalse(controller.canGoBack)
        XCTAssertFalse(controller.canGoForward)
        controller.selectTab(.appearance)
        controller.selectTab(.appearance)
        controller.query = "web"
        controller.query = "website"
        let result = SettingsSearchItem(.websites, "Website Rules", "Add website")
        controller.open(result)
        controller.goBack()
        XCTAssertEqual(controller.query, "website")
        controller.goBack()
        XCTAssertEqual(controller.query, "")
        XCTAssertEqual(controller.selectedTab, .appearance)
        controller.goBack()
        XCTAssertEqual(controller.selectedTab, .general)
        XCTAssertFalse(controller.canGoBack)
        controller.goForward()
        controller.goForward()
        XCTAssertEqual(controller.query, "website")
        controller.goForward()
        XCTAssertEqual(controller.destination, result)
        XCTAssertFalse(controller.canGoForward)
        controller.goBack()
        controller.selectTab(.browser)
        XCTAssertFalse(controller.canGoForward)
        XCTAssertNil(controller.destination)
        XCTAssertEqual(controller.query, "")
        controller.goBack()
        XCTAssertEqual(controller.query, "website")
        controller.query = ""
        XCTAssertEqual(controller.selectedTab, .appearance)
        controller.goBack()
        XCTAssertEqual(controller.selectedTab, .general)
    }

    func testSketchPadThemeSearchPreservesLocalizedKeywords() {
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: DisplayLanguage.preferenceKey)
        defer { defaults.set(previous, forKey: DisplayLanguage.preferenceKey) }
        defaults.set("de", forKey: DisplayLanguage.preferenceKey)
        let items = SettingsSearchItem.catalog(preferences: .shared, words: [], writing: WritingConnection())
        for term in ["hell", "Sketch Pad", DisplayLanguage.text("Sketch Pad")] {
            XCTAssertTrue(SettingsSearchItem.matches(items, query: term).contains { $0.destination == "Settings theme" }, term)
        }
    }

    func testSketchPadFollowsAppThemeOnOpenAndReuse() async throws {
        try requireDesktopWindows()
        let preferences = UserPreferences.shared
        let previousTheme = preferences.appTheme
        let overlayTheme = preferences.overlayTheme
        let previousAppearance = NSApp.appearance
        let controller = SketchPadWindowController.shared
        defer {
            preferences.appTheme = previousTheme
            controller.hideWindow()
        }
        preferences.appTheme = "Dark"
        controller.showWindow()
        let window = try XCTUnwrap(NSApp.windows.first { $0.toolbar?.identifier == "SketchPadToolbar" })
        XCTAssertEqual(window.appearance?.name, .darkAqua)
        for (theme, expected) in [("Light", NSAppearance.Name.aqua), ("System", nil)] as [(String, NSAppearance.Name?)] {
            preferences.appTheme = theme
            for _ in 0 ..< 100 where window.appearance?.name != expected {
                try await Task.sleep(for: .milliseconds(5))
            }
            XCTAssertEqual(window.appearance?.name, expected)
        }
        controller.hideWindow()
        preferences.appTheme = "Dark"
        controller.showWindow()
        for _ in 0 ..< 100 where window.appearance?.name != .darkAqua {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(window.appearance?.name, .darkAqua)
        XCTAssertEqual(preferences.overlayTheme, overlayTheme)
        XCTAssertEqual(NSApp.appearance, previousAppearance)
    }

    func testSettingsThemeFollowsSelectionWithoutOverridingOverlays() async throws {
        let suite = "SettingsTheme-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = UserPreferences(defaults: defaults)
        preferences.overlayTheme = "Dark"
        let controller = PreferencesWindowController()
        let window = NSWindow()
        let applicationAppearance = NSApp.appearance
        controller.query = "theme"
        controller.applyTheme(to: window, preferences: preferences)
        for (theme, expected) in [("Light", NSAppearance.Name.aqua), ("Dark", .darkAqua), ("System", nil)] as [(String, NSAppearance.Name?)] {
            preferences.appTheme = theme
            for _ in 0 ..< 100 where window.appearance?.name != expected {
                try await Task.sleep(for: .milliseconds(5))
            }
            XCTAssertEqual(window.appearance?.name, expected)
            XCTAssertEqual(NSApp.appearance, applicationAppearance)
            XCTAssertEqual(preferences.overlayTheme, "Dark")
            XCTAssertEqual(controller.query, "theme")
        }
    }

    func testSettingsRebuildsSplitViewWhenLanguageChangesDirection() async throws {
        let controller = PreferencesWindowController()
        func settings(_ direction: LayoutDirection) -> some View {
            PreferencesView(controller: controller).environment(\.layoutDirection, direction)
        }
        let host = NSHostingController(rootView: settings(.leftToRight))
        let window = NSWindow(contentViewController: host)
        window.setContentSize(NSSize(width: 920, height: 650))
        func split(in view: NSView) -> NSSplitView? {
            if let split = view as? NSSplitView { return split }
            return view.subviews.lazy.compactMap { split(in: $0) }.first
        }
        var previous: NSSplitView?
        for direction in [LayoutDirection.leftToRight, .rightToLeft, .leftToRight] {
            host.rootView = settings(direction)
            for _ in 0 ..< 50 {
                host.view.layoutSubtreeIfNeeded()
                if let current = split(in: host.view), current !== previous { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            let current = try XCTUnwrap(split(in: host.view))
            XCTAssertFalse(current === previous)
            previous = current
        }
    }

    func testDeepSearchResultsScrollIntoView() async throws {
        let controller = PreferencesWindowController()
        let host = NSHostingController(rootView: PreferencesView(controller: controller))
        let window = NSWindow(contentViewController: host)
        window.setContentSize(NSSize(width: 920, height: 520))
        func target(in view: NSView) -> NSView? {
            if view.identifier?.rawValue == "settings.searchTarget" { return view }
            return view.subviews.lazy.compactMap { target(in: $0) }.first
        }

        for item in [SettingsSearchItem(.shortcuts, "Quick Apply", "Choose by Number"),
                     SettingsSearchItem(.diagnostics, "Debug Overlays", "Show Character Position Markers")]
        {
            controller.query = item.title
            host.view.layoutSubtreeIfNeeded()
            controller.open(item)
            var visible = false
            for _ in 0 ..< 50 {
                host.view.layoutSubtreeIfNeeded()
                if let marker = target(in: host.view), let scroll = marker.enclosingScrollView {
                    let rect = marker.convert(marker.bounds, to: scroll.documentView)
                    visible = rect.height > 0 && scroll.documentVisibleRect.insetBy(dx: -1, dy: -1).contains(rect)
                }
                if visible { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertTrue(visible, item.title)
        }
        XCTAssertFalse(window.isVisible)
    }

    func testPageFiltersMatchTheSidebarSearchField() async throws {
        let controller = PreferencesWindowController()
        let host = NSHostingController(rootView: PreferencesView(controller: controller))
        let window = NSWindow(contentViewController: host)
        window.setContentSize(NSSize(width: 920, height: 650))

        func fields(in view: NSView) -> [NSSearchField] {
            if let field = view as? NSSearchField { return [field] }
            return view.subviews.flatMap { fields(in: $0) }
        }
        for (tab, placeholder) in [(SettingsTab.applications, "Search applications"), (.websites, "Search websites")] {
            controller.selectTab(tab)
            for _ in 0 ..< 50 {
                host.view.layoutSubtreeIfNeeded()
                if fields(in: host.view).contains(where: { $0.placeholderString == placeholder }) { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            let controls = fields(in: host.view)
            for label in ["Search settings", placeholder] {
                let field = try XCTUnwrap(controls.first { $0.placeholderString == label })
                XCTAssertEqual(field.bounds.height, 28, accuracy: 0.5, label)
                XCTAssertEqual(field.controlSize, .large, label)
            }
        }
    }

    func testLanguagePanelStaysInSettingsWhenResized() async throws {
        let controller = PreferencesWindowController()
        let host = NSHostingController(rootView: PreferencesView(controller: controller))
        let window = NSWindow(contentViewController: host)
        controller.selectTab(.grammar)
        controller.panel = .ignoredLanguages
        func languageField(in view: NSView) -> NSSearchField? {
            if let field = view as? NSSearchField, field.placeholderString == "Search languages by name or code" { return field }
            return view.subviews.lazy.compactMap { languageField(in: $0) }.first
        }

        for size in [NSSize(width: 920, height: 680), NSSize(width: 790, height: 500)] {
            window.setContentSize(size)
            for _ in 0 ..< 50 {
                host.view.layoutSubtreeIfNeeded()
                if languageField(in: host.view) != nil { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            let field = try XCTUnwrap(languageField(in: host.view))
            XCTAssertTrue(field.window === window)
            XCTAssertTrue(host.view.bounds.contains(field.convert(field.bounds, to: host.view)))
        }
        controller.selectTab(.general)
        XCTAssertNil(controller.panel)
    }

    func testSettingsHistoryHandlesMouseButtonsAndSwipes() throws {
        let controller = PreferencesWindowController()
        func mouse(_ button: UInt32, _ type: CGEventType) throws {
            let mouseButton = try XCTUnwrap(CGMouseButton(rawValue: button))
            let cg = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: .zero,
                                           mouseButton: mouseButton))
            XCTAssertTrue(try controller.handleHistoryEvent(XCTUnwrap(NSEvent(cgEvent: cg))))
        }

        controller.selectTab(.dictionary)
        controller.selectTab(.applications)
        try mouse(3, .otherMouseDown)
        XCTAssertEqual(controller.selectedTab, .applications)
        try mouse(3, .otherMouseUp)
        XCTAssertEqual(controller.selectedTab, .dictionary)
        try mouse(4, .otherMouseDown)
        try mouse(4, .otherMouseUp)
        XCTAssertEqual(controller.selectedTab, .applications)
        try mouse(4, .otherMouseUp)
        XCTAssertFalse(controller.canGoForward)

        final class SwipeEvent: NSEvent {
            var horizontal: CGFloat = 1
            override var type: NSEvent.EventType {
                .swipe
            }

            override var deltaX: CGFloat {
                horizontal
            }

            var vertical: CGFloat = 0
            override var deltaY: CGFloat {
                vertical
            }
        }
        let swipe = SwipeEvent()
        XCTAssertTrue(controller.handleHistoryEvent(swipe))
        XCTAssertEqual(controller.selectedTab, .dictionary)
        swipe.horizontal = -1
        XCTAssertTrue(controller.handleHistoryEvent(swipe))
        XCTAssertEqual(controller.selectedTab, .applications)

        swipe.horizontal = 0
        swipe.vertical = 1
        XCTAssertFalse(controller.handleHistoryEvent(swipe))
        controller.panel = .ignoredLanguages
        swipe.horizontal = 1
        swipe.vertical = 0
        XCTAssertFalse(controller.handleHistoryEvent(swipe))
        XCTAssertEqual(controller.selectedTab, .applications)
    }

    func testKeyboardSearchInOffscreenSettingsWindow() async throws {
        let controller = PreferencesWindowController()
        let host = NSHostingController(rootView: PreferencesView(controller: controller))
        let window = NSWindow(contentViewController: host)
        window.setContentSize(NSSize(width: 920, height: 650))
        controller.query = "theme"
        host.view.layoutSubtreeIfNeeded()

        func searchField(in view: NSView) -> NSSearchField? {
            (view as? NSSearchField) ?? view.subviews.compactMap { searchField(in: $0) }.first
        }
        let field = try XCTUnwrap(searchField(in: host.view))
        XCTAssertEqual(field.bounds.height, 28, accuracy: 0.5)
        func pressCommand(_ key: String, code: UInt16) throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                                       timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                       characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code))
            host.view.layoutSubtreeIfNeeded()
            XCTAssertTrue(window.performKeyEquivalent(with: event))
        }
        try pressCommand("f", code: 3)
        for _ in 0 ..< 100 where field.currentEditor() == nil {
            try await Task.sleep(for: .milliseconds(5))
        }
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        XCTAssertEqual(field.delegate?.control?(field, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:))), true)
        await Task.yield()
        host.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(field.delegate?.control?(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))), true)
        XCTAssertEqual(controller.destination?.title, "Settings theme")
        XCTAssertEqual(controller.selectedTab, .appearance)
        for _ in 0 ..< 200 where !field.stringValue.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(field.stringValue, "")
        try pressCommand("[", code: 33)
        XCTAssertEqual(controller.query, "theme")
        // Back restores the search field and enables Forward on the next SwiftUI update.
        for _ in 0 ..< 200 where field.stringValue != "theme" || field.currentEditor() == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(field.stringValue, "theme")
        XCTAssertNotNil(field.currentEditor())
        try pressCommand("]", code: 30)
        XCTAssertEqual(controller.destination?.title, "Settings theme")
        XCTAssertFalse(window.isVisible)
    }
}
