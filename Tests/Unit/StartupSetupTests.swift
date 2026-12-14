import AppKit
@testable import TextWarden
import UniformTypeIdentifiers
import XCTest

final class StartupSetupTests: XCTestCase {
    func testLocalBuildUsesAnIndependentDevelopmentIdentity() throws {
        XCTAssertEqual(Bundle.main.bundleIdentifier, "io.textwarden.TextWarden.Dev")
        XCTAssertEqual(Bundle.main.bundleURL.lastPathComponent, "TextWarden Dev.app")
        #if compiler(>=6.2)
            XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "CFBundleIconName") as? String, "textwarden_dev")
        #endif
        XCTAssertTrue(BuildInfo.isDevelopment)
        XCTAssertEqual(BuildInfo.appName, "TextWarden Dev")
        XCTAssertTrue(Logger.defaultLogDirectory.hasSuffix("/Library/Logs/TextWarden Dev"))
        let plugins = try XCTUnwrap(Bundle.main.builtInPlugInsURL)
        let safari = try XCTUnwrap(Bundle(url: plugins.appendingPathComponent("TextWardenBrowserExtension.appex")))
        XCTAssertEqual(safari.bundleIdentifier, "io.textwarden.TextWarden.Dev.BrowserExtension")
    }

    @MainActor
    func testLocalBuildDoesNotStartProductionServices() {
        let updater = UpdaterViewModel.shared
        updater.checkForUpdates()
        updater.checkForUpdatesInBackground()
        XCTAssertFalse(updater.isChecking)
        XCTAssertFalse(updater.automaticallyChecksForUpdates)
        XCTAssertFalse(BrowserIntegration.shared.isListening)
    }

    func testFirstInstallAlwaysUsesFullOnboarding() {
        for hasPermission in [false, true] {
            XCTAssertEqual(StartupSetup.required(hasCompletedOnboarding: false, hasPermission: hasPermission), .onboarding)
        }
    }

    func testExistingUsersOnlyRecoverMissingAccess() {
        XCTAssertEqual(StartupSetup.required(hasCompletedOnboarding: true, hasPermission: false), .restoreAccessibility)
        XCTAssertNil(StartupSetup.required(hasCompletedOnboarding: true, hasPermission: true))
    }

    @MainActor
    func testRecoveryDragSuppliesTheExactAppFileURL() async throws {
        let app = URL(fileURLWithPath: "/Volumes/Test Apps/TextWarden.app", isDirectory: true)
        let item = AccessibilityRecoveryGuide(appURL: app).appDragItem()
        let data: Data = try await withCheckedThrowingContinuation { continuation in
            _ = item.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, error in
                if let data { continuation.resume(returning: data) }
                else { continuation.resume(throwing: error ?? CocoaError(.fileReadUnknown)) }
            }
        }
        XCTAssertEqual(URL(dataRepresentation: data, relativeTo: nil)?.standardizedFileURL, app.standardizedFileURL)
    }

    @MainActor
    func testGuideFitsBesideSettingsAndOnNarrowDisplays() {
        let size = CGSize(width: 360, height: 300)
        let display = CGRect(x: -1600, y: 120, width: 1600, height: 900)
        for x in [-1570, -850] {
            let settings = CGRect(x: x, y: 220, width: 740, height: 710)
            let origin = AccessibilityRecoveryPanel.guideOrigin(size: size, settings: settings, visible: display)
            let guide = CGRect(origin: origin, size: size)
            XCTAssertTrue(display.contains(guide))
            XCTAssertFalse(guide.intersects(settings))
        }
        let small = CGRect(x: 0, y: 0, width: 900, height: 620)
        for settings in [small, nil] {
            let origin = AccessibilityRecoveryPanel.guideOrigin(size: size, settings: settings, visible: small)
            XCTAssertTrue(small.contains(CGRect(origin: origin, size: size)))
        }
    }

    @MainActor
    func testRequestPermissionShowsRecoveryBeforeOpeningTheGuide() throws {
        try requireDesktopWindows()
        let permission = PermissionManager.shared
        try XCTSkipIf(permission.isPermissionGranted, "Requires a test host without Accessibility access")
        let preferences = UserPreferences.shared
        let completed = preferences.hasCompletedOnboarding
        let previousCallback = permission.onPermissionGranted
        let activationPolicy = NSApp.activationPolicy()
        let delegate = AppDelegate()
        defer {
            delegate.closeOnboardingWindow()
            permission.onPermissionGranted = previousCallback
            preferences.hasCompletedOnboarding = completed
            NSApp.setActivationPolicy(activationPolicy)
        }
        preferences.hasCompletedOnboarding = true
        delegate.requestAccessibilityPermission()
        let panel = try XCTUnwrap(delegate.onboardingWindow as? AccessibilityRecoveryPanel)
        XCTAssertTrue(panel.isVisible)
        XCTAssertNotEqual(panel.level, .floating, "The guide opens after the user chooses Open System Settings")
        delegate.requestAccessibilityPermission()
        XCTAssertIdentical(delegate.onboardingWindow, panel)
    }

    @MainActor
    func testGrantConfirmsRecoveryButKeepsFirstRunOpen() async throws {
        try requireDesktopWindows()
        let delegate = AppDelegate()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 420),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        delegate.onboardingWindow = window
        defer { window.close() }

        window.orderFront(nil)
        delegate.handlePermissionGranted(for: .onboarding)
        XCTAssertTrue(window.isVisible, "First-time users must still finish their setup")
        XCTAssertNotNil(delegate.analysisCoordinator)

        let panel = AccessibilityRecoveryPanel()
        delegate.onboardingWindow = panel
        panel.orderFront(nil)
        panel.showAccessGranted()
        XCTAssertEqual(panel.title, "Access granted")
        panel.close()
        let recovery = AccessibilityRecoveryPanel()
        delegate.onboardingWindow = recovery
        recovery.orderFront(nil)
        delegate.handlePermissionGranted(for: .restoreAccessibility)
        XCTAssertEqual(recovery.title, "Access restored")
        XCTAssertTrue(recovery.isVisible)
        XCTAssertNotNil(delegate.analysisCoordinator)
        try await Task.sleep(for: .seconds(3))
        XCTAssertTrue(recovery.isVisible)
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertFalse(recovery.isVisible)
        delegate.handlePermissionGranted(for: .restoreAccessibility)
        XCTAssertFalse(recovery.isVisible)
    }

    @MainActor
    func testWindowCloseClearsSetupAndReturnsToMenuBar() async throws {
        try requireDesktopWindows()
        let preferences = UserPreferences.shared
        let completed = preferences.hasCompletedOnboarding
        let activationPolicy = NSApp.activationPolicy()
        let delegate = AppDelegate()
        defer {
            preferences.hasCompletedOnboarding = completed
            NSApp.setActivationPolicy(activationPolicy)
            delegate.onboardingWindow?.close()
        }

        preferences.hasCompletedOnboarding = false
        delegate.openOnboardingWindow()
        let window = try XCTUnwrap(delegate.onboardingWindow)
        XCTAssertTrue(window.isVisible)
        window.close()
        try await Task.sleep(for: .seconds(TimingConstants.windowCleanupDelay + 0.1))

        XCTAssertNil(delegate.onboardingWindow)
        XCTAssertEqual(NSApp.activationPolicy(), .accessory)
        XCTAssertFalse(preferences.hasCompletedOnboarding, "Dismissing setup must not mark it complete")
    }
}
