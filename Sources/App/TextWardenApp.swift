//
//  TextWardenApp.swift
//  TextWarden
//
//  Created by phisch on 09.11.2025.
//
//  Main entry point for TextWarden menu bar application.
//

import KeyboardShortcuts
import os.log
import SwiftUI

enum StartupSetup: Equatable {
    case onboarding
    case restoreAccessibility

    static func required(hasCompletedOnboarding: Bool, hasPermission: Bool) -> StartupSetup? {
        if !hasCompletedOnboarding {
            return .onboarding
        }
        return hasPermission ? nil : .restoreAccessibility
    }
}

@main
struct TextWardenApp: App {
    @AppStorage(DisplayLanguage.preferenceKey) private var displayLanguage = DisplayLanguage.system
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var permissionManager = PermissionManager.shared

    var body: some Scene {
        // Menu bar app - hidden placeholder scene (no visible window)
        WindowGroup(id: "hidden-placeholder") {
            EmptyView()
                .frame(width: 0, height: 0)
                .hidden()
        }
        .environment(\.locale, Locale(identifier: DisplayLanguage.resolve(displayLanguage, preferred: Bundle.main.preferredLocalizations)))
        .defaultSize(width: 0, height: 0)
        .windowResizability(.contentSize)
        .commands {
            // App menu customizations
            CommandGroup(replacing: .appInfo) {
                Button(DisplayLanguage.formatted("About TextWarden")) {
                    PreferencesWindowController.shared.selectTab(.about)
                    NSApp.sendAction(#selector(AppDelegate.openSettingsWindow(selectedTab:)), to: nil, from: nil)
                }
            }

            CommandGroup(after: .appInfo) {
                Button(DisplayLanguage.formatted("Check for Updates...")) {
                    UpdaterViewModel.shared.checkForUpdates()
                }
                .disabled(BuildInfo.isDevelopment)
            }

            CommandGroup(replacing: .help) {
                Button(DisplayLanguage.formatted("TextWarden Help")) {
                    let language = DisplayLanguage.current
                    if language != Bundle.main.preferredLocalizations.first,
                       let index = DisplayLanguage.helpPage(in: language),
                       NSWorkspace.shared.open(index) { return }
                    NSApp.showHelp(nil)
                }
                Divider()
                Button(DisplayLanguage.formatted("Replay Tutorial")) {
                    NSApp.sendAction(#selector(AppDelegate.openTutorialWindow), to: nil, from: nil)
                }
            }

            CommandGroup(replacing: .appSettings) {
                Button(DisplayLanguage.formatted("Settings...")) {
                    PreferencesWindowController.shared.selectTab(.general)
                    NSApp.sendAction(#selector(AppDelegate.openSettingsWindow(selectedTab:)), to: nil, from: nil)
                }
                .keyboardShortcut(",", modifiers: .command)
            }

            // Replace default New Window with New Sketch
            CommandGroup(replacing: .newItem) {
                Button(DisplayLanguage.formatted("New Sketch")) {
                    // Show Sketch Pad window if not visible
                    SketchPadWindowController.shared.showWindow()
                    // Create new sketch
                    SketchPadViewModel.shared.newDocument()
                }
                .keyboardShortcut("n", modifiers: .command)
            }

            // Add Save command
            CommandGroup(replacing: .saveItem) {
                Button(DisplayLanguage.formatted("Save")) {
                    Task {
                        await SketchPadViewModel.shared.saveCurrentDocument()
                    }
                }
                .keyboardShortcut("s", modifiers: .command)
            }

            // Standard Edit menu commands (Undo, Redo, Cut, Copy, Paste, Select All)
            TextEditingCommands()

            // Format menu for Sketch Pad text formatting
            CommandMenu(DisplayLanguage.formatted("Format")) {
                Button(DisplayLanguage.formatted("Bold")) {
                    SketchPadViewModel.shared.toggleBold()
                }
                .keyboardShortcut("b", modifiers: .command)

                Button(DisplayLanguage.formatted("Italic")) {
                    SketchPadViewModel.shared.toggleItalic()
                }
                .keyboardShortcut("i", modifiers: .command)

                Button(DisplayLanguage.formatted("Underline")) {
                    SketchPadViewModel.shared.toggleUnderline()
                }
                .keyboardShortcut("u", modifiers: .command)

                Button(DisplayLanguage.formatted("Strikethrough")) {
                    SketchPadViewModel.shared.toggleStrikethrough()
                }
                .keyboardShortcut("x", modifiers: [.command, .shift])

                Divider()

                Button(DisplayLanguage.formatted("Heading 1")) {
                    SketchPadViewModel.shared.toggleHeading(level: 1)
                }
                .keyboardShortcut("1", modifiers: .command)

                Button(DisplayLanguage.formatted("Heading 2")) {
                    SketchPadViewModel.shared.toggleHeading(level: 2)
                }
                .keyboardShortcut("2", modifiers: .command)

                Button(DisplayLanguage.formatted("Heading 3")) {
                    SketchPadViewModel.shared.toggleHeading(level: 3)
                }
                .keyboardShortcut("3", modifiers: .command)

                Divider()

                Button(DisplayLanguage.formatted("Clear Formatting")) {
                    SketchPadViewModel.shared.clearFormatting()
                }
                .keyboardShortcut("\\", modifiers: .command)
            }
        }
    }
}

/// AppDelegate handles menu bar controller initialization
class AppDelegate: NSObject, NSApplicationDelegate {
    var menuBarController: MenuBarController?
    var analysisCoordinator: AnalysisCoordinator?
    var settingsWindow: NSWindow? // Keep strong reference to settings window
    var onboardingWindow: NSWindow? // Keep strong reference to onboarding window
    var tutorialWindow: NSWindow? // Replayable interactive tutorial
    var sketchPadWindow: NSWindow? // Keep strong reference to sketch pad window (managed by SketchPadWindowController)

    /// Shared updater view model for Sparkle auto-updates
    /// Uses singleton to ensure only ONE SPUStandardUpdaterController exists
    @MainActor var updaterViewModel: UpdaterViewModel {
        UpdaterViewModel.shared
    }

    func applicationDidFinishLaunching(_: Notification) {
        Logger.info("Application launched", category: Logger.lifecycle)

        // Initialize crash tracking at launch so the previous session can be assessed before
        // TextWarden starts Accessibility work. The manager stores only heartbeat metadata.
        _ = CrashRecoveryManager.shared

        // Enable key repeat instead of showing accent picker when holding keys
        // This is the expected behavior for text editors - users can still access
        // accents via Option+key combinations
        UserDefaults.standard.set(false, forKey: "ApplePressAndHoldEnabled")

        // Log build information for debugging
        Logger.info("Build Info - Version: \(BuildInfo.fullVersion), Built: \(BuildInfo.buildTimestamp) (\(BuildInfo.buildAge))", category: Logger.lifecycle)

        // CRITICAL: Set global timeout for Accessibility API calls
        // The default is 6 seconds which causes severe freezing with apps that have slow AX implementations
        // (e.g., Microsoft Office overlays). Setting to 1.0s is the industry standard and
        // provides a reasonable upper bound while preventing severe freezes.
        // When timeout expires, AX calls return kAXErrorCannotComplete instead of blocking indefinitely.
        // Reference: https://github.com/lwouis/alt-tab-macos uses this same approach.
        // NOTE: For apps with slow AX (Outlook), we also use deferred text extraction
        // to reduce the frequency of AX calls during typing - see defersTextExtraction flag.
        let axTimeout: Float = 1.0
        let timeoutResult = AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), axTimeout)
        if timeoutResult == .success {
            Logger.info("Set global AX messaging timeout to \(axTimeout)s", category: Logger.accessibility)
        } else {
            Logger.warning("Failed to set AX messaging timeout: \(timeoutResult.rawValue)", category: Logger.accessibility)
        }

        // Initialize unified logging (Rust → Swift bridge)
        Logger.registerRustLogCallback()

        NotificationCenter.default.addObserver(self, selector: #selector(refreshWindowLanguage), name: DisplayLanguage.didChange, object: nil)
        BrowserIntegration.shared.start()

        // Initialize Rust logging (with Swift callback now registered)
        let logLevel = Logger.minimumLogLevel
        initialize_logging(logLevel.rawValue)
        Logger.info("Rust logging initialized with level: \(logLevel.rawValue) (unified)", category: Logger.ffi)

        // Record app session for statistics
        UserStatistics.shared.recordSession()

        // Set app launch timestamp for "This Session" filtering
        UserStatistics.shared.appLaunchTimestamp = Date()

        // Perform periodic cleanup of old statistics data
        UserStatistics.shared.performPeriodicCleanup()

        // Start resource monitoring
        ResourceMonitor.shared.startMonitoring()
        Logger.info("Resource monitoring started", category: Logger.lifecycle)

        NSApp.setActivationPolicy(.accessory)

        Logger.info("Set as menu bar app (no dock icon)", category: Logger.lifecycle)

        // Hosted unit tests can render Settings without activating the developer's desktop.
        let environment = ProcessInfo.processInfo.environment
        let showStartupWindows = environment["XCTestConfigurationFilePath"] == nil || environment["TEXTWARDEN_TEST_DESKTOP"] == "1"

        // CRITICAL: LSUIElement apps don't receive activation events, so the main run loop
        // doesn't fully "spin" until something creates a Cocoa event. This causes timers,
        // GCD on main queue, and NSWorkspace notifications to be delayed by 30+ seconds.
        // Calling activate() manually kick-starts the event loop, but it must be delayed
        // until after the app infrastructure is fully initialized (research shows calling it
        // too early can cause it to fail silently).
        DispatchQueue.main.asyncAfter(deadline: .now() + TimingConstants.shortDelay) {
            guard showStartupWindows else { return }
            Logger.debug("Calling NSApp.activate() to kick-start event loop", category: Logger.lifecycle)
            NSApp.activate(ignoringOtherApps: false)
            Logger.debug("NSApp.activate() completed", category: Logger.lifecycle)
        }

        // Initialize menu bar controller
        menuBarController = MenuBarController()
        Logger.info("Menu bar controller initialized", category: Logger.lifecycle)

        // Note: Menus are configured via SwiftUI Commands in TextWardenApp.body.commands
        Logger.info("SwiftUI Commands will handle menu setup", category: Logger.lifecycle)

        // Setup keyboard shortcuts
        setupKeyboardShortcuts()

        // CRITICAL: Disable popover-specific shortcuts at startup
        // These shortcuts (Tab, Option+Escape, etc.) must only be active when the popover is visible
        // Otherwise they intercept keypresses globally and break normal app behavior
        KeyboardShortcuts.Name.disablePopoverShortcuts()
        Logger.info("Keyboard shortcuts initialized (popover shortcuts disabled until needed)", category: Logger.lifecycle)

        // Sparkle handles automatic update checks based on user preference (automaticallyChecksForUpdates)
        // Do NOT manually call checkForUpdatesInBackground() - this interferes with Sparkle's scheduler
        // See: https://sparkle-project.org/documentation/programmatic-setup/
        Logger.info("Sparkle auto-update: \(updaterViewModel.automaticallyChecksForUpdates ? "enabled" : "disabled")", category: Logger.lifecycle)

        // Check permissions and onboarding status
        let permissionManager = PermissionManager.shared
        let hasPermission = permissionManager.isPermissionGranted
        let hasCompletedOnboarding = UserPreferences.shared.hasCompletedOnboarding
        Logger.info("Accessibility permission check: \(hasPermission ? "Granted" : "Not granted")", category: Logger.permissions)
        Logger.info("Onboarding completed: \(hasCompletedOnboarding)", category: Logger.lifecycle)

        let setup = StartupSetup.required(hasCompletedOnboarding: hasCompletedOnboarding, hasPermission: hasPermission)

        if let setup {
            // Show onboarding (either first launch or permission not granted)
            if !hasCompletedOnboarding {
                Logger.info("First launch or reset - showing onboarding", category: Logger.lifecycle)
            } else {
                Logger.warning("Accessibility permission not granted - showing access recovery", category: Logger.permissions)
            }

            // If permission already granted, start analysis coordinator immediately
            if hasPermission {
                analysisCoordinator = AnalysisCoordinator.shared
                Logger.info("Analysis coordinator initialized (permission already granted)", category: Logger.lifecycle)
            } else {
                Logger.debug("Setting up onPermissionGranted callback on PermissionManager.shared", category: Logger.permissions)
                permissionManager.onPermissionGranted = { [weak self] in
                    guard let self else {
                        Logger.error("onPermissionGranted callback: self (AppDelegate) is nil! Cannot initialize AnalysisCoordinator.", category: Logger.permissions)
                        return
                    }
                    handlePermissionGranted(for: setup)
                }
                if setup == .restoreAccessibility {
                    // Keep watching even if the user dismisses recovery and grants access later.
                    permissionManager.startPolling()
                }
                Logger.debug("onPermissionGranted callback is now set (callback != nil: \(permissionManager.onPermissionGranted != nil))", category: Logger.permissions)
            }

            guard showStartupWindows else { return }
            // Open onboarding window
            DispatchQueue.main.asyncAfter(deadline: .now() + TimingConstants.longDelay) { [weak self] in
                self?.openOnboardingWindow()
            }
        } else {
            // Permission granted and onboarding completed - start grammar checking immediately
            Logger.info("Starting grammar checking - enabled: \(UserPreferences.shared.isEnabled)", category: Logger.lifecycle)

            // Log paused applications (excluding .active state)
            let pausedApps = UserPreferences.shared.appPauseDurations.filter { $0.value != .active }
            let pausedAppBundleIDs = pausedApps.keys.sorted()
            Logger.info("Paused applications (\(pausedApps.count)): \(pausedAppBundleIDs)", category: Logger.lifecycle)

            analysisCoordinator = AnalysisCoordinator.shared
            Logger.info("Analysis coordinator initialized", category: Logger.lifecycle)

            guard showStartupWindows else { return }
            // Check if user wants to open settings window in foreground
            if UserPreferences.shared.openInForeground {
                Logger.info("Opening settings window in foreground (user preference)", category: Logger.ui)
                DispatchQueue.main.asyncAfter(deadline: .now() + TimingConstants.hoverDelay) { [weak self] in
                    self?.openSettingsWindow()
                }
            }

            // Check for pending milestones on startup (e.g., after system restart)
            // Delay to ensure menu bar is fully initialized
            DispatchQueue.main.asyncAfter(deadline: .now() + TimingConstants.startupMilestoneCheckDelay) { [weak self] in
                Task { @MainActor in
                    self?.checkForStartupMilestone()
                }
            }
        }
    }

    /// Check for and show any pending milestone on app startup
    @MainActor
    private func checkForStartupMilestone() {
        guard let milestone = MilestoneManager.shared.checkForMilestones() else {
            Logger.debug("No pending milestones on startup", category: Logger.ui)
            return
        }

        Logger.info("Found pending milestone on startup: \(milestone.id)", category: Logger.ui)
        menuBarController?.showMilestone(milestone)
    }

    @MainActor
    func handlePermissionGranted(for setup: StartupSetup) {
        analysisCoordinator = AnalysisCoordinator.shared
        if setup == .restoreAccessibility {
            (onboardingWindow as? AccessibilityRecoveryPanel)?.showAccessGranted(restored: true)
        }
        Logger.info("Analysis coordinator initialized after Accessibility access was granted", category: Logger.lifecycle)
    }

    @MainActor
    @objc func openAccessibilitySettingsWithGuide() {
        let permission = PermissionManager.shared
        guard UserPreferences.shared.hasCompletedOnboarding, !permission.isPermissionGranted else {
            permission.openSystemSettings()
            return
        }

        requestAccessibilityPermission()
        (onboardingWindow as? AccessibilityRecoveryPanel)?.openGuide()
    }

    @MainActor
    @objc func requestAccessibilityPermission() {
        let permission = PermissionManager.shared
        guard !permission.isPermissionGranted else { return }
        if UserPreferences.shared.hasCompletedOnboarding {
            permission.onPermissionGranted = { [weak self] in self?.handlePermissionGranted(for: .restoreAccessibility) }
            permission.startPolling()
        }
        openOnboardingWindow()
    }

    @MainActor
    @objc private func refreshWindowLanguage() {
        if let onboardingWindow, !(onboardingWindow is AccessibilityRecoveryPanel) {
            onboardingWindow.title = DisplayLanguage.formatted("Welcome to TextWarden")
        }
        tutorialWindow?.title = DisplayLanguage.formatted("TextWarden Tutorial")
        settingsWindow?.title = PreferencesWindowController.shared.windowTitle
    }

    @MainActor
    @objc func openOnboardingWindow() {
        guard let setup = StartupSetup.required(
            hasCompletedOnboarding: UserPreferences.shared.hasCompletedOnboarding,
            hasPermission: PermissionManager.shared.isPermissionGranted
        ) else { return }

        if let onboardingWindow, onboardingWindow.isVisible {
            onboardingWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        Logger.info("Creating setup window: \(setup)", category: Logger.ui)
        let window: NSWindow
        switch setup {
        case .onboarding:
            window = NSWindow(contentViewController: NSHostingController(rootView: LocalizedRoot(content: OnboardingView())))
            window.title = DisplayLanguage.formatted("Welcome to TextWarden")
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 640, height: 760))
        case .restoreAccessibility:
            window = AccessibilityRecoveryPanel()
        }
        window.center()

        // Store strong reference to prevent premature deallocation
        onboardingWindow = window

        NotificationCenter.default.addObserver(self, selector: #selector(setupWindowWillClose(_:)),
                                               name: NSWindow.willCloseNotification, object: window)

        // Temporarily switch to regular mode to show window
        NSApp.setActivationPolicy(.regular)

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        Logger.info("Onboarding window displayed", category: Logger.ui)
    }

    @MainActor
    @objc private func setupWindowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: window)
        // Let the closing animation finish before returning to menu bar mode.
        DispatchQueue.main.asyncAfter(deadline: .now() + TimingConstants.windowCleanupDelay) { [weak self, weak window] in
            guard let self, let window, onboardingWindow === window else { return }
            onboardingWindow = nil
            if settingsWindow?.isVisible != true, tutorialWindow?.isVisible != true, !SketchPadWindowController.shared.isVisible {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }

    /// Close the onboarding window and return to menu bar mode
    @objc func closeOnboardingWindow() {
        Logger.info("Closing onboarding window", category: Logger.ui)

        // Close the window (triggers willCloseNotification which cleans up the reference)
        onboardingWindow?.close()
    }

    /// Opens the existing interactive tutorial without changing onboarding completion state.
    @objc func openTutorialWindow() {
        if let tutorialWindow {
            NSApp.setActivationPolicy(.regular)
            tutorialWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let closeTutorial: () -> Void = { [weak self] in
            self?.tutorialWindow?.close()
        }
        let tutorial = GettingStartedTutorialView(
            onSkip: closeTutorial,
            onComplete: closeTutorial,
            onBackToOnboarding: nil
        )
        let window = NSWindow(contentViewController: NSHostingController(rootView: LocalizedRoot(content: tutorial)))
        window.title = DisplayLanguage.formatted("TextWarden Tutorial")
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 640, height: 760))
        window.minSize = NSSize(width: 640, height: 660)
        window.center()
        tutorialWindow = window

        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tutorialWindow = nil
                if !SketchPadWindowController.shared.isVisible, self?.settingsWindow?.isVisible != true {
                    NSApp.setActivationPolicy(.accessory)
                }
            }
        }

        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Prevent app from quitting when all windows close (menu bar app)
    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_: Notification) {
        BrowserIntegration.shared.stop()
        Logger.info("Application will terminate - cleaning up", category: Logger.lifecycle)

        // Save Sketch Pad document synchronously before termination
        SketchPadViewModel.shared.saveImmediately()

        // Stop crash recovery heartbeat for clean shutdown detection
        CrashRecoveryManager.shared.stopHeartbeat()

        // Stop resource monitoring
        ResourceMonitor.shared.stopMonitoring()

        // Flush and persist log volume statistics
        UserStatistics.shared.flushLogSample()
        UserStatistics.shared.forceLogVolumePersist()

        // Clean up AnalysisCoordinator (timers, event monitors)
        analysisCoordinator?.cleanup()

        // Clean up TypingDetector (keyboard monitor, timers)
        TypingDetector.shared.cleanup()

        Logger.info("Cleanup complete", category: Logger.lifecycle)
    }

    /// Open or bring forward the settings window
    /// Creates window manually for reliable reopening behavior
    /// Tab selection is controlled by PreferencesWindowController.shared
    @MainActor
    @objc func openSettingsWindow(selectedTab _: Int = 0) {
        Logger.debug("openSettingsWindow called - ActivationPolicy: \(NSApp.activationPolicy().rawValue)", category: Logger.ui)

        // If window exists, just show it (tab is already set by PreferencesWindowController)
        if let window = settingsWindow {
            Logger.debug("Reusing existing settings window", category: Logger.ui)

            Logger.debug("Switching to .regular mode to show settings", category: Logger.ui)

            // Temporarily switch to regular mode to show window
            NSApp.setActivationPolicy(.regular)

            Logger.debug("setActivationPolicy(.regular) completed - ActivationPolicy: \(NSApp.activationPolicy().rawValue)", category: Logger.ui)

            // Force window to front
            window.orderFrontRegardless()
            window.makeKeyAndOrderFront(nil)

            // Activate app
            NSApp.activate(ignoringOtherApps: true)

            Logger.info("Settings window shown", category: Logger.ui)
            return
        }

        Logger.debug("Creating new settings window", category: Logger.ui)

        let preferencesView = PreferencesView()
        let hostingController = NSHostingController(rootView: LocalizedRoot(content: preferencesView))

        let window = SettingsWindow(contentViewController: hostingController)
        PreferencesWindowController.shared.applyTheme(to: window)
        window.identifier = PreferencesWindowController.windowIdentifier
        window.title = PreferencesWindowController.shared.windowTitle
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.isReleasedWhenClosed = false // CRITICAL: Keep window alive when closed
        let available = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1040, height: 780)
        window.setContentSize(NSSize(width: min(1040, available.width), height: min(780, available.height)))
        window.minSize = NSSize(width: 790, height: 520)
        window.center()
        window.delegate = self
        window.level = .normal

        window.toolbarStyle = .unified

        // Store window
        settingsWindow = window

        Logger.debug("Window created, switching to regular mode", category: Logger.ui)

        // Temporarily switch to regular mode to show window
        NSApp.setActivationPolicy(.regular)

        Logger.debug("setActivationPolicy(.regular) completed - ActivationPolicy: \(NSApp.activationPolicy().rawValue)", category: Logger.ui)

        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)

        // Activate app
        NSApp.activate(ignoringOtherApps: true)

        Logger.info("Settings window displayed", category: Logger.ui)
    }
}

