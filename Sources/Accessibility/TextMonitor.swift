//
//  TextMonitor.swift
//  TextWarden
//
//  Monitors text changes in accessible applications using AX API
//

import ApplicationServices
import Combine
import Foundation

enum FocusedElementDisposition: Equatable {
    case useFocusedElement
    case searchForAlternative
    case stopForProtectedField
}

/// Keeps the protected-field boundary independent from app-specific focus workarounds.
enum FocusedElementPolicy {
    static func disposition(
        isProtected: Bool,
        isEditable: Bool,
        isValidContent: Bool
    ) -> FocusedElementDisposition {
        if isProtected {
            return .stopForProtectedField
        }
        return isEditable && isValidContent ? .useFocusedElement : .searchForAlternative
    }

    static func shouldRefreshFromAuthoritativeFocus(
        disposition: FocusedElementDisposition,
        hasFocusBounceProtection: Bool
    ) -> Bool {
        hasFocusBounceProtection && disposition == .searchForAlternative
    }

    static func shouldWaitForEditableWebFocus(
        disposition: FocusedElementDisposition,
        hasFocusBounceProtection: Bool,
        hasWebBasedRendering: Bool
    ) -> Bool {
        disposition == .searchForAlternative && hasFocusBounceProtection && hasWebBasedRendering
    }

    static func shouldClearForConfirmedContextChange(matches: Bool?) -> Bool {
        matches == false
    }

    static func shouldRefreshStaleWebFocus(isProtected: Bool, matches: Bool?) -> Bool {
        !isProtected && matches == false
    }
}

/// Monitors text changes in applications via Accessibility API
@MainActor
class TextMonitor: ObservableObject {
    // MARK: - Published State

    /// Published text changes
    @Published private(set) var currentText: String = ""

    /// Current application context
    @Published private(set) var currentContext: ApplicationContext?

    // MARK: - Private State

    /// AX observer for the current application
    private var observer: AXObserver?

    /// Current UI element being monitored
    var monitoredElement: AXUIElement? {
        didSet {
            guard E2EStateReporter.isEnabled else { return }
            guard let monitoredElement else {
                monitoredElementRole = nil
                return
            }

            var roleValue: CFTypeRef?
            let result = AXUIElementCopyAttributeValue(
                monitoredElement,
                kAXRoleAttribute as CFString,
                &roleValue
            )
            monitoredElementRole = result == .success ? roleValue as? String : nil
        }
    }

    /// Whether the current application observer is subscribed to focus changes.
    private var observesFocusChanges = false

    /// Cached only for the opt-in E2E snapshot to avoid repeated AX reads while polling.
    private(set) var monitoredElementRole: String?

    /// Most recent Accessibility notification received from the monitored application.
    private(set) var lastAccessibilityEvent: String?
    private(set) var lastAccessibilityEventAt: Date?
    private(set) var lastAccessibilityEventElementRole: String?

    /// Debounce timer for text changes
    private var debounceTimer: Timer?

    /// Element pending text extraction (used when defersTextExtraction is true)
    private var pendingExtractionElement: AXUIElement?

    /// Timer for deferred extraction (separate from regular debounce)
    private var deferredExtractionTimer: Timer?

    /// Default debounce interval in seconds
    private let defaultDebounceInterval: TimeInterval = TimingConstants.defaultDebounce

    /// Extended debounce for Chromium apps that require delayed positioning
    /// Slack and other Chromium apps need cursor manipulation for accurate positioning,
    /// which can only happen after typing stops. Longer debounce = less cursor interference.
    private let chromiumDebounceInterval: TimeInterval = TimingConstants.chromiumDebounce

    /// Get the appropriate debounce interval for the current app
    private var debounceInterval: TimeInterval {
        guard let bundleID = currentContext?.bundleIdentifier else {
            return defaultDebounceInterval
        }

        let appConfig = AppRegistry.shared.configuration(for: bundleID)

        // Slow app debounce (deferred extraction apps like Outlook)
        if appConfig.features.defersTextExtraction {
            return TimingConstants.slowAppDebounce
        }

        // Chromium debounce (typing pause apps like Slack)
        if appConfig.features.requiresTypingPause {
            return chromiumDebounceInterval
        }

        return defaultDebounceInterval
    }

    // MARK: - Callbacks

    /// Callback for text changes (after debounce)
    var onTextChange: ((String, ApplicationContext, InactiveReason?) -> Void)?

    /// Callback for immediate text changes (before debounce) - used to hide overlays immediately
    var onImmediateTextChange: ((String, ApplicationContext) -> Void)?

    /// Retry scheduler for accessibility API operations
    private let retryScheduler = RetryScheduler(config: .accessibilityAPI)

    /// Tracked work item for retry cancellation
    private var retryWorkItem: DispatchWorkItem?

    // MARK: - Focus Event Settling

    /// Work item for focus event settling (cancellable)
    /// This coalesces rapid focus changes from Chrome/Electron apps
    private var focusSettlingWorkItem: DispatchWorkItem?

    /// Element pending focus processing (stored during settling delay)
    private var pendingFocusElement: AXUIElement?

    /// Count of focus events coalesced in current settling window (for metrics)
    private var coalescedFocusCount: Int = 0

    /// Timestamp when focus settling started (for metrics)
    private var focusSettlingStartTime: CFAbsoluteTime = 0

    // MARK: - Monitoring Control

    fileprivate func recordAccessibilityEvent(_ event: String, element: AXUIElement) {
        guard E2EStateReporter.isEnabled else { return }

        lastAccessibilityEvent = event
        lastAccessibilityEventAt = Date()

        var roleValue: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(
            element,
            kAXRoleAttribute as CFString,
            &roleValue
        )
        lastAccessibilityEventElementRole = result == .success ? roleValue as? String : nil
    }

    /// Start monitoring an application
    func startMonitoring(processID: pid_t, bundleIdentifier: String, appName: String) {
        stopMonitoring()

        Logger.debug("TextMonitor: startMonitoring for \(appName) (PID: \(processID))", category: Logger.accessibility)

        let context = ApplicationContext(
            bundleIdentifier: bundleIdentifier,
            processID: processID,
            applicationName: appName
        )

        guard context.shouldCheck() else {
            Logger.debug("TextMonitor: Grammar checking disabled for \(appName)", category: Logger.accessibility)
            return
        }

        currentContext = context

        let appElement = AXUIElementCreateApplication(processID)

        // CRITICAL: Set messaging timeout on the app element to prevent freezes
        // The system-wide timeout doesn't apply to app-specific elements!
        // Without this, AX calls to slow apps (like Outlook) can block indefinitely.
        // 1.0s is the industry standard timeout - combined with deferred text extraction for slow apps.
        let timeoutResult = AXUIElementSetMessagingTimeout(appElement, 1.0)
        if timeoutResult != .success {
            Logger.warning("TextMonitor: Failed to set AX timeout for \(appName): \(timeoutResult.rawValue)", category: Logger.accessibility)
        }

        enableAccessibility(for: context) { attribute in
            AXUIElementSetAttributeValue(appElement, attribute as CFString, kCFBooleanTrue)
        } onReady: { [weak self] in
            self?.observeApplication(appElement, context: context)
        }
    }

    func enableAccessibility(
        for context: ApplicationContext,
        attempt: Int = 0,
        setAttribute: @escaping (String) -> AXError,
        onReady: @escaping () -> Void
    ) {
        let isTeams = AppConfiguration.teams.bundleIDs.contains(context.bundleIdentifier)
        var attribute = "AXManualAccessibility"
        var result = setAttribute(attribute)
        if isTeams, result == .attributeUnsupported {
            // Teams can expose its composer even when this write returns .notImplemented.
            attribute = "AXEnhancedUserInterface"
            result = setAttribute(attribute)
        }
        Logger.debug("TextMonitor: \(attribute) for \(context.applicationName) returned \(result.rawValue)", category: Logger.accessibility)

        // Teams may be frontmost before its Accessibility server can answer.
        if isTeams, result == .cannotComplete, attempt < RetryConfig.accessibilityAPI.maxAttempts {
            scheduleRetry(attempt: attempt) { [weak self] in
                self?.enableAccessibility(for: context, attempt: attempt + 1, setAttribute: setAttribute, onReady: onReady)
            }
            return
        }
        onReady()
    }

    private func observeApplication(_ appElement: AXUIElement, context: ApplicationContext) {
        let processID = context.processID
        let appName = context.applicationName
        var observerRef: AXObserver?
        let error = AXObserverCreate(processID, axObserverCallback, &observerRef)

        guard error == .success, let observer = observerRef else {
            Logger.debug("TextMonitor: Failed to create AX observer for \(appName): \(error.rawValue)", category: Logger.accessibility)
            return
        }

        self.observer = observer
        Logger.debug("TextMonitor: Created AX observer for \(appName)", category: Logger.accessibility)

        CFRunLoopAddSource(
            CFRunLoopGetCurrent(),
            AXObserverGetRunLoopSource(observer),
            .defaultMode
        )

        Logger.debug("TextMonitor: Added observer to run loop", category: Logger.accessibility)

        // Registration can fail briefly while Chromium apps finish launching. Retry it with
        // the existing focused-element attempts so a later click is not missed.
        monitorFocusedElement(in: appElement)
    }

