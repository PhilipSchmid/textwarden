import AppKit
import Combine
import Darwin
import Foundation

@MainActor
final class BrowserIntegration: ObservableObject {
    static let shared = BrowserIntegration()
    @Published private(set) var connectedBrowsers: Set<String> = []
    var isConnected: Bool {
        !connectedBrowsers.isEmpty
    }

    @Published private(set) var isListening = false
    private var browserDiscovery: AnyCancellable?
    private let registrationQueue = DispatchQueue(label: "io.textwarden.browser.registration", qos: .utility)
    private var listener: DispatchSourceRead?
    private var safariListener: DispatchSourceRead?
    private var connections: [UUID: BrowserConnection] = [:]
    private var snapshots: [String: BrowserMessage] = [:]
    private var owners: [String: UUID] = [:]
    private var styleResults: [String: [StyleSuggestionModel]] = [:]
    private var styleLoadingSession: String?
    private var results: [String: [GrammarErrorModel]] = [:]
    private var resultCache: [String: (text: String, errors: [GrammarErrorModel])] = [:]
    private var tasks: [String: Task<Void, Never>] = [:]
    private var revisions: [String: Int] = [:]
    private var analysisLimiter = BrowserAnalysisLimiter()
    private var shownSession: String?
    private var activeSession: String?
    private var observers: Set<AnyCancellable> = []
    private var pendingApply: (session: String, revision: Int, expected: String, continuation: CheckedContinuation<Void, Never>)?
    private var applyTimeout: Task<Void, Never>?
    private let remoteReview = WritingBackgroundReview()
    private var toolTarget: BrowserMessage?
    private var toolTask: Task<Void, Never>?
    private var toolID: UUID?
    private lazy var readability: ReadabilityPopover = {
        let view = ReadabilityPopover()
        view.onHide = { [weak self] in
            if self?.toolTarget?.kind == "readability" { self?.cancelTool() }
        }
        return view
    }()

    private lazy var compose: TextGenerationPopover = {
        let view = TextGenerationPopover()
        view.onGenerate = { [weak self] instruction, style, context, seed in
            guard let self, let target = toolTarget, isCurrent(target) else { throw CancellationError() }
            let engine = WritingEngine()
            guard engine.status.isAvailable else { throw FoundationModelsError.notAvailable(engine.status) }
            return try await engine.generateText(instruction: instruction, context: context, style: style, variationSeed: seed, eligible: { self.isCurrent(target) })
        }
        view.onInsertText = { [weak self] text in
            guard let self, let target = toolTarget else { return }
            let id = toolID
            toolTask = Task {
                defer { if self.toolID == id { self.cancelTool() } }
                await self.replaceSelection(text, target: target)
            }
        }
        view.onHide = { [weak self] in
            guard let self, toolTarget?.kind == "compose", toolTask == nil else { return }
            cancelTool()
        }
        return view
    }()

    private lazy var popover: SuggestionPopover = {
        let view = SuggestionPopover()
        view.onApplySuggestion = { [weak self] error, replacement in await self?.apply(error, replacement: replacement) }
        view.onIgnoreRule = { [weak self, weak view] rule in
            guard let self, let error = view?.currentError, error.lintId == rule,
                  currentFindingText(error, displayedText: view?.sourceText) != nil
            else { return }
            UserPreferences.shared.ignoreRule(rule)
            refreshShownSession()
        }
        view.onAddToDictionary = { [weak self, weak view] error in
            guard let self, error.category == "Spelling",
                  let word = currentFindingText(error, displayedText: view?.sourceText)
            else { return }
            UserPreferences.shared.addToCustomDictionary(word)
            refreshShownSession()
        }
        view.onDismissError = { [weak self, weak view] error in
            guard let self, let session = shownSession,
                  let ignoredText = currentFindingText(error, displayedText: view?.sourceText)
            else { return }
            UserPreferences.shared.ignoreErrorText(ignoredText)
            results[session]?.removeAll { $0 === error }
            sendResults(session)
            view?.hide()
        }
        view.onAcceptStyleSuggestion = { [weak self] suggestion in
            Task { await self?.applyStyle(suggestion) }
        }
        view.onRejectStyleSuggestion = { [weak self] suggestion, _ in
            guard let self, let session = shownSession else { return }
            styleResults[session]?.removeAll { $0.id == suggestion.id }
            sendResults(session)
        }
        view.onGetValidSuggestions = { [weak self] in
            guard let self, let session = shownSession else { return [] }
            return styleResults[session] ?? []
        }
        view.onRegenerateStyleSuggestion = { [weak self] suggestion in
            await self?.regenerateStyle(suggestion)
        }
        return view
    }()

