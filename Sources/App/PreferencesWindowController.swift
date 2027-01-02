//
//  PreferencesWindowController.swift
//  TextWarden
//
//  Controls which tab is shown in the preferences window
//

import AppKit
import Combine
import Foundation

/// Type-safe enum for settings tabs - use this instead of raw integers
/// to ensure navigation remains correct even if tabs are reordered
enum SettingsTab: Int, CaseIterable {
    case general = 0
    case grammar = 1
    case style = 2
    case applications = 3
    case websites = 4
    case statistics = 5
    case diagnostics = 6
    case about = 7
    case browser = 8
    case appearance
    case shortcuts
    case dictionary
    case writingProviders

    static let groups: [(title: String?, pages: [Self])] = [
        (nil, [.general, .appearance, .shortcuts]),
        ("Writing", [.grammar, .dictionary, .style]),
        ("Integrations", [.writingProviders, .applications, .browser, .websites]),
        ("Information", [.statistics, .diagnostics, .about]),
    ]

    var label: (title: String, symbol: String) {
        switch self {
        case .general: ("General", "gearshape")
        case .appearance: ("Appearance", "paintbrush")
        case .shortcuts: ("Keyboard Shortcuts", "keyboard")
        case .grammar: ("Grammar", "text.badge.checkmark")
        case .dictionary: ("Dictionary", "text.book.closed")
        case .style: ("Style & Readability", "sparkles")
        case .writingProviders: ("Writing Providers", "cpu")
        case .applications: ("Applications", "app.badge")
        case .browser: ("Browser Extensions", "puzzlepiece.extension")
        case .websites: ("Websites", "globe")
        case .statistics: ("Statistics", "chart.bar")
        case .diagnostics: ("Diagnostics", "wrench.and.screwdriver")
        case .about: ("About", "info.circle")
        }
    }
}

enum SettingsPanel {
    case ignoredLanguages
    case browserExtension(bundleID: String, name: String)
}

@MainActor
final class PreferencesWindowController: ObservableObject {
    static let shared = PreferencesWindowController()
    static let windowIdentifier = NSUserInterfaceItemIdentifier("TextWarden.Settings")

    private struct Location: Equatable {
        var page: SettingsTab
        var destination: SettingsSearchItem?
        var query = ""

        var isSearching: Bool {
            !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    @Published var panel: SettingsPanel?
    @Published var searchFocusRequest = 0
    @Published private var location = Location(page: .general)
    private var back: [Location] = []
    private var forward: [Location] = []
    private var themeObserver: AnyCancellable?

    var selectedTab: SettingsTab {
        location.page
    }

    var destination: SettingsSearchItem? {
        location.destination
    }

    var isSearching: Bool {
        location.isSearching
    }

    var windowTitle: String {
        DisplayLanguage.text(isSearching ? "Search Results" : selectedTab.label.title)
    }

    var canGoBack: Bool {
        !back.isEmpty
    }

    var canGoForward: Bool {
        !forward.isEmpty
    }

    var query: String {
        get { location.query }
        set {
            guard newValue != location.query else { return }
            var next = location
            next.query = newValue
            if !isSearching, next.isSearching {
                visit(next)
            } else {
                if isSearching, !next.isSearching {
                    next.query = ""
                    if back.last == next { back.removeLast() }
                }
                forward.removeAll()
                location = next
            }
        }
    }

    func applyTheme(to window: NSWindow, preferences: UserPreferences = .shared) {
        themeObserver = preferences.bindAppTheme(to: window)
    }

    func selectTab(_ tab: SettingsTab) {
        visit(Location(page: tab))
    }

    func open(_ result: SettingsSearchItem) {
        visit(Location(page: result.page, destination: result))
    }

    private func visit(_ next: Location) {
        panel = nil
        guard next != location else { return }
        back.append(location)
        forward.removeAll()
        location = next
    }

    func goBack() {
        guard let previous = back.popLast() else { return }
        forward.append(location)
        location = previous
        if isSearching { searchFocusRequest += 1 }
    }

    func goForward() {
        guard let next = forward.popLast() else { return }
        back.append(location)
        location = next
        if isSearching { searchFocusRequest += 1 }
    }

    func handleHistoryEvent(_ event: NSEvent) -> Bool {
        guard panel == nil else { return false }
        switch event.type {
        case .swipe where abs(event.deltaX) > abs(event.deltaY):
            // Mouse drivers can translate Back and Forward into discrete AppKit swipes.
            if event.deltaX > 0 {
                goBack()
            } else {
                goForward()
            }
            return true
        case .otherMouseDown where event.buttonNumber == 3 || event.buttonNumber == 4:
            return true
        case .otherMouseUp where event.buttonNumber == 3:
            goBack()
            return true
        case .otherMouseUp where event.buttonNumber == 4:
            goForward()
            return true
        default:
            return false
        }
    }
}

/// Route history gestures within Settings before the view under the pointer receives them.
final class SettingsWindow: NSWindow {
    var navigation = PreferencesWindowController.shared

    override func sendEvent(_ event: NSEvent) {
        // The native toolbar sits above the SwiftUI panel backdrop.
        if navigation.panel != nil, event.type == .leftMouseDown, event.locationInWindow.y >= contentLayoutRect.maxY {
            navigation.panel = nil
            return
        }
        if isKeyWindow, attachedSheet == nil, NSApp.modalWindow == nil, navigation.handleHistoryEvent(event) { return }
        super.sendEvent(event)
    }
}

@MainActor
extension UserPreferences {
    /// Keep the app theme local to each window so overlays retain their own appearance.
    func bindAppTheme(to target: NSWindow) -> AnyCancellable {
        weak var window = target
        func apply(_ theme: String) {
            window?.appearance = switch theme {
            case "Light": NSAppearance(named: .aqua)
            case "Dark": NSAppearance(named: .darkAqua)
            default: nil
            }
        }
        apply(appTheme)
        return $appTheme.dropFirst().removeDuplicates().receive(on: DispatchQueue.main).sink(receiveValue: apply)
    }
}