    /// Stop monitoring
    func stopMonitoring() {
        // Cancel any pending retry attempts and focus settling
        cancelPendingRetries()
        cancelPendingFocusSettling()

        if let observer {
            CFRunLoopRemoveSource(
                CFRunLoopGetCurrent(),
                AXObserverGetRunLoopSource(observer),
                .defaultMode
            )
        }

        observer = nil
        observesFocusChanges = false
        monitoredElement = nil
        currentContext = nil
        debounceTimer?.invalidate()
        debounceTimer = nil
        deferredExtractionTimer?.invalidate()
        deferredExtractionTimer = nil
        pendingExtractionElement = nil
    }

    /// Clear current monitoring and hide overlays without fully stopping
    /// Used when focus changes to an invalid element (e.g., sent message in WebEx)
    private func clearMonitoringAndHideOverlays(reason: InactiveReason = .noEditableField) {
        // Remove observer from current element
        if let observer, let previousElement = monitoredElement {
            AXObserverRemoveNotification(observer, previousElement, kAXValueChangedNotification as CFString)
        }
        monitoredElement = nil
        currentText = ""

        // Preserve the reason so protected fields bypass temporary focus-bounce behavior.
        if let context = currentContext {
            onTextChange?("", context, reason)
            RuntimeHealthStore.shared.update(
                state: .inactive,
                reason: reason,
                context: context
            )
        }

        Logger.debug("TextMonitor: Cleared monitoring and hid overlays", category: Logger.accessibility)
    }

    /// Monitor the focused UI element
    private func monitorFocusedElement(in appElement: AXUIElement, retryAttempt: Int = 0) {
        // Performance profiling for focus monitoring
        let (profilingState, profilingStartTime) = PerformanceProfiler.shared.beginInterval(.focusMonitoring, context: "attempt:\(retryAttempt)")
        defer { PerformanceProfiler.shared.endInterval(.focusMonitoring, state: profilingState, startTime: profilingStartTime) }

        let maxAttempts = RetryConfig.accessibilityAPI.maxAttempts
        Logger.debug("TextMonitor: Getting focused element... (attempt \(retryAttempt + 1)/\(maxAttempts + 1))", category: Logger.accessibility)

        // CRITICAL: Check watchdog before AX calls
        let bundleID = currentContext?.bundleIdentifier ?? "unknown"
        registerFocusChangeNotificationIfNeeded(for: appElement)
        if AXWatchdog.shared.shouldSkipCalls(for: bundleID) {
            Logger.debug("TextMonitor: Skipping getFocusedElement - watchdog active for \(bundleID)", category: Logger.accessibility)
            return
        }

        guard let focusedCall = AXClient.perform(
            bundleID: bundleID,
            attribute: "AXFocusedUIElement",
            operation: {
                var focusedElement: CFTypeRef?
                let error = AXUIElementCopyAttributeValue(
                    appElement,
                    kAXFocusedUIElementAttribute as CFString,
                    &focusedElement
                )
                return (error: error, element: focusedElement)
            }
        ) else {
            recordRecoveryStateIfNeeded()
            return
        }
        let error = focusedCall.value.error
        let focusedElement = focusedCall.value.element

        guard error == .success, let element = focusedElement else {
            // Retry if we haven't reached max attempts AND watchdog isn't active
            if retryAttempt < maxAttempts, !AXWatchdog.shared.shouldSkipCalls(for: bundleID) {
                scheduleRetry(attempt: retryAttempt) { [weak self] in
                    self?.monitorFocusedElement(in: appElement, retryAttempt: retryAttempt + 1)
                }
                Logger.debug("TextMonitor: Failed to get focused element (\(error.rawValue)), will retry...", category: Logger.accessibility)
            } else {
                Logger.debug("TextMonitor: Failed to get focused element after \(maxAttempts + 1) attempts: \(error.rawValue)", category: Logger.accessibility)
            }
            return
        }

        Logger.debug("TextMonitor: Got focused element, checking if editable...", category: Logger.accessibility)

        // CFGetTypeID check ensures this is an AXUIElement before casting
        guard CFGetTypeID(element) == AXUIElementGetTypeID() else {
            Logger.warning("TextMonitor: Focused element is not AXUIElement type", category: Logger.accessibility)
            return
        }
        // Safe: type verified by CFGetTypeID check above
        let axElement = unsafeBitCast(element, to: AXUIElement.self)

        // A protected focused field is a hard privacy boundary. Never reuse the generic
        // focus-recovery search here because it can select another editable field in the same
        // authentication window.
        let isProtected = isProtectedTextElement(axElement)
        // Word can focus the page container before its text area exists. Keep the
        // search inside that container and re-read focus on each bounded retry.
        if !isProtected, bundleID == "com.microsoft.Word", WordContentParser.isPageContainer(axElement),
           !WordContentParser.isDocumentElement(axElement)
        {
            if let page = WordContentParser.documentPage(in: axElement) {
                monitorElement(page, retryAttempt: retryAttempt)
            } else {
                clearMonitoringAndHideOverlays()
                if retryAttempt < maxAttempts, let context = currentContext {
                    scheduleRetry(attempt: retryAttempt) { [weak self] in
                        guard let self, currentContext == context else { return }
                        monitorFocusedElement(in: appElement, retryAttempt: retryAttempt + 1)
                    }
                }
            }
            return
        }
        if !isProtected, bundleID == MuseContentParser.hostBundleID {
            guard let editor = MuseContentParser.focusedEditor(from: axElement) else {
                clearMonitoringAndHideOverlays()
                return
            }
            monitorElement(editor, retryAttempt: retryAttempt)
            return
        }
        let isEditable = isProtected ? false : isEditableElement(axElement)
        let isValidContent = if isEditable, let bundleID = currentContext?.bundleIdentifier {
            isValidContentElement(axElement, bundleID: bundleID)
        } else {
            isEditable
        }

        let disposition = FocusedElementPolicy.disposition(
            isProtected: isProtected,
            isEditable: isEditable,
            isValidContent: isValidContent
        )

        if disposition == .stopForProtectedField {
            Logger.info("TextMonitor: Ignoring protected focused field", category: Logger.accessibility)
            clearMonitoringAndHideOverlays(reason: .secureField)
            return
        }

        if isReadOnlyBrowserElement(axElement) {
            clearMonitoringAndHideOverlays()
            return
        }

        let behavior = AppBehaviorRegistry.shared.behavior(for: bundleID)
        if FocusedElementPolicy.shouldWaitForEditableWebFocus(
            disposition: disposition,
            hasFocusBounceProtection: behavior.knownQuirks.contains(.hasFocusBounceProtection),
            hasWebBasedRendering: behavior.knownQuirks.contains(.webBasedRendering)
        ) {
            Logger.debug("TextMonitor: Waiting for editable web focus instead of scanning the full window", category: Logger.accessibility)
            clearMonitoringAndHideOverlays()
            return
        }

        // Codex exposes the prompt directly. A window search on Plan or transcript focus
        // would traverse unrelated content looking for an inactive composer.
        if disposition == .searchForAlternative, AppRegistry.shared.configuration(for: bundleID).parserType == .codex {
            clearMonitoringAndHideOverlays()
            return
        }

        // A window search can select an inspector, inactive header, cell, or slide instead.
        if behavior.knownQuirks.contains(.requiresDocumentLayoutAncestor), disposition == .searchForAlternative {
            clearMonitoringAndHideOverlays()
            if retryAttempt < maxAttempts {
                scheduleRetry(attempt: retryAttempt) { [weak self] in
                    self?.monitorFocusedElement(in: appElement, retryAttempt: retryAttempt + 1)
                }
            }
            Logger.debug("TextMonitor: Waiting for iWork document focus", category: Logger.accessibility)
            return
        }

        // CRITICAL FIX: AXFocusedUIElement might return the wrong element (e.g., sidebar in Slack)
        // If the focused element is not editable, search for editable text fields
        let needsAlternativeElement = disposition == .searchForAlternative

        if needsAlternativeElement {
            if bundleID == MimestreamContentParser.hostBundleID {
                // WebKit reports a group on focus changes. Search that subtree only, since
                // searching the window can rediscover an inactive subject or message body.
                var role: CFTypeRef?
                AXUIElementCopyAttributeValue(axElement, kAXRoleAttribute as CFString, &role)
                if ["AXGroup", "AXScrollArea", "AXWebArea"].contains(role as? String ?? ""),
                   let editor = findEditableChild(in: axElement)
                {
                    monitorElement(editor, retryAttempt: retryAttempt)
                } else {
                    clearMonitoringAndHideOverlays()
                }
                return
            }

            Logger.debug("TextMonitor: Focused element is not suitable, searching for content field...", category: Logger.accessibility)

            // Strategy 1: Search children of focused element
            if let editableChild = findEditableChild(in: axElement) {
                Logger.debug("TextMonitor: Found editable child in focused element!", category: Logger.accessibility)
                monitorElement(editableChild, retryAttempt: retryAttempt)
                return
            }

            // Strategy 2: Search from main window down
            Logger.debug("TextMonitor: No children found, searching from main window...", category: Logger.accessibility)

            if let editableInWindow = findEditableInMainWindow(appElement) {
                Logger.debug("TextMonitor: Found editable field in main window!", category: Logger.accessibility)
                monitorElement(editableInWindow, retryAttempt: retryAttempt)
                return
            }

            // Strategy 3 (Word-specific): Use parser to find document element
            if let bundleID = currentContext?.bundleIdentifier, bundleID == "com.microsoft.Word" {
                if let documentElement = WordContentParser.findDocumentElement(from: axElement) {
                    Logger.debug("TextMonitor: Found Word document element via parser!", category: Logger.accessibility)
                    monitorElement(documentElement, retryAttempt: retryAttempt)
                    return
                }
            }

            // Strategy 4 (Outlook-specific): Use parser to find compose element
            if let bundleID = currentContext?.bundleIdentifier, bundleID == "com.microsoft.Outlook" {
                if let composeElement = OutlookContentParser.findComposeElement(from: axElement) {
                    Logger.debug("TextMonitor: Found Outlook compose element via parser!", category: Logger.accessibility)
                    monitorElement(composeElement, retryAttempt: retryAttempt)
                    return
                }
            }

            // Note: PowerPoint Notes section uses standard AXTextArea and is found by normal monitoring
            // Slide text boxes are not accessible via macOS Accessibility API

            // For apps with explicit content filters (WebEx, Outlook, etc.), don't monitor
            // invalid elements - clear overlays and return instead
            if let bundleID = currentContext?.bundleIdentifier,
               !isValidContentElement(axElement, bundleID: bundleID)
            {
                Logger.debug("TextMonitor: Invalid element for \(bundleID) - clearing and not monitoring", category: Logger.accessibility)
                clearMonitoringAndHideOverlays()
                return
            }

            Logger.debug("TextMonitor: No suitable field found, will monitor focused element anyway", category: Logger.accessibility)
        }

        monitorElement(axElement, retryAttempt: retryAttempt)
    }

