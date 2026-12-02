//
//  TextMonitorTests.swift
//  TextWarden Integration Tests
//

@testable import TextWarden
import XCTest

final class TextMonitorTests: XCTestCase {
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
