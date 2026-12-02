//
//  TextMonitorTests.swift
//  TextWarden Integration Tests
//

@testable import TextWarden
import XCTest

final class TextMonitorTests: XCTestCase {
    @MainActor
    func testTeamsRetriesBusyActivationBeforeObservingTheComposer() async {
        let monitor = TextMonitor()
        let teams = ApplicationContext(bundleIdentifier: "com.microsoft.teams2", processID: 123, applicationName: "Teams")
        let ready = expectation(description: "Begin observing after Teams responds")
        var writes: [String] = []
        monitor.enableAccessibility(for: teams) { attribute in
            writes.append(attribute)
            if writes.count == 1 { return .cannotComplete }
            return attribute == "AXManualAccessibility" ? .attributeUnsupported : .notImplemented
        } onReady: {
            ready.fulfill()
        }

        XCTAssertEqual(writes, ["AXManualAccessibility"])
        await fulfillment(of: [ready], timeout: 2)
        XCTAssertEqual(writes, ["AXManualAccessibility", "AXManualAccessibility", "AXEnhancedUserInterface"])
    }

    @MainActor
    func testTeamsContinuesObservingAfterLastBusyActivationAttempt() {
        let monitor = TextMonitor()
        let teams = ApplicationContext(bundleIdentifier: "com.microsoft.teams2", processID: 123, applicationName: "Teams")
        var ready = false
        monitor.enableAccessibility(for: teams, attempt: RetryConfig.accessibilityAPI.maxAttempts) { _ in
            .cannotComplete
        } onReady: {
            ready = true
        }
        XCTAssertTrue(ready)
    }

    @MainActor
    func testOtherAppsUseOnlyManualAccessibility() {
        let monitor = TextMonitor()
        let app = ApplicationContext(bundleIdentifier: "com.apple.mail", processID: 123, applicationName: "Mail")
        var writes: [String] = []
        var ready = false
        monitor.enableAccessibility(for: app) { attribute in
            writes.append(attribute)
            return .attributeUnsupported
        } onReady: {
            ready = true
        }
        XCTAssertEqual(writes, ["AXManualAccessibility"])
        XCTAssertTrue(ready)
    }

    func testPagesContainerFocusUsesExistingRecoveryWithoutWebEditorPreservation() {
        let quirks = AppBehaviorRegistry.shared.behavior(for: "com.apple.iWork.Pages").knownQuirks
        XCTAssertTrue(FocusedElementPolicy.shouldRefreshFromAuthoritativeFocus(
            disposition: .searchForAlternative,
            hasFocusBounceProtection: quirks.contains(.hasFocusBounceProtection)
        ))
        XCTAssertFalse(FocusedElementPolicy.shouldWaitForEditableWebFocus(
            disposition: .searchForAlternative,
            hasFocusBounceProtection: quirks.contains(.hasFocusBounceProtection),
            hasWebBasedRendering: quirks.contains(.webBasedRendering)
        ))
        XCTAssertFalse(FocusedElementPolicy.shouldRefreshFromAuthoritativeFocus(
            disposition: .stopForProtectedField,
            hasFocusBounceProtection: quirks.contains(.hasFocusBounceProtection)
        ))
    }

    func testFocusSettlingDelay_IsOptimal() {
        let settlingDelay = TimingConstants.focusSettlingDelay

        XCTAssertGreaterThanOrEqual(settlingDelay, 0.05)
        XCTAssertLessThanOrEqual(settlingDelay, 0.15)
        XCTAssertEqual(settlingDelay, 0.08)
    }

    func testProtectedFocusedFieldNeverUsesAlternativeTraversal() {
        let disposition = FocusedElementPolicy.disposition(
            isProtected: true,
            isEditable: false,
            isValidContent: false
        )

        XCTAssertEqual(disposition, .stopForProtectedField)
    }

    func testInvalidNonProtectedFocusStillUsesCompatibilityTraversal() {
        let disposition = FocusedElementPolicy.disposition(
            isProtected: false,
            isEditable: false,
            isValidContent: false
        )

        XCTAssertEqual(disposition, .searchForAlternative)
    }

    func testOnlyProtectedAppsRefreshTransientNonEditableFocusEvents() {
        XCTAssertTrue(
            FocusedElementPolicy.shouldRefreshFromAuthoritativeFocus(
                disposition: .searchForAlternative,
                hasFocusBounceProtection: true
            )
        )
        XCTAssertFalse(
            FocusedElementPolicy.shouldRefreshFromAuthoritativeFocus(
                disposition: .stopForProtectedField,
                hasFocusBounceProtection: true
            )
        )
        XCTAssertFalse(
            FocusedElementPolicy.shouldRefreshFromAuthoritativeFocus(
                disposition: .searchForAlternative,
                hasFocusBounceProtection: false
            )
        )
    }

    func testFocusProtectedWebAppsWaitForEditableFocusInsteadOfScanning() {
        XCTAssertTrue(
            FocusedElementPolicy.shouldWaitForEditableWebFocus(
                disposition: .searchForAlternative,
                hasFocusBounceProtection: true,
                hasWebBasedRendering: true
            )
        )
        XCTAssertFalse(
            FocusedElementPolicy.shouldWaitForEditableWebFocus(
                disposition: .useFocusedElement,
                hasFocusBounceProtection: true,
                hasWebBasedRendering: true
            )
        )
        XCTAssertFalse(
            FocusedElementPolicy.shouldWaitForEditableWebFocus(
                disposition: .searchForAlternative,
                hasFocusBounceProtection: false,
                hasWebBasedRendering: true
            )
        )
    }

    func testContextChangeClearsOnlyWhenAXConfirmsMismatch() {
        XCTAssertTrue(FocusedElementPolicy.shouldClearForConfirmedContextChange(matches: false))
        XCTAssertFalse(FocusedElementPolicy.shouldClearForConfirmedContextChange(matches: true))
        XCTAssertFalse(FocusedElementPolicy.shouldClearForConfirmedContextChange(matches: nil))
    }

    func testStaleWebFocusRefreshRequiresConfirmedMismatchAndUnprotectedField() {
        XCTAssertTrue(FocusedElementPolicy.shouldRefreshStaleWebFocus(isProtected: false, matches: false))
        XCTAssertFalse(FocusedElementPolicy.shouldRefreshStaleWebFocus(isProtected: false, matches: true))
        XCTAssertFalse(FocusedElementPolicy.shouldRefreshStaleWebFocus(isProtected: false, matches: nil))
        for matches: Bool? in [true, false, nil] {
            XCTAssertFalse(FocusedElementPolicy.shouldRefreshStaleWebFocus(isProtected: true, matches: matches))
        }
    }

    func testNotionRejectsTransientRootWebArea() {
        XCTAssertFalse(NotionContentParser.isEditableContentRole("AXWebArea"))
        XCTAssertTrue(NotionContentParser.isEditableContentRole("AXTextArea"))
    }
}