    private func registerFocusChangeNotificationIfNeeded(for appElement: AXUIElement) {
        guard !observesFocusChanges, let observer else { return }

        let result = AXObserverAddNotification(
            observer,
            appElement,
            kAXFocusedUIElementChangedNotification as CFString,
            Unmanaged.passUnretained(self).toOpaque()
        )
        observesFocusChanges = result == .success || result == .notificationAlreadyRegistered
        Logger.debug("TextMonitor: Added focus change notification (result: \(result.rawValue))", category: Logger.accessibility)
    }

    /// Schedule a retry using RetryScheduler configuration
    private func scheduleRetry(attempt: Int, action: @escaping () -> Void) {
        // Cancel any existing retry (both the scheduler and our tracked work item)
        retryScheduler.cancel()
        retryWorkItem?.cancel()
        retryWorkItem = nil

        // Calculate delay using RetryConfig
        let config = RetryConfig.accessibilityAPI
        let delay = config.delay(for: attempt)

        Logger.debug("TextMonitor: Scheduling retry \(attempt + 1) in \(String(format: "%.3f", delay))s", category: Logger.accessibility)

        // Create and track a cancellable work item
        let workItem = DispatchWorkItem(block: action)
        retryWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    /// Cancel any pending retries
    private func cancelPendingRetries() {
        retryScheduler.cancel()
        retryWorkItem?.cancel()
        retryWorkItem = nil
    }

    // MARK: - Focus Event Settling

    /// Schedule focus handling with settling delay to coalesce rapid focus changes
    ///
    /// Chrome/Electron apps fire multiple focus events per second (up to 8+ in bursts).
    /// This method coalesces them by waiting for focus to "settle" before processing.
    /// The settling delay (80ms) is short enough to be imperceptible to users.
    ///
    /// - Parameter element: The AXUIElement that received focus
    fileprivate func scheduleFocusHandling(_ element: AXUIElement) {
        // Cancel any pending focus handling
        if focusSettlingWorkItem != nil {
            focusSettlingWorkItem?.cancel()
            coalescedFocusCount += 1
            Logger.trace("TextMonitor: Focus event coalesced (count: \(coalescedFocusCount))", category: Logger.accessibility)
        } else {
            // First focus event in this settling window
            coalescedFocusCount = 1
            focusSettlingStartTime = CFAbsoluteTimeGetCurrent()
        }

        // Store the element for processing
        pendingFocusElement = element

        // Schedule processing after settling delay
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            processPendingFocus()
        }
        focusSettlingWorkItem = workItem
        DispatchQueue.main.asyncAfter(
            deadline: .now() + TimingConstants.focusSettlingDelay,
            execute: workItem
        )
    }

    /// Process the pending focus element after settling delay
    private func processPendingFocus() {
        guard let element = pendingFocusElement else {
            Logger.debug("TextMonitor: processPendingFocus called but no pending element", category: Logger.accessibility)
            return
        }

        // Record metrics if focus events were coalesced
        if coalescedFocusCount > 1 {
            let settlingDuration = (CFAbsoluteTimeGetCurrent() - focusSettlingStartTime) * 1000
            PerformanceProfiler.shared.measure(.focusCoalescing, context: "coalesced:\(coalescedFocusCount)") {
                // Record the settling as a profiled operation
                // The "count" in context shows how many events were coalesced
            }
            Logger.debug("TextMonitor: Focus settled after \(coalescedFocusCount) events (\(String(format: "%.1f", settlingDuration))ms)", category: Logger.accessibility)
        }

        // Clear pending state
        pendingFocusElement = nil
        focusSettlingWorkItem = nil
        coalescedFocusCount = 0

        // Some apps report a transient child or container in the focus notification even
        // though AXFocusedUIElement has already settled on the actual editor. Re-read the
        // authoritative focus only for apps that declare this behavior.
        let bundleID = currentContext?.bundleIdentifier ?? "unknown"
        let isProtected = isProtectedTextElement(element)
        if !isProtected,
           [MuseContentParser.hostBundleID, MimestreamContentParser.hostBundleID].contains(bundleID)
           || (bundleID == "com.microsoft.Word" && WordContentParser.isPageContainer(element)),
           let context = currentContext
        {
            monitorFocusedElement(in: AXUIElementCreateApplication(context.processID))
            return
        }
        let isEditable = isProtected ? false : isEditableElement(element)
        let isValidContent = if isEditable {
            isValidContentElement(element, bundleID: bundleID)
        } else {
            false
        }
        let disposition = FocusedElementPolicy.disposition(
            isProtected: isProtected,
            isEditable: isEditable,
            isValidContent: isValidContent
        )
        let behavior = AppBehaviorRegistry.shared.behavior(for: bundleID)

        // Gecko can report the read-only page container after focusing a rich editor.
        // Resolve stale notifications before applying the read-only guard to their target.
        if behavior.knownQuirks.contains(.webBasedRendering),
           let context = currentContext,
           FocusedElementPolicy.shouldRefreshStaleWebFocus(
               isProtected: isProtected,
               matches: AccessibilityBridge.isFocusedElement(element, in: context)
           )
        {
            Logger.debug("TextMonitor: Focus notification is stale - refreshing authoritative focus", category: Logger.accessibility)
            monitorFocusedElement(in: AXUIElementCreateApplication(context.processID))
            return
        }

        if isReadOnlyBrowserElement(element) {
            clearMonitoringAndHideOverlays()
            return
        }

        if let existingElement = monitoredElement,
           behavior.knownQuirks.contains(.webBasedRendering),
           FocusedElementPolicy.shouldClearForConfirmedContextChange(
               matches: AccessibilityBridge.isElement(existingElement, inSameWebAreaAs: element)
           )
        {
            Logger.debug("TextMonitor: Focus moved to another web document - clearing previous editor", category: Logger.accessibility)
            clearMonitoringAndHideOverlays()
        }

        if FocusedElementPolicy.shouldRefreshFromAuthoritativeFocus(
            disposition: disposition,
            hasFocusBounceProtection: behavior.knownQuirks.contains(.hasFocusBounceProtection)
        ) {
            if behavior.knownQuirks.contains(.requiresDocumentLayoutAncestor), let context = currentContext {
                monitorFocusedElement(in: AXUIElementCreateApplication(context.processID))
                return
            }

            if let existingElement = monitoredElement,
               let refreshedElement = findNewEditableElement(replacing: existingElement)
            {
                Logger.debug("TextMonitor: Recovered editor after transient focus event", category: Logger.accessibility)
                monitorElement(refreshedElement)
                return
            }

            if let existingElement = monitoredElement,
               isEditableElement(existingElement),
               isValidContentElement(existingElement, bundleID: bundleID),
               hasValidAccessibleFrame(existingElement),
               let context = currentContext,
               !FocusedElementPolicy.shouldClearForConfirmedContextChange(
                   matches: AccessibilityBridge.isFocusedElement(existingElement, in: context)
               )
            {
                Logger.debug("TextMonitor: Preserving valid editor after transient focus event", category: Logger.accessibility)
                return
            }

            if monitoredElement == nil, let context = currentContext {
                Logger.debug("TextMonitor: Refreshing authoritative focus after transient focus event", category: Logger.accessibility)
                monitorFocusedElement(in: AXUIElementCreateApplication(context.processID))
                return
            }
        }

        monitorElement(element)
    }

    /// Cancel any pending focus settling
    private func cancelPendingFocusSettling() {
        if focusSettlingWorkItem != nil {
            focusSettlingWorkItem?.cancel()
            focusSettlingWorkItem = nil
            pendingFocusElement = nil
            if coalescedFocusCount > 0 {
                Logger.trace("TextMonitor: Cancelled pending focus settling (\(coalescedFocusCount) events)", category: Logger.accessibility)
            }
            coalescedFocusCount = 0
        }
    }