    func start() {
        // Browser manifests and sockets belong to the installed release.
        guard !BuildInfo.isDevelopment, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        if browserDiscovery == nil {
            let center = NSWorkspace.shared.notificationCenter
            browserDiscovery = center.publisher(for: NSWorkspace.didLaunchApplicationNotification)
                .merge(with: center.publisher(for: NSWorkspace.didActivateApplicationNotification))
                .compactMap { ($0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier }
                .filter { BrowserSetup.hostDirectories[$0] != nil || $0 == "com.apple.Safari" }
                .receive(on: RunLoop.main)
                .sink { [weak self] browser in
                    guard let self else { return }
                    guard isListening else { start(); return }
                    if browser == "com.apple.Safari" { startSafariListener(); return }
                    registrationQueue.async {
                        do {
                            try BrowserSetup.registerHost(for: browser)
                        } catch {
                            Logger.warning("Could not register browser host for \(browser): \(error.localizedDescription)", category: Logger.general)
                        }
                    }
                }
        }
        guard listener == nil else { return }
        do {
            try BrowserSetup.register()
            listener = try listen(in: BrowserWire.directory)
            isListening = true
            startSafariListener()
            NotificationCenter.default.publisher(for: DisplayLanguage.didChange)
                .sink { [weak self] _ in
                    guard let self else { return }
                    for connection in connections.values {
                        connection.send(BrowserMessage(kind: "status", action: "displayLanguageChanged", displayLanguage: DisplayLanguage.current))
                    }
                }.store(in: &observers)
            NotificationCenter.default.publisher(for: .writingConnectionChanged)
                .sink { [weak self] _ in
                    self?.remoteReview.reset()
                    self?.cancelTool()
                    self?.styleResults.removeAll()
                    self?.popover.hide()
                }.store(in: &observers)
            UserPreferences.shared.objectWillChange
                .merge(with: NotificationCenter.default.publisher(for: .grammarEngineSettingsChanged).map { _ in () })
                .debounce(for: .milliseconds(50), scheduler: RunLoop.main)
                .sink { [weak self] in
                    guard let self else { return }
                    cancelTool(); styleResults.removeAll(); popover.hide()
                    analysisLimiter.invalidateCompletedTexts()
                    resultCache.removeAll()
                    for connection in connections.values {
                        connection.send(BrowserMessage(kind: "status", action: "policyChanged"))
                    }
                    for session in snapshots.keys {
                        analyze(session, userInitiated: true)
                    }
                }.store(in: &observers)
            NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
                .receive(on: RunLoop.main)
                .sink { [weak self] notification in
                    guard let self, let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                          app != .current, app != browserApplication(for: activeSession ?? toolTarget?.session)
                    else { return }
                    cancelTool(); popover.hide()
                }.store(in: &observers)
            Logger.info("Browser connection available", category: Logger.lifecycle)
        } catch {
            Logger.error("Could not start browser connection", category: Logger.lifecycle)
        }
    }

    private func startSafariListener() {
        guard safariListener == nil, let directory = BrowserWire.safariDirectory else { return }
        do {
            safariListener = try listen(in: directory)
        } catch {
            Logger.error("Could not start Safari browser connection", category: Logger.lifecycle)
        }
    }

    private func listen(in directory: URL) throws -> DispatchSourceRead {
        let attributes = try FileManager.default.attributesOfItem(atPath: directory.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
              (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid()
        else { throw BrowserWireError.invalidMessage }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let path = directory.appendingPathComponent("bridge.sock").path
        if FileManager.default.fileExists(atPath: path) {
            let old = try FileManager.default.attributesOfItem(atPath: path)
            guard old[.type] as? FileAttributeType == .typeSocket else { throw BrowserWireError.invalidMessage }
            try FileManager.default.removeItem(atPath: path)
        }
        var address = try BrowserSocket.address(path: path)
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw BrowserWireError.disconnected }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, chmod(path, 0o600) == 0, Darwin.listen(descriptor, 16) == 0 else {
            Darwin.close(descriptor)
            throw BrowserWireError.disconnected
        }
        _ = fcntl(descriptor, F_SETFL, O_NONBLOCK)
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: .main)
        source.setEventHandler { [weak self] in
            self?.acceptConnection(descriptor)
        }
        source.setCancelHandler { Darwin.close(descriptor) }
        source.resume()
        return source
    }

    func stop() {
        finishApply(success: false)
        browserDiscovery = nil
        observers.removeAll()
        cancelTool()
        popover.hide(); shownSession = nil
        listener?.cancel(); listener = nil
        safariListener?.cancel(); safariListener = nil
        isListening = false
        connectedBrowsers.removeAll()
        for connection in connections.values {
            connection.close()
        }
        connections.removeAll()
        for task in tasks.values {
            task.cancel()
        }
        tasks.removeAll(); snapshots.removeAll(); owners.removeAll(); results.removeAll(); resultCache.removeAll(); styleResults.removeAll(); revisions.removeAll()
        analysisLimiter.reset()
        setActiveSession(nil)
    }

    private func browserID(for session: String?) -> String {
        browserApplication(for: session)?.bundleIdentifier ?? ""
    }

    private func browserApplication(for session: String?) -> NSRunningApplication? {
        guard let session, let owner = owners[session] else { return nil }
        return connections[owner]?.browserApplication
    }

    private func isBrowserFrontmost(_ session: String?) -> Bool {
        guard let app = browserApplication(for: session) else { return false }
        return app.isActive && !app.isTerminated
    }

    var hasActiveEditor: Bool {
        (activeSession != nil || toolTarget != nil) && isBrowserFrontmost(activeSession ?? toolTarget?.session)
    }

    func requestTool(_ action: String) -> Bool {
        guard hasActiveEditor, let session = activeSession ?? toolTarget?.session,
              let owner = owners[session], let connection = connections[owner]
        else { return false }
        if ["grammar", "style"].contains(action), popover.isVisible { popover.hide(); return true }
        if action == "compose", compose.isVisible { cancelTool(); return true }
        if action == "rewrite", toolTask != nil { cancelTool(); return true }
        if action == "readability", readability.isVisible { cancelTool(); return true }
        connection.send(BrowserMessage(kind: "request", session: session, action: action))
        return true
    }

    private func setActiveSession(_ session: String?) {
        guard activeSession != session else { return }
        activeSession = session
        AnalysisCoordinator.shared.browserFocusChanged()
    }

    private func acceptConnection(_ descriptor: Int32) {
        let peer = accept(descriptor, nil, nil)
        guard peer >= 0 else { return }
        guard connections.count < 16, BrowserSocket.sameUser(peer) else { Darwin.close(peer); return }
        let connection = BrowserConnection(descriptor: peer)
        connections[connection.id] = connection
        let id = connection.id
        connection.readMessages(onMessage: { [self] message in
            Task { @MainActor in receive(message, from: id) }
        }, onClose: { [self] in
            Task { @MainActor in disconnect(id) }
        })
    }

    private func disconnect(_ id: UUID) {
        connections.removeValue(forKey: id)
        connectedBrowsers = Set(connections.values.compactMap(\.browserBundleID))
        for session in owners.filter({ $0.value == id }).map(\.key) {
            release(session)
        }
    }

    private func release(_ session: String) {
        if pendingApply?.session == session { finishApply(success: false) }
        if toolTarget?.session == session { cancelTool() }
        tasks.removeValue(forKey: session)?.cancel()
        styleResults.removeValue(forKey: session)
        snapshots.removeValue(forKey: session); results.removeValue(forKey: session); resultCache.removeValue(forKey: session); owners.removeValue(forKey: session)
        revisions.removeValue(forKey: session)
        analysisLimiter.release(session: session)
        if activeSession == session { setActiveSession(nil) }
        if shownSession == session { popover.hide(); shownSession = nil }
    }

    private func receive(_ message: BrowserMessage, from connection: UUID) {
        guard let client = connections[connection], let browser = message.browserBundleID,
              client.bindBrowser(browser, processID: message.browserProcessID)
        else { return }
        connectedBrowsers.insert(browser)
        if message.kind == "configuration" {
            configure(message, from: connection)
            return
        }
        guard let session = message.session,
              connections[connection] != nil,
              owners[session] == nil || owners[session] == connection
        else { return }
        switch message.kind {
        case "pausePage":
            guard owners.count < 16 || owners[session] != nil else { return }
            owners[session] = connection
            if isBrowserFrontmost(session) { setActiveSession(session) }
        case "snapshot", "compose", "rewrite", "readability":
            guard owners.count < 16 || owners[session] != nil,
                  let revision = message.revision, revision >= (revisions[session] ?? -1)
            else { return }
            owners[session] = connection
            if isBrowserFrontmost(session) { setActiveSession(session) }
            revisions[session] = revision
            if snapshots[session]?.text != message.text || snapshots[session]?.revision != revision {
                styleResults.removeValue(forKey: session)
                if toolTarget?.session == session { cancelTool() }
            }
            snapshots[session] = message
            if message.kind == "snapshot" {
                if WritingSettings.shared.connection.provider != .apple, let text = message.text {
                    remoteReview.observe(owner: session, text: text, eligible: { [weak self] in
                        guard let self, isBrowserFrontmost(session), activeSession == session, AnalysisCoordinator.shared.suggestionTracker.shouldRunAutoStyleAnalysis(),
                              snapshots[session]?.revision == revision, snapshots[session]?.text == text,
                              let url = (message.pageURL ?? message.origin).flatMap(URL.init(string:)) else { return false }
                        return UserPreferences.shared.isEnabled(for: browserID(for: session)) && UserPreferences.shared.isEnabled(forURL: url)
                    }, authorize: { [weak self] in
                        self?.authorizeRemoteStyle(session: session, text: text, origin: message.origin) == true
                    }, complete: { [weak self] in
                        self?.completeRemoteStyle(session: session, text: text, origin: message.origin)
                    }, publish: { [weak self] edits in
                        guard let self else { return }
                        let tracker = AnalysisCoordinator.shared.suggestionTracker
                        let sensitivity = StyleSensitivity(rawValue: UserPreferences.shared.styleSensitivity) ?? .balanced
                        let visible = edits.filter {
                            tracker.shouldShowStyleSuggestion(originalText: $0.originalText, confidence: $0.confidence, impact: $0.impact, source: "writingProvider", isManualCheck: false, sensitivity: sensitivity)
                        }
                        styleResults[session] = AnalysisCoordinator.shared.filterStyleSuggestionsNotOverlappingGrammarErrors(visible, grammarErrors: results[session] ?? [])
                        sendResults(session)
                    })
                }
                analyze(session)
            } else {
                openTool(message)
            }
        case "invalidate":
            if pendingApply?.session == session { finishApply(success: false) }
            guard owners.count < 16 || owners[session] != nil,
                  let revision = message.revision, revision >= (revisions[session] ?? -1)
            else { return }
            owners[session] = connection
            if isBrowserFrontmost(session) { setActiveSession(session) }
            if toolTarget?.session == session { cancelTool() }
            revisions[session] = revision
            tasks.removeValue(forKey: session)?.cancel()
            snapshots.removeValue(forKey: session); results.removeValue(forKey: session); styleResults.removeValue(forKey: session)
            if shownSession == session { popover.hide(); shownSession = nil }
        case "applied":
            remoteReview.reset()
            if message.status == "overLimit", message.text == nil {
                if let pending = pendingApply, pending.session == session {
                    finishApply(success: message.revision == pending.revision + 1 && !GrammarTextLimit.allows(pending.expected))
                }
                return
            }
            guard let previous = snapshots[session], let revision = message.revision,
                  message.status == "ok", let text = message.text,
                  revision == (previous.revision ?? -1) + 1
            else {
                if pendingApply?.session == session { finishApply(success: false) }
                return
            }
            if let pending = pendingApply, pending.session == session,
               pending.expected != text || pending.revision + 1 != revision
            {
                finishApply(success: false); return
            }
            styleResults.removeValue(forKey: session)
            snapshots[session] = BrowserMessage(kind: "snapshot", session: session, revision: revision,
                                                origin: previous.origin, pageURL: previous.pageURL, text: text)
            revisions[session] = revision
            analyze(session, userInitiated: pendingApply?.session == session)
        case "release":
            if activeSession == session { remoteReview.reset() }
            release(session)
        case "focus":
            if owners[session] != nil, isBrowserFrontmost(session) { setActiveSession(session) }
        case "blur":
            if activeSession == session, !popover.isVisible, pendingApply == nil, toolTarget == nil { setActiveSession(nil) }
        case "selection":
            if let target = toolTarget, target.isInvalidated(bySelection: message) {
                cancelTool()
            }
        case "hoverEnd": if shownSession == session, pendingApply == nil { popover.scheduleHide() }
        case "hoverKeep": if shownSession == session { popover.cancelHide() }
        case "show":
            if message.action == "style" || message.action == "styleHover" {
                guard let snapshot = snapshots[session], snapshot.revision == message.revision,
                      pendingApply == nil,
                      message.action != "styleHover" || UserPreferences.shared.enableHoverPopover
                else { return }
                if message.action == "styleHover", WritingSettings.shared.connection.provider != .apple, styleResults[session] == nil { return }
                var target = snapshot
                if message.action == "style", let start = message.start, let end = message.end {
                    guard start >= 0, end >= start, end <= (snapshot.text?.utf16.count ?? 0) else { return }
                    target.start = start
                    target.end = end
                }
                openStyle(target, indicator: message.indicator, explicit: message.action == "style")
                return
            }
            guard let snapshot = snapshots[session], snapshot.revision == message.revision,
                  let errors = results[session], let index = message.errorID, errors.indices.contains(index)
            else {
                connections[connection]?.send(BrowserMessage(kind: "status", session: session, status: "The text changed. Wait for updated suggestions."))
                return
            }
            guard isBrowserFrontmost(session) else {
                connections[connection]?.send(BrowserMessage(kind: "status", session: session, status: "Return to your browser to open this suggestion."))
                return
            }
            if pendingApply != nil { return }
            let fromIndicator = message.action == "indicator" || message.action == "indicatorHover"
            if message.action == "hover" || message.action == "indicatorHover" {
                guard UserPreferences.shared.enableHoverPopover else { return }
                if shownSession == session, popover.isVisible, popover.openedFromIndicator == fromIndicator, popover.currentStyleSuggestion == nil,
                   fromIndicator || popover.currentError === errors[index]
                {
                    popover.cancelHide(); return
                }
            }
            cancelTool()
            shownSession = session
            if fromIndicator {
                guard let placement = indicatorPlacement(message.indicator, session: session) else { return }
                popover.showUnified(errors: errors, styleSuggestions: [], at: placement.point, openDirection: placement.direction,
                                    constrainToWindow: placement.viewport, sourceText: snapshot.text ?? "")
            } else {
                popover.show(error: errors[index], allErrors: errors, at: NSEvent.mouseLocation, sourceText: snapshot.text ?? "")
            }
            if !popover.isVisible {
                connections[connection]?.send(BrowserMessage(kind: "status", session: session, status: "Close the open dialog, then try this suggestion again."))
            }
        default: break
        }
    }

    private func configure(_ message: BrowserMessage, from id: UUID) {
        guard let connection = connections[id], let session = message.session, let browser = connection.browserBundleID else { return }
        let preferences = UserPreferences.shared
        let url = (message.pageURL ?? message.origin).flatMap(URL.init(string:))
        // Only the extension popup sends configuration; background editor ports reject this kind.
        if connection.browserApplication?.isActive == true {
            switch message.action {
            case "pauseSite":
                if let url, let key = UserPreferences.siteKey(url) { preferences.disableWebsite(key, duration: message.pause.flatMap(PauseDuration.init(rawValue:)) ?? .indefinite) }
            case "resumeSite":
                if let url, let key = UserPreferences.siteKey(url) { preferences.enableWebsite(key) }
            case "pausePageRule":
                if let url, let key = UserPreferences.pageKey(url) { preferences.disableWebsite(key) }
            case "resumePage":
                if let url, let key = UserPreferences.pageKey(url) { preferences.enableWebsite(key) }
            case "pauseBrowser": preferences.setPauseDuration(for: browser, duration: .indefinite)
            case "resumeBrowser": preferences.setPauseDuration(for: browser, duration: .active)
            case "browserPause", "globalPause":
                if let value = message.pause, let duration = PauseDuration(rawValue: value) {
                    preferences.setPauseDuration(duration, for: message.action == "browserPause" ? .application(browser) : .global)
                }
            case "settings", "websites":
                PreferencesWindowController.shared.selectTab(message.action == "websites" ? .websites : .browser)
                NSApp.sendAction(#selector(AppDelegate.openSettingsWindow(selectedTab:)), to: nil, from: self)
            default: break
            }
        }
        let siteURL = url.flatMap { UserPreferences.siteKey($0) }.flatMap(URL.init(string:))
        let siteEnabled = siteURL.map { candidate in
            !preferences.disabledWebsites.contains { rule in
                guard preferences.isWebsiteDisabled(rule) else { return false }
                if rule.contains("://"), URLComponents(string: rule)?.path.isEmpty != true { return false }
                return UserPreferences.websiteRuleMatches(rule, url: candidate)
            }
        } ?? true
        let pageEnabled = url.map { preferences.isEnabled(forURL: $0) } ?? true
        let inherited = !siteEnabled && !(siteURL.map { preferences.isWebsiteDisabled($0.absoluteString) } ?? false)
        connection.send(BrowserMessage(kind: "configuration", session: session, origin: message.origin, pageURL: message.pageURL, pageEnabled: pageEnabled, action: "status",
                                       siteEnabled: siteEnabled, sitePausedUntil: siteURL.flatMap { UserPreferences.siteKey($0) }.flatMap { preferences.websitePausedUntil[$0]?.timeIntervalSince1970 }, siteInherited: inherited,
                                       appPaused: preferences.getPauseDuration(for: browser) != .active,
                                       globalPaused: !preferences.isEnabled, theme: preferences.appTheme,
                                       displayLanguage: DisplayLanguage.current,
                                       appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                                       appBuild: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
                                       browserPause: preferences.getPauseDuration(for: browser).rawValue,
                                       globalPause: preferences.pauseDuration.rawValue, browserBundleID: browser, editorLimit: GrammarTextLimit.maximum))
    }

    private func cancelTool() {
        let loadingSession = styleLoadingSession
        styleLoadingSession = nil
        let hadTarget = toolTarget != nil
        toolTask?.cancel(); toolTask = nil
        toolTarget = nil; toolID = nil
        compose.hide(); readability.hide()
        if let loadingSession { sendResults(loadingSession) }
        if hadTarget, activeSession == nil { AnalysisCoordinator.shared.browserFocusChanged() }
    }

    private func status(_ message: String, session: String, action: String? = nil) {
        guard let owner = owners[session] else { return }
        connections[owner]?.send(BrowserMessage(kind: "status", session: session, status: message, action: action))
    }

    private func isCurrent(_ target: BrowserMessage) -> Bool {
        guard let session = target.session, let current = snapshots[session],
              toolTarget?.session == session, toolTarget?.revision == target.revision,
              toolTarget?.start == target.start, toolTarget?.end == target.end,
              current.revision == target.revision, current.text == target.text,
              let origin = current.pageURL ?? current.origin, let url = URL(string: origin)
        else { return false }
        return UserPreferences.shared.isEnabled(for: browserID(for: session)) && UserPreferences.shared.isEnabled(forURL: url)
    }

    private func indicatorPlacement(_ geometry: BrowserIndicatorGeometry?, session: String) -> (point: CGPoint, direction: PopoverOpenDirection, viewport: CGRect)? {
        guard let geometry,
              let app = browserApplication(for: session), app.isActive,
              let pageURL = snapshots[session]?.pageURL,
              let frame = AccessibilityBridge.focusedWebAreaFrame(processID: app.processIdentifier, pageURL: pageURL),
              frame.width > 0, frame.height > 0
        else {
            Logger.warning("Browser pill placement unavailable; waiting for editor geometry", category: Logger.ui)
            return nil
        }
        let viewport = CoordinateMapper.toCocoaCoordinates(frame)
        let anchor = Self.indicatorAnchor(geometry, viewport: viewport)
        return (anchor.point, anchor.direction, viewport)
    }

    static func indicatorAnchor(_ geometry: BrowserIndicatorGeometry, viewport: CGRect) -> (point: CGPoint, direction: PopoverOpenDirection) {
        let rect = CGRect(x: viewport.minX + geometry.x * viewport.width,
                          y: viewport.maxY - (geometry.y + geometry.height) * viewport.height,
                          width: geometry.width * viewport.width, height: geometry.height * viewport.height)
        // Match the native indicator's inward edge and 25pt gap.
        switch geometry.edge {
        case "left": return (CGPoint(x: rect.maxX + 25, y: rect.midY), .right)
        case "top": return (CGPoint(x: rect.midX, y: rect.minY - 25), .bottom)
        case "bottom": return (CGPoint(x: rect.midX, y: rect.maxY + 25), .top)
        default: return (CGPoint(x: rect.minX - 25, y: rect.midY), .left)
        }
    }

    private func reportMissingPlacement(session: String) {
        let message = PermissionManager.shared.isPermissionGranted
            ? "Click in the editor again, then retry."
            : "Allow TextWarden in System Settings → Privacy & Security → Accessibility, then retry."
        status(message, session: session)
    }

    private func openStyle(_ snapshot: BrowserMessage, indicator: BrowserIndicatorGeometry?, explicit: Bool) {
        guard let session = snapshot.session, let text = snapshot.text,
              isBrowserFrontmost(session),
              UserPreferences.shared.enableStyleChecking
        else { return }
        if styleLoadingSession == session { return }
        guard let placement = indicatorPlacement(indicator, session: session) else {
            if explicit { reportMissingPlacement(session: session) }
            return
        }
        cancelTool()
        toolTarget = snapshot
        guard isCurrent(snapshot) else { cancelTool(); return }
        var passage = text
        var offset = 0
        let selected = snapshot.start != snapshot.end
        if selected {
            guard let start = snapshot.start, let end = snapshot.end, start >= 0, end >= start,
                  let range = Range(NSRange(location: start, length: end - start), in: text) else { cancelTool(); return }
            passage = String(text[range])
            offset = text.distance(from: text.startIndex, to: range.lowerBound)
        }
        let wasShown = shownSession == session
        shownSession = session
        if !selected, let suggestions = styleResults[session] {
            cancelTool()
            if wasShown, popover.isVisible, popover.currentStyleSuggestion != nil {
                popover.cancelHide()
            } else {
                popover.showUnified(errors: [], styleSuggestions: suggestions, at: placement.point, openDirection: placement.direction, constrainToWindow: placement.viewport, sourceText: text)
            }
            return
        }
        guard !passage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              passage.utf8.count <= GenerationContext.maximumSelectionBytes
        else { status("Use a shorter passage for Style & Clarity.", session: session); cancelTool(); return }
        let engine = WritingEngine()
        guard engine.status.isAvailable else { status(engine.status.userMessage, session: session); cancelTool(); return }
        let preferences = UserPreferences.shared
        let style = WritingStyle.allCases.first { $0.displayName == preferences.selectedWritingStyle } ?? .default
        let preset = StyleTemperaturePreset(rawValue: preferences.styleTemperaturePreset) ?? .balanced
        let vocabulary = CustomVocabulary.shared.allWords()
        popover.hide()
        styleLoadingSession = session
        sendResults(session)
        let id = UUID()
        toolID = id
        toolTask = Task { [weak self] in
            guard let self else { return }
            defer { if toolID == id { cancelTool() } }
            do {
                let suggestions = try await engine.analyzeStyle(passage, style: style, temperaturePreset: preset, customVocabulary: vocabulary, eligible: { self.isCurrent(snapshot) }).map { $0.shifted(by: offset) }
                try Task.checkCancellation()
                guard isCurrent(snapshot) else { return }
                let coordinator = AnalysisCoordinator.shared
                let sensitivity = StyleSensitivity(rawValue: preferences.styleSensitivity) ?? .balanced
                let filtered = suggestions.filter {
                    coordinator.suggestionTracker.shouldShowStyleSuggestion(originalText: $0.originalText, confidence: $0.confidence,
                                                                            impact: $0.impact, source: "appleIntelligence",
                                                                            isManualCheck: true, sensitivity: sensitivity)
                }
                let valid = coordinator.filterStyleSuggestionsNotOverlappingGrammarErrors(filtered, grammarErrors: results[session] ?? [])
                styleResults[session] = valid
                styleLoadingSession = nil
                sendResults(session)
                guard isBrowserFrontmost(session) else { return }
                popover.showUnified(errors: [], styleSuggestions: valid, at: placement.point, openDirection: placement.direction, constrainToWindow: placement.viewport, sourceText: text)
            } catch {
                guard !Task.isCancelled, toolID == id else { return }
                // A result clears the browser status, so end the spinner before showing the failure.
                cancelTool()
                status(QuickRewriteStatus.failureMessage(for: error, cancelled: false), session: session)
            }
        }
    }

    private func applyStyle(_ suggestion: StyleSuggestionModel) async {
        guard let session = shownSession, let snapshot = snapshots[session], let text = snapshot.text,
              styleResults[session]?.contains(where: { $0.id == suggestion.id }) == true,
              let origin = snapshot.pageURL ?? snapshot.origin, let url = URL(string: origin),
              UserPreferences.shared.isEnabled(for: browserID(for: session)), UserPreferences.shared.isEnabled(forURL: url),
              UserPreferences.shared.enableStyleChecking,
              isBrowserFrontmost(session) || NSRunningApplication.current.isActive,
              let start = text.index(text.startIndex, offsetBy: suggestion.originalStart, limitedBy: text.endIndex),
              let end = text.index(start, offsetBy: suggestion.originalEnd - suggestion.originalStart, limitedBy: text.endIndex),
              text[start ..< end] == suggestion.originalText,
              let owner = owners[session], let connection = connections[owner]
        else { return }
        let range = NSRange(start ..< end, in: text)
        await applyRange(CFRange(location: range.location, length: range.length), replacement: suggestion.suggestedText, snapshot: snapshot, connection: connection)
    }

    private func regenerateStyle(_ suggestion: StyleSuggestionModel) async -> StyleSuggestionModel? {
        guard let session = shownSession, let snapshot = snapshots[session],
              let text = snapshot.text, styleResults[session]?.contains(where: { $0.id == suggestion.id }) == true
        else { return nil }
        cancelTool()
        toolTarget = snapshot
        let id = UUID()
        toolID = id
        defer { if toolID == id { cancelTool() } }
        guard isCurrent(snapshot), UserPreferences.shared.enableStyleChecking else { return nil }
        do {
            let engine = WritingEngine()
            guard let regenerated = try await engine.regenerateStyleSuggestion(originalText: text, previousSuggestion: suggestion,
                                                                               style: suggestion.style, customVocabulary: CustomVocabulary.shared.allWords()),
                toolID == id, isCurrent(snapshot), UserPreferences.shared.enableStyleChecking,
                let index = styleResults[session]?.firstIndex(where: { $0.id == suggestion.id })
            else { return nil }
            styleResults[session]?[index] = regenerated
            return regenerated
        } catch {
            status(QuickRewriteStatus.failureMessage(for: error, cancelled: false), session: session)
            return nil
        }
    }

    private func openTool(_ target: BrowserMessage) {
        cancelTool(); popover.hide()
        guard let session = target.session, let text = target.text, let start = target.start, let end = target.end,
              let range = Range(NSRange(location: start, length: end - start), in: text),
              isBrowserFrontmost(session)
        else { return }
        toolTarget = target
        toolID = UUID()
        var opened = false
        defer { if !opened { cancelTool() } }
        guard isCurrent(target) else { status("TextWarden is paused for this page.", session: session); cancelTool(); return }
        let selected = String(text[range])
        let preferences = UserPreferences.shared
        if target.kind == "readability" {
            guard preferences.readabilityEnabled else { status("Enable Readability in TextWarden settings.", session: session); return }
            let audience = TargetAudience(fromDisplayName: preferences.selectedTargetAudience) ?? .general
            guard let analysis = ReadabilityCalculator.shared.analyzeForTargetAudience(selected.isEmpty ? text : selected, targetAudience: audience) else {
                status("Add more text to calculate readability.", session: session); return
            }
            guard let placement = indicatorPlacement(target.indicator, session: session) else { return }
            readability.show(at: placement.point, direction: placement.direction, result: analysis.overallResult, analysis: analysis, fromIndicator: true)
            opened = true
            status("Readability: \(analysis.overallResult.displayScore) · \(analysis.overallResult.label)", session: session)
            return
        }
        guard preferences.enableStyleChecking else { status("Enable Style checking in TextWarden settings.", session: session); return }
        guard selected.utf8.count <= GenerationContext.maximumSelectionBytes else { status("Select a shorter passage for the writing model.", session: session); return }
        let engine = WritingEngine()
        guard engine.status.isAvailable else { status(engine.status.userMessage, session: session); return }
        if target.kind == "compose" {
            let context = GenerationContext(selectedText: selected.isEmpty ? nil : selected, surroundingText: nil,
                                            fullTextLength: text.count, cursorPosition: start, source: selected.isEmpty ? .none : .selection)
            guard let placement = indicatorPlacement(target.indicator, session: session) else {
                reportMissingPlacement(session: session)
                return
            }
            compose.show(at: placement.point, direction: placement.direction, context: context, fromIndicator: true, editorID: session)
            opened = true
            return
        }
        guard !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { status("Select text to rewrite.", session: session); return }
        let style = WritingStyle.allCases.first { $0.displayName == preferences.selectedWritingStyle } ?? .default
        let preset = StyleTemperaturePreset(rawValue: preferences.styleTemperaturePreset) ?? .balanced
        let vocabulary = CustomVocabulary.shared.allWords().filter { selected.localizedCaseInsensitiveContains($0) }
        status("Rewriting with \(engine.connection.destination)…", session: session, action: "rewriting")
        let id = toolID
        opened = true
        toolTask = Task { [weak self] in
            guard let self else { return }
            defer { if toolID == id { cancelTool() } }
            do {
                let rewrite = try await engine.rewriteSelection(selected, style: style, preset: preset, customVocabulary: vocabulary, eligible: { self.isCurrent(target) })
                try Task.checkCancellation()
                guard isCurrent(target) else { return }
                guard rewrite.hasChanges(comparedTo: selected) else { status("No rewrite suggested.", session: session); return }
                guard await QuickRewriteStatus.shared.confirmReplacement(original: selected, proposed: rewrite.text, reason: rewrite.reason) else {
                    status("Rewrite cancelled.", session: session); return
                }
                guard engine.current else { return }
                await replaceSelection(rewrite.text, target: target)
            } catch {
                guard !Task.isCancelled else { return }
                status(QuickRewriteStatus.failureMessage(for: error, cancelled: error is CancellationError), session: session)
            }
        }
    }

    private func replaceSelection(_ replacement: String, target: BrowserMessage) async {
        guard isCurrent(target), !Task.isCancelled, UserPreferences.shared.enableStyleChecking,
              let session = target.session, let owner = owners[session], let connection = connections[owner],
              GrammarTextLimit.allows(replacement),
              isBrowserFrontmost(session) || NSRunningApplication.current.isActive
        else { return }
        guard await focusBrowser(for: session), isCurrent(target), !Task.isCancelled
        else { return }
        connection.send(BrowserMessage(kind: "replace", session: session, revision: target.revision, text: target.text,
                                       replacement: replacement, start: target.start, end: target.end, selectionRequired: true))
    }

    private var analysisUptime: TimeInterval {
        ProcessInfo.processInfo.systemUptime
    }

    private func authorizeRemoteStyle(session: String, text: String, origin: String?) -> Bool {
        guard let origin else { return false }
        switch analysisLimiter.authorize(origin: origin, session: session, text: text, work: .remoteStyle,
                                         now: analysisUptime, deduplicate: false)
        {
        case .allow:
            return true
        case .duplicate:
            return false
        case let .deferUntil(until, _):
            guard let owner = owners[session], let connection = connections[owner] else { return false }
            let seconds = max(1, Int(ceil(until - analysisUptime)))
            connection.send(BrowserMessage(kind: "status", session: session,
                                           status: "Automatic style checking paused because this page is changing too quickly. It can resume in \(seconds) seconds.",
                                           action: "analysisRateLimited"))
            return false
        }
    }

    private func completeRemoteStyle(session: String, text: String, origin: String?) {
        guard let origin else { return }
        analysisLimiter.completed(origin: origin, session: session, text: text, work: .remoteStyle,
                                  now: analysisUptime, rememberText: false)
    }

    private func analyze(_ session: String, userInitiated: Bool = false) {
        tasks.removeValue(forKey: session)?.cancel()
        guard let snapshot = snapshots[session], let text = snapshot.text, let origin = snapshot.pageURL ?? snapshot.origin,
              let budgetOrigin = snapshot.origin, let url = URL(string: origin),
              let owner = owners[session], let connection = connections[owner]
        else { return }
        let preferences = UserPreferences.shared
        guard preferences.isEnabled(for: browserID(for: session)), preferences.isEnabled(forURL: url) else {
            results.removeValue(forKey: session)
            connection.send(BrowserMessage(kind: "result", session: session, revision: snapshot.revision, errors: [], status: "TextWarden is paused for this page.", theme: preferences.overlayTheme, checkingEnabled: false))
            return
        }
        let work = BrowserAnalysisLimiter.Work.grammar(preferences.selectedGrammarEngine, endpoint: preferences.languageToolEndpoint)
        let metered = !userInitiated
        switch analysisLimiter.authorize(origin: budgetOrigin, session: session, text: text, work: work,
                                         now: analysisUptime, userInitiated: userInitiated)
        {
        case .allow:
            break
        case .duplicate:
            guard let cached = resultCache[session], cached.text == BrowserAnalysisLimiter.normalizedText(text) else { return }
            results[session] = cached.errors
            sendResults(session)
            if pendingApply?.session == session { finishApply(success: true) }
            return
        case let .deferUntil(until, exhausted):
            results.removeValue(forKey: session)
            if shownSession == session { popover.hide(); shownSession = nil }
            let seconds = max(1, Int(ceil(until - analysisUptime)))
            let detail = exhausted ? "repeated analysis limit" : "minimum analysis interval"
            connection.send(BrowserMessage(kind: "result", session: session, revision: snapshot.revision, errors: [],
                                           status: "Grammar checking paused for \(seconds) seconds because this page reached the \(detail).",
                                           action: "analysisRateLimited", theme: preferences.overlayTheme, checkingEnabled: false,
                                           presentation: browserPresentation(session: session, errors: [])))
            let expectedRevision = snapshot.revision
            tasks[session] = Task { [weak self] in
                guard let self else { return }
                do { try await Task.sleep(for: .seconds(max(0, until - analysisUptime))) } catch { return }
                guard !Task.isCancelled, snapshots[session]?.revision == expectedRevision,
                      snapshots[session]?.text == text else { return }
                analyze(session)
            }
            return
        }
        tasks[session] = Task { [weak self] in
            let result: GrammarAnalysisResult
            do {
                result = try await GrammarEngine.analyzeWithSelectedEngine(text, preferences: preferences)
            } catch {
                guard let self, !Task.isCancelled, snapshots[session]?.revision == snapshot.revision else { return }
                results.removeValue(forKey: session)
                if shownSession == session { popover.hide() }
                connection.send(BrowserMessage(kind: "result", session: session, revision: snapshot.revision, errors: [],
                                               status: (error as? LanguageToolError)?.checkMessage ?? "Grammar checking is unavailable.",
                                               action: "grammarUnavailable", theme: preferences.overlayTheme, checkingEnabled: true,
                                               presentation: browserPresentation(session: session, errors: [])))
                if pendingApply?.session == session { finishApply(success: true) }
                tasks.removeValue(forKey: session)
                return
            }
            guard let self, !Task.isCancelled,
                  snapshots[session]?.revision == snapshot.revision,
                  snapshots[session]?.text == text
            else { return }
            let filtered = GrammarErrorFilter.filter(errors: result.errors, sourceText: text,
                                                     config: .fromPreferences(preferences), customVocabulary: CustomVocabulary.shared)
            results[session] = filtered
            resultCache[session] = (BrowserAnalysisLimiter.normalizedText(text), filtered)
            analysisLimiter.completed(origin: budgetOrigin, session: session, text: text, work: work,
                                      now: analysisUptime, metered: metered)
            sendResults(session)
            if pendingApply?.session == session {
                if popover.currentStyleSuggestion != nil {
                    popover.hide()
                } else {
                    popover.syncErrorsAfterReplacement(results[session] ?? [])
                }
                finishApply(success: true)
            }
            tasks.removeValue(forKey: session)
        }
    }

    private func sendResults(_ session: String) {
        guard let snapshot = snapshots[session], let text = snapshot.text,
              let owner = owners[session], let connection = connections[owner]
        else { return }
        let findings = results[session] ?? []
        let offsets = findings.isEmpty ? [:] : TextIndexConverter.utf16OffsetsByScalarOffset(in: text)
        let issues = findings.enumerated().compactMap { index, error -> BrowserIssue? in
            guard let start = offsets[error.start], let end = offsets[error.end] else { return nil }
            var issue = BrowserIssue(id: index, start: start, end: max(start + 1, end), message: error.message, suggestions: error.suggestions)
            NSApp.effectiveAppearance.performAsCurrentDrawingAppearance {
                if let color = ErrorOverlayWindow.underlineColor(for: error.category).usingColorSpace(.sRGB) {
                    let rgb = "\(color.redComponent * 255),\(color.greenComponent * 255),\(color.blueComponent * 255)"
                    issue.underlineColor = "rgb(\(rgb))"
                    issue.highlightColor = "rgba(\(rgb),\(UnderlineView.highlightOpacity))"
                }
            }
            return issue
        }
        let preferences = UserPreferences.shared
        let showUnderlines = preferences.showUnderlines && preferences.areUnderlinesEnabled(for: browserID(for: session))
            && issues.count <= preferences.maxErrorsForUnderlines
        connection.send(BrowserMessage(kind: "result", session: session, revision: snapshot.revision, errors: issues,
                                       showUnderlines: showUnderlines, underlineThickness: min(5, max(1, preferences.underlineThickness)), theme: preferences.overlayTheme, checkingEnabled: true,
                                       presentation: browserPresentation(session: session, errors: results[session] ?? [])))
    }

    private func browserPresentation(session: String, errors: [GrammarErrorModel]) -> BrowserPresentation {
        let preferences = UserPreferences.shared
        let color = if errors.isEmpty {
            "green"
        } else if errors.contains(where: { ["Spelling", "Typo"].contains($0.category) }) {
            "red"
        } else if errors.contains(where: { ["Grammar", "Agreement", "Punctuation"].contains($0.category) }) {
            "orange"
        } else {
            "blue"
        }
        return BrowserPresentation(width: UIConstants.capsuleWidth, sectionHeight: UIConstants.capsuleSectionHeight,
                                   cornerRadius: UIConstants.capsuleCornerRadius,
                                   hoverEnabled: preferences.enableHoverPopover, hoverDelay: min(10000, max(0, preferences.popoverHoverDelayMs)),
                                   styleEnabled: preferences.enableStyleChecking, alwaysShow: preferences.alwaysShowCapsule, grammarColor: color,
                                   styleCount: styleResults[session]?.count, styleLoading: styleLoadingSession == session)
    }

    private func currentFindingText(_ error: GrammarErrorModel, displayedText: String?) -> String? {
        guard let session = shownSession, let text = snapshots[session]?.text, text == displayedText,
              results[session]?.contains(where: { $0 === error }) == true
        else { return nil }
        return TextIndexConverter.extractErrorText(start: error.start, end: error.end, from: text)
    }

    private func refreshShownSession() {
        guard let session = shownSession else { return }
        popover.hide(); analyze(session, userInitiated: true)
    }

    private func finishApply(success: Bool) {
        guard let pending = pendingApply else { return }
        pendingApply = nil; applyTimeout?.cancel(); applyTimeout = nil
        if !success { popover.hide(); shownSession = nil }
        pending.continuation.resume()
    }

    private func apply(_ error: GrammarErrorModel, replacement: String) async {
        guard let session = shownSession, let snapshot = snapshots[session], let text = snapshot.text,
              let origin = snapshot.pageURL ?? snapshot.origin, let url = URL(string: origin),
              UserPreferences.shared.isEnabled(for: browserID(for: session)), UserPreferences.shared.isEnabled(forURL: url),
              results[session]?.contains(where: { $0 === error }) == true,
              error.suggestions.contains(replacement),
              let owner = owners[session], let connection = connections[owner],
              let range = TextIndexConverter.scalarRangeToUTF16CFRange(start: error.start, end: error.end, in: text),
              isBrowserFrontmost(session) || NSRunningApplication.current.isActive
        else { return }
        await applyRange(range, replacement: replacement, snapshot: snapshot, connection: connection)
    }

    private func focusBrowser(for session: String) async -> Bool {
        guard let app = browserApplication(for: session), !app.isTerminated else { return false }
        if app.isActive { return true }
        guard NSRunningApplication.current.isActive, app.activate() else { return false }
        do { try await Task.sleep(for: .milliseconds(100)) } catch { return false }
        return app.isActive
    }

    private func applyRange(_ range: CFRange, replacement: String, snapshot: BrowserMessage, connection: BrowserConnection) async {
        guard pendingApply == nil, let session = snapshot.session, let text = snapshot.text else { return }
        let expected = (text as NSString).replacingCharacters(in: NSRange(location: range.location, length: range.length), with: replacement)
        guard await focusBrowser(for: session), pendingApply == nil,
              owners[session] == connection.id, snapshots[session]?.revision == snapshot.revision,
              snapshots[session]?.text == text else { return }
        popover.cancelHide()
        await withCheckedContinuation { continuation in
            pendingApply = (session, snapshot.revision ?? 0, expected, continuation)
            applyTimeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
                self?.finishApply(success: false)
            }
            connection.send(BrowserMessage(kind: "replace", session: session, revision: snapshot.revision, text: text, replacement: replacement, start: range.location, end: range.location + range.length))
        }
    }
}