// MARK: - Window Delegate

extension AppDelegate: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        // When settings window closes, check if we should return to menu bar only mode
        if let window = notification.object as? NSWindow, window == settingsWindow {
            PreferencesWindowController.shared.panel = nil
            Logger.debug("Settings windowWillClose - ActivationPolicy: \(NSApp.activationPolicy().rawValue)", category: Logger.ui)

            // Only return to accessory mode if Sketch Pad is not visible
            let sketchPadVisible = SketchPadWindowController.shared.isVisible
            if !sketchPadVisible {
                NSApp.setActivationPolicy(.accessory)
                Logger.debug("setActivationPolicy(.accessory) completed - no other windows visible", category: Logger.ui)
            } else {
                Logger.debug("Sketch Pad still visible, staying in regular mode", category: Logger.ui)
            }
        }
    }

    // MARK: - Keyboard Shortcuts

    /// Setup global keyboard shortcuts using KeyboardShortcuts package
    private func setupKeyboardShortcuts() {
        // Toggle TextWarden (Option+Control+T by default)
        KeyboardShortcuts.onKeyUp(for: .toggleTextWarden) {
            Task { @MainActor in
                let preferences = UserPreferences.shared
                guard preferences.keyboardShortcutsEnabled else { return }

                Logger.debug("Keyboard shortcut: Toggle TextWarden", category: Logger.ui)

                // Toggle pause duration between active and indefinite
                if preferences.pauseDuration == .active {
                    // Disabling - hide all overlays immediately
                    preferences.setPauseDuration(.indefinite, for: .global)

                    // Hide error underlines, indicator, and popover
                    FloatingErrorIndicator.shared.hide()
                    SuggestionPopover.shared.hide()
                    AnalysisCoordinator.shared.hideAllOverlays()

                    Logger.debug("Grammar checking disabled - hid all overlays", category: Logger.ui)
                } else {
                    // Enabling - trigger re-analysis to show errors
                    preferences.resume(.global)

                    // Trigger re-analysis of current text to show errors immediately
                    AnalysisCoordinator.shared.triggerReanalysis()

                    Logger.debug("Grammar checking enabled - triggered re-analysis", category: Logger.ui)
                }
            }
        }

        // Run style check on current text (Option+Control+S by default)
        KeyboardShortcuts.onKeyUp(for: .runStyleCheck) {
            Task { @MainActor in
                let preferences = UserPreferences.shared
                guard preferences.keyboardShortcutsEnabled else { return }

                if BrowserIntegration.shared.requestTool("style") { return }
                Logger.debug("Keyboard shortcut: Run style check", category: Logger.ui)

                // Check if Sketch Pad is the key window
                if SketchPadWindowController.shared.isKeyWindow {
                    // Trigger style analysis in Sketch Pad
                    SketchPadViewModel.shared.triggerStyleAnalysis()
                } else {
                    // Trigger manual style check via AnalysisCoordinator for other apps
                    AnalysisCoordinator.shared.runManualStyleCheck()
                }
            }
        }

        // Fix all obvious errors (Option+Control+A by default - "A" for Apply All)
        // Applies all single-suggestion fixes at once
        KeyboardShortcuts.onKeyUp(for: .fixAllObvious) {
            Task { @MainActor in
                let preferences = UserPreferences.shared
                guard preferences.keyboardShortcutsEnabled else { return }

                Logger.debug("Keyboard shortcut: Fix all obvious errors", category: Logger.ui)

                let fixCount = await AnalysisCoordinator.shared.applyAllSingleSuggestionFixes()
                if fixCount > 0 {
                    Logger.info("Fixed \(fixCount) obvious error(s)", category: Logger.ui)
                }
            }
        }

        // Show grammar suggestions popover (Option+Control+G by default)
        KeyboardShortcuts.onKeyUp(for: .showGrammarSuggestions) {
            Task { @MainActor in
                let preferences = UserPreferences.shared
                guard preferences.keyboardShortcutsEnabled else { return }
                if BrowserIntegration.shared.requestTool("grammar") { return }

                // Toggle: hide if visible, show if hidden
                if SuggestionPopover.shared.isVisible {
                    Logger.debug("Keyboard shortcut: Hide grammar popover (toggle)", category: Logger.ui)
                    SuggestionPopover.shared.hide()
                } else {
                    Logger.debug("Keyboard shortcut: Show grammar suggestions", category: Logger.ui)
                    FloatingErrorIndicator.shared.showGrammarPopoverFromKeyboard()
                }
            }
        }

        // Show style suggestions popover (Option+Control+Y by default)
        KeyboardShortcuts.onKeyUp(for: .showStyleSuggestions) {
            Task { @MainActor in
                let preferences = UserPreferences.shared
                guard preferences.keyboardShortcutsEnabled else { return }
                if BrowserIntegration.shared.requestTool("style") { return }

                // Toggle: hide if visible, show if hidden
                if SuggestionPopover.shared.isVisible {
                    Logger.debug("Keyboard shortcut: Hide style popover (toggle)", category: Logger.ui)
                    SuggestionPopover.shared.hide()
                } else {
                    Logger.debug("Keyboard shortcut: Show style suggestions", category: Logger.ui)
                    FloatingErrorIndicator.shared.showStylePopoverFromKeyboard()
                }
            }
        }

        // Rewrite selection directly, independently of indicator visibility.
        KeyboardShortcuts.onKeyUp(for: .quickRewrite) {
            Task { @MainActor in
                guard UserPreferences.shared.keyboardShortcutsEnabled else { return }
                if BrowserIntegration.shared.requestTool("rewrite") { return }
                AnalysisCoordinator.shared.quickRewriteSelection()
            }
        }

        // Show AI Compose popover (Option+Control+W by default)
        KeyboardShortcuts.onKeyUp(for: .showAICompose) {
            Task { @MainActor in
                let preferences = UserPreferences.shared
                guard preferences.keyboardShortcutsEnabled else { return }
                if BrowserIntegration.shared.requestTool("compose") { return }

                // Toggle: hide if visible, show if hidden
                if TextGenerationPopover.shared.isVisible {
                    Logger.debug("Keyboard shortcut: Hide AI Compose (toggle)", category: Logger.ui)
                    TextGenerationPopover.shared.hide()
                } else {
                    Logger.debug("Keyboard shortcut: Show AI Compose", category: Logger.ui)
                    if !FloatingErrorIndicator.shared.showAIComposeFromKeyboard() {
                        AnalysisCoordinator.shared.showComposeInFocusedEditor()
                    }
                }
            }
        }

        // Show Readability popover (Option+Control+R by default)
        KeyboardShortcuts.onKeyUp(for: .showReadability) {
            Task { @MainActor in
                let preferences = UserPreferences.shared
                guard preferences.keyboardShortcutsEnabled else { return }
                if BrowserIntegration.shared.requestTool("readability") { return }

                // Toggle: hide if visible, show if hidden
                if ReadabilityPopover.shared.isVisible {
                    Logger.debug("Keyboard shortcut: Hide Readability (toggle)", category: Logger.ui)
                    ReadabilityPopover.shared.hide()
                } else {
                    Logger.debug("Keyboard shortcut: Show Readability", category: Logger.ui)
                    FloatingErrorIndicator.shared.showReadabilityFromKeyboard()
                }
            }
        }

        // Toggle Sketch Pad window (Option+Control+N by default)
        KeyboardShortcuts.onKeyUp(for: .toggleSketchPad) {
            Task { @MainActor in
                let preferences = UserPreferences.shared
                guard preferences.keyboardShortcutsEnabled else { return }

                Logger.debug("Keyboard shortcut: Toggle Sketch Pad", category: Logger.ui)
                SketchPadWindowController.shared.toggleWindow()
            }
        }

        // Accept current suggestion (Tab by default)
        KeyboardShortcuts.onKeyUp(for: .acceptSuggestion) {
            Task { @MainActor in
                let preferences = UserPreferences.shared
                guard preferences.keyboardShortcutsEnabled else { return }
                guard SuggestionPopover.keyboardTarget.isVisible else { return }

                // Handle grammar errors
                if SuggestionPopover.keyboardTarget.currentError != nil {
                    Logger.debug("Keyboard shortcut: Accept grammar suggestion", category: Logger.ui)
                    SuggestionPopover.keyboardTarget.applySuggestion(at: 0)
                    return
                }

                // Handle style suggestions
                if SuggestionPopover.keyboardTarget.currentStyleSuggestion != nil {
                    SuggestionPopover.keyboardTarget.acceptStyleSuggestion()
                    return
                }
            }
        }

        // Dismiss suggestion popover (Escape by default)
        KeyboardShortcuts.onKeyUp(for: .dismissSuggestion) {
            Task { @MainActor in
                let preferences = UserPreferences.shared
                guard preferences.keyboardShortcutsEnabled else { return }
                guard SuggestionPopover.keyboardTarget.isVisible else { return }

                Logger.debug("Keyboard shortcut: Dismiss suggestion", category: Logger.ui)

                SuggestionPopover.keyboardTarget.hide()
            }
        }

        // Navigate to previous suggestion (Option + Left arrow by default)
        KeyboardShortcuts.onKeyUp(for: .previousSuggestion) {
            Task { @MainActor in
                let preferences = UserPreferences.shared
                guard preferences.keyboardShortcutsEnabled else { return }
                guard SuggestionPopover.keyboardTarget.isVisible else { return }

                Logger.debug("Keyboard shortcut: Previous suggestion", category: Logger.ui)

                // Use unified navigation to cycle through both grammar errors and style suggestions
                SuggestionPopover.keyboardTarget.previousUnifiedItem()
            }
        }

        // Navigate to next suggestion (Option + Right arrow by default)
        KeyboardShortcuts.onKeyUp(for: .nextSuggestion) {
            Task { @MainActor in
                let preferences = UserPreferences.shared
                guard preferences.keyboardShortcutsEnabled else { return }
                guard SuggestionPopover.keyboardTarget.isVisible else { return }

                Logger.debug("Keyboard shortcut: Next suggestion", category: Logger.ui)

                // Use unified navigation to cycle through both grammar errors and style suggestions
                SuggestionPopover.keyboardTarget.nextUnifiedItem()
            }
        }

        // Quick apply shortcuts (configurable in Settings)
        for (index, name) in KeyboardShortcuts.Name.quickApplyShortcuts.enumerated() {
            KeyboardShortcuts.onKeyUp(for: name) {
                Task { @MainActor in
                    let target = SuggestionPopover.keyboardTarget
                    guard UserPreferences.shared.keyboardShortcutsEnabled, target.isVisible else { return }
                    target.applySuggestion(at: index)
                }
            }
        }
        KeyboardShortcuts.onKeyUp(for: .chooseSuggestionByNumber) {
            Task { @MainActor in
                let target = SuggestionPopover.keyboardTarget
                guard UserPreferences.shared.keyboardShortcutsEnabled, target.isVisible else { return }
                target.chooseSuggestionByNumber()
            }
        }
    }
}