    // MARK: - Element Monitoring

    /// Monitor a specific UI element for text changes
    fileprivate func monitorElement(_ element: AXUIElement, retryAttempt: Int = 0) {
        let maxAttempts = RetryConfig.accessibilityAPI.maxAttempts
        // Log first attempt at debug level, retries at trace to reduce noise
        if retryAttempt == 0 {
            Logger.debug("TextMonitor: monitorElement called (attempt 1/\(maxAttempts + 1))", category: Logger.accessibility)
        } else {
            Logger.trace("TextMonitor: monitorElement retry (attempt \(retryAttempt + 1)/\(maxAttempts + 1))", category: Logger.accessibility)
        }

        // CRITICAL: Check watchdog before any AX calls
        let bundleID = currentContext?.bundleIdentifier ?? "unknown"
        if AXWatchdog.shared.shouldSkipCalls(for: bundleID) {
            Logger.debug("TextMonitor: monitorElement skipping - watchdog active for \(bundleID)", category: Logger.accessibility)
            recordRecoveryStateIfNeeded()
            return
        }

        // Set timeout on the element to ensure all subsequent calls are protected
        AXUIElementSetMessagingTimeout(element, 1.0)

        guard let observer else {
            Logger.debug("TextMonitor: No observer available", category: Logger.accessibility)
            return
        }

        // Password and protected fields are never inspected. Do this before parser selection or
        // text extraction so the privacy boundary does not depend on an app-specific parser.
        if isProtectedTextElement(element) {
            Logger.info("TextMonitor: Ignoring protected text field", category: Logger.accessibility)
            clearMonitoringAndHideOverlays(reason: .secureField)
            return
        }

        if isReadOnlyBrowserElement(element) {
            clearMonitoringAndHideOverlays()
            return
        }

        if let context = currentContext,
           let existingElement = monitoredElement,
           FocusedElementPolicy.shouldClearForConfirmedContextChange(
               matches: AccessibilityBridge.isElement(
                   existingElement,
                   inFocusedWindowOf: context
               )
           )
        {
            Logger.debug("TextMonitor: Focus moved to another window - clearing previous editor", category: Logger.accessibility)
            clearMonitoringAndHideOverlays()
        }

        if let existingElement = monitoredElement,
           let bundleID = currentContext?.bundleIdentifier,
           AppBehaviorRegistry.shared.behavior(for: bundleID).knownQuirks.contains(.webBasedRendering),
           FocusedElementPolicy.shouldClearForConfirmedContextChange(
               matches: AccessibilityBridge.isElement(existingElement, inSameWebAreaAs: element)
           )
        {
            Logger.debug("TextMonitor: Focus moved to another web document - clearing previous editor", category: Logger.accessibility)
            clearMonitoringAndHideOverlays()
        }

        // For browsers, skip UI elements like search fields, URL bars, find-in-page
        // These are not meaningful for grammar checking - we want actual web content
        if let bundleID = currentContext?.bundleIdentifier,
           AppRegistry.shared.configuration(for: bundleID).parserType == .browser
        {
            if BrowserContentParser.isBrowserUIElement(element) {
                Logger.debug("TextMonitor: Skipping browser UI element (not web content)", category: Logger.accessibility)
                clearMonitoringAndHideOverlays()
                return
            }
        }

        // For Apple Mail, skip non-composition elements (sidebar folders, message list, search)
        // Only check text in actual email composition areas (new mail, reply, forward)
        // Mail's WebKit fires focus events for parent AXGroup elements even while editing,
        // so preserve the monitored element if it's already a valid composition area.
        if let bundleID = currentContext?.bundleIdentifier,
           AppRegistry.shared.configuration(for: bundleID).parserType == .mail
        {
            if !MailContentParser.isMailCompositionElement(element) {
                // If we already have a valid composition element monitored, preserve it
                // and just ignore this non-composition focus event.
                // IMPORTANT: Don't re-run isMailCompositionElement on the existing element because
                // checks like AXEditableAncestor and isSettable are focus-dependent and may fail
                // when focus has temporarily moved to a toolbar or other element.
                // Instead, just verify the existing element is still a valid text element with content.
                if let existingElement = monitoredElement,
                   isStillValidMailCompositionElement(existingElement)
                {
                    Logger.trace("TextMonitor: Ignoring non-composition Mail focus event - preserving existing composition element", category: Logger.accessibility)
                    return
                }

                Logger.debug("TextMonitor: Skipping non-composition Mail element (sidebar/list/search)", category: Logger.accessibility)
                // Clear any existing monitoring and notify to hide overlays
                if let previousElement = monitoredElement {
                    AXObserverRemoveNotification(observer, previousElement, kAXValueChangedNotification as CFString)
                }
                monitoredElement = nil
                currentText = ""
                // Notify that we've stopped monitoring (this will trigger overlay hiding)
                if let context = currentContext {
                    onTextChange?("", context, nil)
                }
                return
            }
        }

        // For Outlook, clicking in the compose body may focus on AXStaticText instead of the editable area.
        // Search for the actual compose element when this happens.
        if let bundleID = currentContext?.bundleIdentifier,
           bundleID == "com.microsoft.Outlook"
        {
            var newRoleRef: CFTypeRef?
            AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &newRoleRef)
            let newRole = newRoleRef as? String ?? ""

            // If focus went to static text or other non-editable element, search for compose body
            if newRole == kAXStaticTextRole as String || newRole == "AXGroup" || newRole == "AXScrollArea" {
                Logger.debug("TextMonitor: Outlook focus on \(newRole) - searching for compose element...", category: Logger.accessibility)

                if let composeElement = OutlookContentParser.findComposeElement(from: element) {
                    Logger.debug("TextMonitor: Found Outlook compose element, monitoring it instead", category: Logger.accessibility)
                    // Recursively call monitorElement with the found compose element
                    monitorElement(composeElement, retryAttempt: retryAttempt)
                    return
                }

                // If we already have a valid compose element monitored, preserve it
                if let existingElement = monitoredElement {
                    var existingRoleRef: CFTypeRef?
                    AXUIElementCopyAttributeValue(existingElement, kAXRoleAttribute as CFString, &existingRoleRef)
                    let existingRole = existingRoleRef as? String ?? ""

                    if existingRole == kAXTextAreaRole as String || existingRole == kAXTextFieldRole as String {
                        Logger.debug("TextMonitor: Outlook - preserving existing compose element monitoring", category: Logger.accessibility)
                        return
                    }
                }
            }
        }

        if AppBehaviorRegistry.shared.hasQuirk(.requiresDocumentLayoutAncestor, for: bundleID),
           !isValidContentElement(element, bundleID: bundleID)
        {
            Logger.debug("TextMonitor: Ignoring iWork inspector or container focus", category: Logger.accessibility)
            clearMonitoringAndHideOverlays()
            return
        }

        // App-specific element filtering via ContentParser
        // Apps like WebEx need to filter out non-compose elements (sent messages, etc.)
        if let bundleID = currentContext?.bundleIdentifier {
            let parser = ContentParserFactory.shared.parser(for: bundleID)
            if !parser.shouldMonitorElement(element) {
                Logger.debug("TextMonitor: Parser rejected element for \(bundleID) - clearing monitoring", category: Logger.accessibility)
                clearMonitoringAndHideOverlays()
                return
            }
        }

        // CRITICAL: Only monitor editable text fields, not read-only content
        // This prevents checking terminal output, chat history, etc.
        guard isEditableElement(element) else {
            // Retry if we haven't reached max attempts and this isn't explicitly a read-only role
            var role: CFTypeRef?
            AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
            let roleString = role as? String ?? "Unknown"

            // For web-based apps (Slack, Notion, etc.), AXWindow focus events are spurious -
            // they fire briefly when clicking in the compose field before focus settles.
            // Preserve existing editable element monitoring instead of clearing,
            // but only if the element still has a valid accessible frame.
            // HOWEVER: Check if there's a NEW editable element (e.g., Edit modal in Slack)
            // that should take over monitoring.
            if roleString == "AXWindow",
               let bundleID = currentContext?.bundleIdentifier,
               AppBehaviorRegistry.shared.behavior(for: bundleID).knownQuirks.contains(.webBasedRendering),
               let existingElement = monitoredElement,
               isEditableElement(existingElement),
               hasValidAccessibleFrame(existingElement)
            {
                // Check if there's a new editable element that should take over
                if let newElement = findNewEditableElement(replacing: existingElement) {
                    Logger.debug("TextMonitor: Found new editable element during AXWindow focus - switching to it", category: Logger.accessibility)
                    monitorElement(newElement, retryAttempt: 0)
                    return
                }
                Logger.debug("TextMonitor: Ignoring AXWindow focus in web-based app - preserving existing editable element", category: Logger.accessibility)
                return
            }

            // Roles that are definitively non-editable - don't retry, clear monitoring immediately
            // This ensures overlays hide promptly when focus moves to navigation elements
            // Based on observed data: AXImage, AXButton, AXLink etc. never become text-editable
            // Note: AXGroup is intentionally NOT included - in web apps it may contain/become editable
            let readOnlyRoles: Set<String> = [
                // Container/structural roles
                kAXStaticTextRole as String, // Static labels
                "AXScrollArea", // Scroll containers
                "AXLayoutArea", // Layout containers
                "AXTable", // Tables (e.g., WebEx conversation list)
                "AXWindow", // Window itself
                "AXList", // List views
                "AXOutline", // Tree/outline views (e.g., sidebar navigation)
                "AXRow", // Table rows
                "AXCell", // Table cells
                "AXToolbar", // Toolbars
                "AXMenu", // Menus
                "AXMenuBar", // Menu bars

                // Interactive but non-text-editable roles
                "AXImage", // Images are never text-editable
                kAXButtonRole as String, // Buttons (AXButton)
                "AXLink", // Hyperlinks
                kAXCheckBoxRole as String, // Checkboxes (AXCheckBox)
                kAXRadioButtonRole as String, // Radio buttons (AXRadioButton)
                kAXMenuItemRole as String, // Menu items (AXMenuItem)
                kAXPopUpButtonRole as String, // Dropdown buttons (AXPopUpButton)
                "AXSlider", // Sliders
                "AXProgressIndicator", // Progress bars
                "AXSplitter", // Splitters
                "AXDisclosureTriangle", // Expand/collapse triangles
            ]

            // Only retry if it's not explicitly a read-only role (e.g., AXGroup might become editable)
            if retryAttempt < maxAttempts, !readOnlyRoles.contains(roleString) {
                scheduleRetry(attempt: retryAttempt) { [weak self] in
                    self?.monitorElement(element, retryAttempt: retryAttempt + 1)
                }
                Logger.debug("TextMonitor: Element not editable yet (role: \(roleString)), will retry...", category: Logger.accessibility)
            } else {
                // For web-based apps (Notion, Slack, Teams, etc.), preserve existing editable element
                // when focus moves to non-editable elements like sidebars or navigation.
                // This prevents the issue where hovering over or clicking sidebar elements
                // fires focus notifications that would otherwise hide overlays.
                // Only preserve if the element still has a valid accessible frame (not hidden/destroyed).
                // HOWEVER: Check if there's a NEW editable element (e.g., Edit modal in Slack)
                // that should take over monitoring.
                if let bundleID = currentContext?.bundleIdentifier,
                   AppBehaviorRegistry.shared.behavior(for: bundleID).knownQuirks.contains(.webBasedRendering),
                   let existingElement = monitoredElement,
                   isEditableElement(existingElement),
                   hasValidAccessibleFrame(existingElement)
                {
                    // Check if there's a new editable element that should take over
                    if let newElement = findNewEditableElement(replacing: existingElement) {
                        Logger.debug("TextMonitor: Found new editable element during \(roleString) focus - switching to it", category: Logger.accessibility)
                        monitorElement(newElement, retryAttempt: 0)
                        return
                    }
                    Logger.debug("TextMonitor: Ignoring \(roleString) focus in web-based app - preserving existing editable element", category: Logger.accessibility)
                    return
                }

                Logger.debug("TextMonitor: Skipping non-editable element (role: \(roleString)) - clearing monitoring", category: Logger.accessibility)
                // Clear monitoring and notify to hide overlays - focus moved to non-editable element
                if let previousElement = monitoredElement {
                    AXObserverRemoveNotification(observer, previousElement, kAXValueChangedNotification as CFString)
                }
                monitoredElement = nil
                currentText = ""
                // Notify that we've stopped monitoring (this will trigger overlay hiding)
                if let context = currentContext {
                    onTextChange?("", context, nil)
                }
            }
            return
        }

        // Cancel any pending retries since we found an editable element
        cancelPendingRetries()

        if let previousElement = monitoredElement {
            AXObserverRemoveNotification(
                observer,
                previousElement,
                kAXValueChangedNotification as CFString
            )
            Logger.debug("TextMonitor: Removed previous element monitoring", category: Logger.accessibility)
        }

        monitoredElement = element
        Logger.debug("TextMonitor: Now monitoring editable text field", category: Logger.accessibility)

        let contextPtr = Unmanaged.passUnretained(self).toOpaque()
        let result = AXObserverAddNotification(
            observer,
            element,
            kAXValueChangedNotification as CFString,
            contextPtr
        )

        Logger.debug("TextMonitor: Added value changed notification (result: \(result.rawValue))", category: Logger.accessibility)

        if result == .success {
            Logger.debug("TextMonitor: Extracting initial text...", category: Logger.accessibility)
            // Extract initial text
            extractText(from: element)

            // Trigger profiling for unknown apps (does nothing if app has explicit config)
            if let bundleID = currentContext?.bundleIdentifier {
                StrategyRecommendationEngine.shared.onTextMonitoringStarted(
                    element: element,
                    bundleID: bundleID
                )
            }
        } else {
            Logger.debug("TextMonitor: Failed to add value changed notification: \(result.rawValue)", category: Logger.accessibility)
        }
    }

    // MARK: - Text Extraction

    /// Extract text from UI element
    func extractText(from element: AXUIElement) {
        // Performance profiling for text extraction
        let bundleID = currentContext?.bundleIdentifier ?? "unknown"
        let (profilingState, profilingStartTime) = PerformanceProfiler.shared.beginInterval(.textExtraction, context: bundleID)
        defer { PerformanceProfiler.shared.endInterval(.textExtraction, state: profilingState, startTime: profilingStartTime) }

        Logger.trace("TextMonitor: extractText called", category: Logger.accessibility)

        // CRITICAL: Check watchdog at the START before any AX calls
        if AXWatchdog.shared.shouldSkipCalls(for: bundleID) {
            Logger.debug("TextMonitor: extractText skipping - watchdog active for \(bundleID)", category: Logger.accessibility)
            recordRecoveryStateIfNeeded()
            return
        }

        var extractedText: String?
        var alreadyPreprocessed = false

        // First, try app-specific extraction via ContentParser
        // This allows apps like Apple Mail to use custom extraction logic
        // NOTE: Parser's extractText internally makes AX calls - timeout is already set on element
        if let bundleID = currentContext?.bundleIdentifier {
            let parser = ContentParserFactory.shared.parser(for: bundleID)
            guard let parserCall = AXClient.perform(
                bundleID: bundleID,
                attribute: "parser.extractText",
                operation: {
                    (
                        text: parser.extractText(from: element),
                        alreadyPreprocessed: parser.extractTextReturnsPreprocessed
                    )
                }
            ) else {
                recordRecoveryStateIfNeeded()
                return
            }

            // Check if watchdog triggered during parser extraction
            if AXWatchdog.shared.shouldSkipCalls(for: bundleID) {
                Logger.debug("TextMonitor: Aborting - watchdog triggered during parser extraction", category: Logger.accessibility)
                return
            }

            if let text = parserCall.value.text {
                // Check if this parser returns already-preprocessed text
                alreadyPreprocessed = parserCall.value.alreadyPreprocessed
                Logger.debug("TextMonitor: Got text from parser (\(text.count) chars, preprocessed=\(alreadyPreprocessed))", category: Logger.accessibility)
                extractedText = text
            }
        }

        // Fall back to standard AXValue extraction
        if extractedText == nil {
            guard let valueCall = AXClient.perform(
                bundleID: bundleID,
                attribute: "AXValue",
                operation: {
                    var value: CFTypeRef?
                    let error = AXUIElementCopyAttributeValue(
                        element,
                        kAXValueAttribute as CFString,
                        &value
                    )
                    return (error: error, value: value)
                }
            ) else {
                recordRecoveryStateIfNeeded()
                return
            }
            let valueError = valueCall.value.error
            let value = valueCall.value.value

            // Check if watchdog triggered
            if AXWatchdog.shared.shouldSkipCalls(for: bundleID) {
                Logger.debug("TextMonitor: Aborting - watchdog triggered during AXValue extraction", category: Logger.accessibility)
                return
            }

            if valueError == .success, let textValue = value as? String, !textValue.isEmpty {
                Logger.debug("TextMonitor: Got AXValue text (\(textValue.count) chars)", category: Logger.accessibility)
                extractedText = textValue
            } else {
                Logger.debug("TextMonitor: AXValue empty or failed (error: \(valueError.rawValue)), trying AXSelectedText", category: Logger.accessibility)
                // Fallback: try AXSelectedText
                guard let selectedCall = AXClient.perform(
                    bundleID: bundleID,
                    attribute: "AXSelectedText",
                    operation: {
                        var selectedText: CFTypeRef?
                        let error = AXUIElementCopyAttributeValue(
                            element,
                            kAXSelectedTextAttribute as CFString,
                            &selectedText
                        )
                        return (error: error, text: selectedText)
                    }
                ) else {
                    recordRecoveryStateIfNeeded()
                    return
                }
                let selectedError = selectedCall.value.error
                let selectedText = selectedCall.value.text

                if selectedError == .success, let selected = selectedText as? String {
                    Logger.debug("TextMonitor: Got AXSelectedText (\(selected.count) chars)", category: Logger.accessibility)
                    extractedText = selected
                } else {
                    Logger.debug("TextMonitor: Failed to get AXSelectedText (error: \(selectedError.rawValue))", category: Logger.accessibility)
                }
            }
        }

        if let text = extractedText {
            if text.isEmpty {
                Logger.debug("TextMonitor: Extracted empty text - clearing analysis", category: Logger.accessibility)
                handleTextChange("")
                return
            }

            // Skip analyzing huge text buffers (terminals, logs, etc.)
            if !GrammarTextLimit.allows(text), let context = currentContext {
                debounceTimer?.invalidate()
                currentText = ""
                onTextChange?("", context, .grammarTextLimit)
                RuntimeHealthStore.shared.update(state: .inactive, reason: .grammarTextLimit, context: context)
                return
            }

            // Apply app-specific text preprocessing (unless extractText already did it)
            guard let context = currentContext else {
                Logger.debug("TextMonitor: No current context available", category: Logger.accessibility)
                return
            }

            let processedText: String
            if alreadyPreprocessed {
                // Text from extractText() is already preprocessed - use as-is
                processedText = text
            } else {
                // Raw text from AXValue - needs preprocessing
                let parser = ContentParserFactory.shared.parser(for: context.bundleIdentifier)
                guard let preprocessed = parser.preprocessText(text) else {
                    Logger.debug("TextMonitor: Preprocessing filtered out text - skipping analysis", category: Logger.accessibility)
                    return
                }
                processedText = preprocessed
            }

            Logger.debug("TextMonitor: Handling text change (\(processedText.count) chars after preprocessing)", category: Logger.accessibility)
            handleTextChange(processedText)
        } else {
            Logger.debug("TextMonitor: No text extracted", category: Logger.accessibility)
        }
    }

    /// Handle text change with debouncing
    private func handleTextChange(_ text: String) {
        guard let context = currentContext else { return }

        // IMMEDIATE: Notify about text change right away (before debounce)
        // This allows hiding overlays immediately when typing starts
        onImmediateTextChange?(text, context)

        // NOTE: TypingDetector and strategy notifications are now handled in axObserverCallback
        // for AXValueChangedNotification only. This prevents treating initial text extraction
        // on focus change as "typing", which was incorrectly hiding underlines.

        // Invalidate existing timer
        debounceTimer?.invalidate()

        if text.isEmpty, AppBehaviorRegistry.shared.behavior(for: context.bundleIdentifier).knownQuirks.contains(.clearsEmptyDraftImmediately) {
            debounceTimer = nil
            currentText = text
            onTextChange?(text, context, nil)
            return
        }

        debounceTimer = Timer.scheduledTimer(withTimeInterval: debounceInterval, repeats: false) { [weak self] timer in
            let identity = ObjectIdentifier(timer)

            DispatchQueue.main.async { [weak self] in
                guard let self, debounceTimer.map(ObjectIdentifier.init) == identity else { return }

                // Skip if no monitored element exists when timer fires
                // This prevents stale callbacks after focus changes cleared the element
                // A fresh extraction will happen when a new element is focused
                guard monitoredElement != nil else {
                    Logger.debug("TextMonitor: Skipping debounced text change - element cleared during debounce", category: Logger.accessibility)
                    return
                }

                currentText = text
                onTextChange?(text, context, nil)
            }
        }
    }

    /// Handle text change with deferred extraction for slow apps.
    /// Instead of extracting text immediately (which blocks), we store the element
    /// and wait for typing to pause before making AX calls. This reduces AX calls
    /// by 5-10x during rapid typing, preventing UI freezes.
    fileprivate func handleDeferredTextChange(element: AXUIElement) {
        guard currentContext != nil else { return }

        // Store element for later extraction
        pendingExtractionElement = element

        // IMMEDIATE: Notify about typing (for hiding overlays)
        // This uses cached text, no AX calls
        TypingDetector.shared.notifyTextChange()
        ChromiumStrategy.notifyTextChange()
        ClaudeStrategy.notifyTextChange()

        // Invalidate existing timer
        deferredExtractionTimer?.invalidate()

        // Set new timer - extraction happens after debounce
        deferredExtractionTimer = Timer.scheduledTimer(
            withTimeInterval: debounceInterval,
            repeats: false
        ) { [weak self] _ in
            guard let self else { return }

            DispatchQueue.main.async { [weak self] in
                guard let self,
                      let element = pendingExtractionElement else { return }

                // NOW extract text (typing has paused)
                Logger.debug("TextMonitor: Deferred extraction - typing paused, extracting text now", category: Logger.accessibility)
                extractText(from: element)
                pendingExtractionElement = nil
            }
        }
    }
}

// MARK: - AX Observer Callback

/// Callback function for AX observer notifications
private func axObserverCallback(
    observer _: AXObserver,
    element: AXUIElement,
    notification: CFString,
    userData: UnsafeMutableRawPointer?
) {
    Logger.trace("axObserverCallback: Received notification: \(notification as String)", category: Logger.accessibility)

    guard let userData else {
        Logger.debug("axObserverCallback: No userData", category: Logger.accessibility)
        return
    }

    let monitor = Unmanaged<TextMonitor>.fromOpaque(userData).takeUnretainedValue()

    // CRITICAL: Set timeout on the element BEFORE any AX calls
    // Elements from callbacks don't inherit timeout from our app element!
    // Without this, AX calls can block indefinitely on slow apps (Outlook)
    // Note: This is safe to call from any thread. 1.0s is industry standard timeout.
    let timeoutResult = AXUIElementSetMessagingTimeout(element, 1.0)
    if timeoutResult != .success {
        Logger.debug("axObserverCallback: Failed to set element timeout: \(timeoutResult.rawValue)", category: Logger.accessibility)
    }

    let notificationName = notification as String

    // Dispatch to main actor since TextMonitor is @MainActor isolated
    Task { @MainActor in
        monitor.recordAccessibilityEvent(notificationName, element: element)

        // CRITICAL: Check watchdog BEFORE doing ANYTHING with AX
        // If this app is blocklisted due to slow AX, skip all processing
        // Note: currentContext access must happen on MainActor
        let bundleID = monitor.currentContext?.bundleIdentifier ?? "unknown"

        // Focus events are cheap to queue and must not be dropped just because another AX read
        // is briefly in flight. The settling handler performs the guarded AX work later.
        if notificationName == kAXFocusedUIElementChangedNotification as String {
            Logger.trace("axObserverCallback: Focus changed - scheduling element monitoring", category: Logger.accessibility)
            monitor.scheduleFocusHandling(element)
            return
        }

        if AXWatchdog.shared.shouldSkipCalls(for: bundleID) {
            Logger.debug("axObserverCallback: Skipping - watchdog active for \(bundleID)", category: Logger.accessibility)
            return
        }

        if notificationName == kAXValueChangedNotification as String {
            Logger.trace("axObserverCallback: Value changed - checking extraction mode", category: Logger.accessibility)

            // CRITICAL: Verify the notification came from the element we're monitoring
            // Some apps (like WebEx) fire AXValueChanged from non-compose elements (sent messages)
            // when user clicks on them. We must ignore these to avoid analyzing wrong text.
            guard let monitored = monitor.monitoredElement else {
                Logger.debug("axObserverCallback: No monitored element, ignoring value change", category: Logger.accessibility)
                return
            }

            // Check if notification element matches monitored element
            // Note: AXUIElement equality compares by reference, but elements from the same
            // UI component should match. For safety, also validate it's a valid content element.
            let notificationElementMatches = CFEqual(element, monitored)

            if !notificationElementMatches {
                // Additional check: is this a valid content element for this app?
                // This catches cases where user clicks on non-compose areas
                if !monitor.isValidContentElement(element, bundleID: bundleID) {
                    Logger.debug("axObserverCallback: Ignoring AXValueChanged from invalid element (not monitored element, not valid content)", category: Logger.accessibility)
                    return
                }
                Logger.trace("axObserverCallback: AXValueChanged from different but valid element", category: Logger.accessibility)
            }

            // Check if this app uses deferred extraction (for slow AX APIs like Outlook)
            let appConfig = AppRegistry.shared.configuration(for: bundleID)
            let shouldDefer = appConfig.features.defersTextExtraction ||
                AXWatchdog.shared.shouldDeferExtraction(for: bundleID)

            if shouldDefer {
                // Deferred path: store element, defer extraction until typing pauses
                Logger.trace("axObserverCallback: Using deferred extraction for \(bundleID)", category: Logger.accessibility)
                monitor.handleDeferredTextChange(element: element)
            } else {
                // Normal path: extract immediately
                // Notify typing detector BEFORE extraction - this is actual user typing
                // (not initial extraction on focus change, which should NOT trigger typing detection)
                TypingDetector.shared.notifyTextChange()
                ChromiumStrategy.notifyTextChange()
                ClaudeStrategy.notifyTextChange()
                monitor.extractText(from: element)
            }
        } else {
            Logger.debug("axObserverCallback: Unknown notification: \(notificationName)", category: Logger.accessibility)
        }
    }
}

// MARK: - Element Discovery

extension TextMonitor {
    /// Check if there's a new editable element that should take over monitoring.
    /// This is important for Slack's Edit modal which opens with a new AXTextArea,
    /// but the system may report AXWindow/AXWebArea as focused instead.
    /// Returns the new editable element if found, nil otherwise.
    private func findNewEditableElement(replacing existingElement: AXUIElement) -> AXUIElement? {
        guard let context = currentContext else { return nil }

        let appElement = AXUIElementCreateApplication(context.processID)
        let bundleID = context.bundleIdentifier

        // First, try the system's actual focused element
        guard let focusedCall = AXClient.perform(
            bundleID: bundleID,
            attribute: "AXFocusedUIElement",
            operation: {
                var focusedRef: CFTypeRef?
                let result = AXUIElementCopyAttributeValue(
                    appElement,
                    kAXFocusedUIElementAttribute as CFString,
                    &focusedRef
                )
                return (result: result, element: focusedRef)
            }
        ) else {
            return nil
        }
        let result = focusedCall.value.result
        let focusedRef = focusedCall.value.element

        if result == .success, let focused = focusedRef {
            let focusedElement = unsafeBitCast(focused, to: AXUIElement.self)

            // Check if this focused element is editable and different from existing
            if isEditableElement(focusedElement),
               isValidContentElement(focusedElement, bundleID: bundleID),
               !CFEqual(focusedElement, existingElement)
            {
                Logger.debug("TextMonitor: Found new editable element via AXFocusedUIElement", category: Logger.accessibility)
                return focusedElement
            }

            // The focused element might be a container (AXWebArea) - search for editable children
            var elementsChecked = 0
            if let editableChild = findEditableChild(in: focusedElement, maxDepth: 3, elementsChecked: &elementsChecked) {
                if !CFEqual(editableChild, existingElement) {
                    Logger.debug("TextMonitor: Found new editable element in focused container (checked \(elementsChecked) elements)", category: Logger.accessibility)
                    return editableChild
                }
            }
        }

        return nil
    }

    /// Search for editable field from main window
    /// This is more reliable than AXFocusedUIElement for Electron apps
    private func findEditableInMainWindow(_ appElement: AXUIElement) -> AXUIElement? {
        var windowRef: CFTypeRef?
        var result = AXUIElementCopyAttributeValue(
            appElement,
            kAXMainWindowAttribute as CFString,
            &windowRef
        )

        if result != .success {
            // Try focused window instead
            result = AXUIElementCopyAttributeValue(
                appElement,
                kAXFocusedWindowAttribute as CFString,
                &windowRef
            )
        }

        guard result == .success, let window = windowRef else {
            Logger.debug("TextMonitor: Could not get main/focused window", category: Logger.accessibility)
            return nil
        }

        // CFGetTypeID check ensures this is an AXUIElement before casting
        guard CFGetTypeID(window) == AXUIElementGetTypeID() else {
            Logger.warning("TextMonitor: Window is not AXUIElement type", category: Logger.accessibility)
            return nil
        }
        // Safe: type verified by CFGetTypeID check above
        let windowElement = unsafeBitCast(window, to: AXUIElement.self)

        Logger.debug("TextMonitor: Searching main window for editable field...", category: Logger.accessibility)

        // Search window hierarchy for editable text field
        return findEditableChild(in: windowElement, maxDepth: 10)
    }

    /// Maximum elements to check during traversal to prevent freezing on large hierarchies (e.g., Apple Mail)
    private static let maxTraversalElements = 200

    /// Roles that are containers unlikely to contain editable text - skip recursing into these
    /// Note: AXGroup is NOT included because some apps (e.g., Apple Mail compose) nest editable content in groups
    private static let nonEditableContainerRoles: Set<String> = [
        "AXCell", // Table cells (email list rows)
        "AXRow", // Table rows
        "AXColumn", // Table columns
        "AXTable", // Tables (email lists, spreadsheet-like views)
        "AXOutline", // Outline views (folder trees)
        "AXOutlineRow", // Outline rows
        "AXList", // List views
        "AXBrowser", // Browser/column views
        "AXImage", // Images
        "AXButton", // Buttons
        "AXCheckBox", // Checkboxes
        "AXRadioButton", // Radio buttons
        "AXMenuItem", // Menu items
        "AXMenuBar", // Menu bar
        "AXMenu", // Menus
        "AXToolbar", // Toolbars
        "AXStaticText", // Static text (read-only)
    ]

    /// Recursively search for an editable child element
    /// This is needed for Electron apps like Slack where AXFocusedUIElement returns wrong element
    private func findEditableChild(in element: AXUIElement, maxDepth: Int = 5, currentDepth: Int = 0, elementsChecked: inout Int) -> AXUIElement? {
        // Prevent infinite recursion and runaway traversal
        guard currentDepth < maxDepth else {
            return nil
        }

        guard elementsChecked < Self.maxTraversalElements else {
            Logger.warning("TextMonitor: Traversal limit reached (\(Self.maxTraversalElements) elements) - stopping search", category: Logger.accessibility)
            return nil
        }

        // CRITICAL: Check watchdog to abort early if AX API becomes unresponsive
        // This prevents tree traversal from freezing when Outlook activates
        let bundleID = currentContext?.bundleIdentifier ?? "unknown"
        if AXWatchdog.shared.shouldSkipCalls(for: bundleID) {
            Logger.debug("TextMonitor: Aborting tree traversal - watchdog active for \(bundleID)", category: Logger.accessibility)
            return nil
        }

        var childrenRef: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(
            element,
            kAXChildrenAttribute as CFString,
            &childrenRef
        )

        guard result == .success, let children = childrenRef as? [AXUIElement] else {
            return nil
        }

        // Limit children to check at each level to prevent explosion
        let childrenToCheck = children.prefix(50)

        Logger.trace("TextMonitor: Searching \(childrenToCheck.count) children at depth \(currentDepth)...", category: Logger.accessibility)

        // First pass: look for direct editable children
        for child in childrenToCheck {
            elementsChecked += 1
            if elementsChecked >= Self.maxTraversalElements {
                return nil
            }

            // Check watchdog periodically during traversal
            if elementsChecked % 10 == 0, AXWatchdog.shared.shouldSkipCalls(for: bundleID) {
                Logger.debug("TextMonitor: Aborting traversal mid-loop - watchdog active", category: Logger.accessibility)
                return nil
            }

            if isEditableElement(child) {
                // Additional check: for Word, ensure element is valid content (not toolbar)
                if let appBundleID = currentContext?.bundleIdentifier {
                    if !isValidContentElement(child, bundleID: appBundleID) {
                        Logger.trace("TextMonitor: Skipping element - not valid content for app", category: Logger.accessibility)
                        continue
                    }
                }
                return child
            }
        }

        // Second pass: recursively search children, but skip non-editable containers
        for child in childrenToCheck {
            // Check watchdog before recursing
            if AXWatchdog.shared.shouldSkipCalls(for: bundleID) {
                Logger.debug("TextMonitor: Aborting recursive traversal - watchdog active", category: Logger.accessibility)
                return nil
            }

            // Get role to check if we should skip recursing
            var role: CFTypeRef?
            AXUIElementCopyAttributeValue(child, kAXRoleAttribute as CFString, &role)
            if let roleString = role as? String, Self.nonEditableContainerRoles.contains(roleString) {
                // Skip recursing into containers that won't have editable content
                continue
            }

            if let editableDescendant = findEditableChild(in: child, maxDepth: maxDepth, currentDepth: currentDepth + 1, elementsChecked: &elementsChecked) {
                return editableDescendant
            }
        }

        return nil
    }

    /// Wrapper for findEditableChild that initializes the element counter
    private func findEditableChild(in element: AXUIElement, maxDepth: Int = 5, currentDepth: Int = 0) -> AXUIElement? {
        var elementsChecked = 0
        return findEditableChild(in: element, maxDepth: maxDepth, currentDepth: currentDepth, elementsChecked: &elementsChecked)
    }

    /// Quick check if an already-monitored Mail composition element is still valid.
    /// This is used to preserve monitoring when focus bounces to toolbars or headers.
    /// Unlike isMailCompositionElement, this does NOT re-run focus-dependent checks like
    /// AXEditableAncestor or isSettable, which can fail when focus is temporarily elsewhere.
    /// Instead, it just verifies the element is still a valid text element (AXWebArea/AXTextArea)
    /// and can still provide text content.
    private func isStillValidMailCompositionElement(_ element: AXUIElement) -> Bool {
        // Check role - must be AXWebArea or AXTextArea
        var roleRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef) == .success,
              let role = roleRef as? String
        else {
            return false
        }

        let validRoles = ["AXWebArea", kAXTextAreaRole as String]
        guard validRoles.contains(role) else {
            return false
        }

        // Verify we can still get text content (element is still accessible)
        // Try AXNumberOfCharacters first (lightweight check)
        var charCountRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, "AXNumberOfCharacters" as CFString, &charCountRef) == .success,
           let charCount = charCountRef as? Int,
           charCount > 0
        {
            return true
        }

        // Fallback: try to get AXValue
        var valueRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &valueRef) == .success,
           valueRef != nil
        {
            return true
        }

        return false
    }

    /// Check if an element is still accessible with a valid frame and in the AX tree.
    /// Used to validate preserved elements in web-based apps before preserving them.
    /// Returns false if the element's frame cannot be retrieved, is invalid, or element is stale.
    private func hasValidAccessibleFrame(_ element: AXUIElement) -> Bool {
        var frameRef: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, "AXFrame" as CFString, &frameRef)

        guard result == .success, let frame = safeAXValueGetRect(frameRef!) else {
            Logger.trace("TextMonitor: Element frame not accessible (result: \(result.rawValue))", category: Logger.accessibility)
            return false
        }

        // Frame should have non-zero dimensions
        guard frame.width > 0, frame.height > 0 else {
            Logger.trace("TextMonitor: Element has zero-size frame: \(frame)", category: Logger.accessibility)
            return false
        }

        // Frame should have reasonable position (not completely off-screen)
        // Elements hidden in other views may have extreme coordinates
        guard frame.origin.x > -10000, frame.origin.y > -10000,
              frame.origin.x < 100_000, frame.origin.y < 100_000
        else {
            Logger.trace("TextMonitor: Element has off-screen frame: \(frame)", category: Logger.accessibility)
            return false
        }

        // For web-based apps: also verify element is still in the AX tree
        // When navigating to different pages, old elements may have valid frames but be stale
        if AccessibilityBridge.findWindowElement(element) == nil {
            Logger.trace("TextMonitor: Element no longer in AX tree (stale)", category: Logger.accessibility)
            return false
        }

        return true
    }

    /// Browser text fields expose read-only state through AXValue writability, while remaining
    /// enabled and selectable. Other apps can edit through indirect APIs, so keep this browser-only.
    private func isReadOnlyBrowserElement(_ element: AXUIElement) -> Bool {
        guard let bundleID = currentContext?.bundleIdentifier,
              AppRegistry.shared.configuration(for: bundleID).parserType == .browser
        else { return false }

        var role: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role) == .success,
              let role = role as? String,
              [kAXTextAreaRole as String, kAXTextFieldRole as String, "AXWebArea"].contains(role)
        else { return false }

        var settable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &settable) == .success
            && !settable.boolValue
    }

    /// Check if element is an editable text field (not read-only content)
    func isEditableElement(_ element: AXUIElement) -> Bool {
        guard !isProtectedTextElement(element) else {
            Logger.trace("TextMonitor: Protected text field - skipping", category: Logger.accessibility)
            return false
        }

        guard !isReadOnlyBrowserElement(element) else { return false }

        // Check role
        var role: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)

        guard let roleString = role as? String else {
            Logger.trace("TextMonitor: Could not get role for element", category: Logger.accessibility)
            return false
        }

        // Chromium designMode documents expose their editable body as AXGroup.
        // Require explicit writability; ordinary groups remain read-only.
        if roleString == "AXGroup",
           let bundleID = currentContext?.bundleIdentifier,
           AppRegistry.shared.configuration(for: bundleID).parserType == .browser
        {
            var settable = DarwinBoolean(false)
            return AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &settable) == .success
                && settable.boolValue
        }

        // Check if it's a static text element (read-only)
        // These are what we want to EXCLUDE (terminal output, chat history)
        let readOnlyRoles = [
            kAXStaticTextRole as String,
            "AXScrollArea", // Often used for terminal buffers
            "AXGroup", // Generic groups (often contain read-only content)
        ]

        if readOnlyRoles.contains(roleString) {
            Logger.trace("TextMonitor: Role '\(roleString)' is read-only - skipping", category: Logger.accessibility)
            return false
        }

        // AXLayoutArea is usually read-only, but PowerPoint uses it for editable text boxes
        if roleString == "AXLayoutArea" {
            if let bundleID = currentContext?.bundleIdentifier,
               bundleID == "com.microsoft.Powerpoint"
            {
                // PowerPoint uses AXLayoutArea for slide text boxes - check if it has content
                var valueRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &valueRef) == .success {
                    Logger.trace("TextMonitor: PowerPoint AXLayoutArea with AXValue - accepting", category: Logger.accessibility)
                    return true
                }
            }
            Logger.trace("TextMonitor: Role 'AXLayoutArea' is read-only - skipping", category: Logger.accessibility)
            return false
        }

        // Only allow known editable roles
        let editableRoles = [
            kAXTextFieldRole as String, // Single-line text input
            kAXTextAreaRole as String, // Multi-line text input
            kAXComboBoxRole as String, // Combo boxes with text input
            "AXWebArea", // Web content area (Electron/Chrome)
            "AXTextField", // Web-based text fields (Electron/Chrome)
            "AXTextMarker", // Contenteditable areas (Electron/Chrome)
            "AXHTMLElement", // HTML elements with contenteditable (Electron)
        ]

        if !editableRoles.contains(roleString) {
            Logger.trace("TextMonitor: Role '\(roleString)' is not in editable whitelist - skipping", category: Logger.accessibility)
            return false
        }

        // For all other roles, check if the element has AXValue and is enabled
        // This allows TextEdit, TextFields, TextAreas, etc.
        Logger.trace("TextMonitor: Role '\(roleString)' is editable, checking attributes...", category: Logger.accessibility)

        // Additional check: verify element is not read-only
        // Some text areas might be marked as read-only
        var isEnabled: CFTypeRef?
        let enabledResult = AXUIElementCopyAttributeValue(
            element,
            kAXEnabledAttribute as CFString,
            &isEnabled
        )

        // If we can check enabled status, ensure it's enabled
        let bundleID = currentContext?.bundleIdentifier ?? "unknown"
        Logger.trace("TextMonitor: Enabled check result=\(enabledResult.rawValue), bundleID=\(bundleID)", category: Logger.accessibility)

        if enabledResult == .success, let enabled = isEnabled as? Bool {
            Logger.trace("TextMonitor: AXEnabled=\(enabled) for role \(roleString)", category: Logger.accessibility)
            if !enabled {
                // Microsoft Office AXTextArea reports AXEnabled=false even when editable
                // Accept AXTextArea for Word/PowerPoint/Outlook since we've validated via content parser
                if roleString == kAXTextAreaRole as String,
                   bundleID == "com.microsoft.Word" || bundleID == "com.microsoft.Powerpoint" || bundleID == "com.microsoft.Outlook"
                {
                    Logger.trace("TextMonitor: Office AXTextArea reports disabled, but accepting anyway", category: Logger.accessibility)
                    return true
                }
            }
            return enabled
        }

        // If we can't check, assume editable (to avoid false negatives)
        Logger.trace("TextMonitor: Could not check enabled status, assuming editable", category: Logger.accessibility)
        return true
    }

    /// Accessibility represents password fields through the secure subrole. Some WebKit views
    /// expose the equivalent role string instead, so check both forms and fail closed.
    private func isProtectedTextElement(_ element: AXUIElement) -> Bool {
        let bundleID = currentContext?.bundleIdentifier ?? AXClient.bundleIdentifier(for: element)
        guard let call = AXClient.perform(
            bundleID: bundleID,
            attribute: "AXSubrole/AXRole",
            operation: {
                var subroleValue: CFTypeRef?
                let subroleResult = AXUIElementCopyAttributeValue(
                    element,
                    kAXSubroleAttribute as CFString,
                    &subroleValue
                )
                let subrole = subroleResult == .success ? subroleValue as? String : nil
                if subrole == kAXSecureTextFieldSubrole as String || subrole == "AXSecureTextField" {
                    return true
                }

                var roleValue: CFTypeRef?
                let roleResult = AXUIElementCopyAttributeValue(
                    element,
                    kAXRoleAttribute as CFString,
                    &roleValue
                )
                let role = roleResult == .success ? roleValue as? String : nil
                return role == "AXSecureTextField"
            }
        ) else {
            // If the protection check itself cannot run, do not inspect or traverse the field.
            Logger.debug("TextMonitor: Protected-field check unavailable; failing closed", category: Logger.accessibility)
            return true
        }
        return call.value
    }

    /// A cooldown means the Accessibility API has become unreliable for this process. Keep the
    /// everyday UI focused on the next safe action rather than exposing AX error details.
    private func recordRecoveryStateIfNeeded() {
        guard let context = currentContext,
              AXWatchdog.shared.recoveryCooldown(for: context.bundleIdentifier) != nil
        else {
            return
        }

        RuntimeHealthStore.shared.update(
            state: .recovering,
            capabilities: .indicatorOnly,
            context: context,
            action: .retry
        )
    }

    /// Check if element is valid content for the specific app (not toolbar/UI element)
    /// Some apps like Word return toolbar elements as focused even though they're technically editable
    func isValidContentElement(_ element: AXUIElement, bundleID: String) -> Bool {
        if AppBehaviorRegistry.shared.hasQuirk(.requiresDocumentLayoutAncestor, for: bundleID) {
            // Document text (including headers and text boxes) lives beneath the layout
            // area. Inspector controls do not. Reuse the bounded AX ancestor traversal.
            return isEditableElement(element)
                && AccessibilityBridge.findAncestor(element, withRole: "AXLayoutArea") != nil
        }

        // Word-specific check: filter out toolbar/ribbon elements
        if bundleID == "com.microsoft.Word" {
            let isDocument = WordContentParser.isDocumentElement(element)
            if !isDocument {
                Logger.trace("TextMonitor: Word element rejected by parser (likely toolbar)", category: Logger.accessibility)
            }
            return isDocument
        }

        // PowerPoint-specific check: filter out toolbar/ribbon elements
        if bundleID == "com.microsoft.Powerpoint" {
            let isSlide = PowerPointContentParser.isSlideElement(element)
            if !isSlide {
                Logger.trace("TextMonitor: PowerPoint element rejected by parser (likely toolbar)", category: Logger.accessibility)
            }
            return isSlide
        }

        // Outlook-specific check: filter out toolbar/ribbon elements
        if bundleID == "com.microsoft.Outlook" {
            let isCompose = OutlookContentParser.isComposeElement(element)
            if !isCompose {
                Logger.trace("TextMonitor: Outlook element rejected by parser (likely toolbar)", category: Logger.accessibility)
            }
            return isCompose
        }

        return ContentParserFactory.shared.parser(for: bundleID).shouldMonitorElement(element)
    }
}
