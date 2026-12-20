import AppKit
import Darwin
import Foundation

/// Each connection has one reader and one serialized writer, both off the UI thread.
final class BrowserConnection: @unchecked Sendable {
    let id = UUID()
    @MainActor private(set) var browserApplication: NSRunningApplication?
    @MainActor var browserBundleID: String? {
        browserApplication?.bundleIdentifier
    }

    @MainActor
    func bindBrowser(_ identifier: String, processID: pid_t?) -> Bool {
        if let app = browserApplication {
            return !app.isTerminated && app.bundleIdentifier == identifier && (processID == nil || app.processIdentifier == processID)
        }
        let app: NSRunningApplication?
        if let processID {
            guard processID > 0 else { return false }
            app = NSRunningApplication(processIdentifier: processID)
        } else {
            // Safari and older helpers supply only a bundle ID. An ambiguous instance cannot own edits.
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
            app = running.count == 1 ? running.first : nil
        }
        guard let app, !app.isTerminated, app.bundleIdentifier == identifier else { return false }
        browserApplication = app
        return true
    }

    private enum Transport {
        case pending, safari
        case paired(PairedBrowserChannel)
    }

    // Accessed only on the writer queue.
    private var transport: Transport = .pending
    private let descriptor: Int32
    private let writer = DispatchQueue(label: "io.textwarden.browser.writer")
    private let lock = NSLock()
    private var closed = false

    init(descriptor: Int32) {
        self.descriptor = descriptor
        BrowserSocket.configure(descriptor)
    }

    func readMessages(onMessage: @escaping @Sendable (BrowserMessage) -> Void, onClose: @escaping @Sendable () -> Void) {
        DispatchQueue.global(qos: .utility).async { [self] in
            defer { close(); onClose() }
            let safari = BrowserSocket.trustedPeer(descriptor, identifiers: [BrowserWire.safariExtensionID])
            guard safari || BrowserSocket.trustedPeer(descriptor, identifiers: ["TextWardenBrowserHost"]) else {
                Logger.warning("Rejected an unauthenticated browser helper", category: Logger.general)
                return
            }
            if safari { writer.sync { transport = .safari } }
            var paired: PairedBrowserChannel?
            var browserID: String?
            var browserPID: Int32?
            var buffer = Data()
            var bytes = [UInt8](repeating: 0, count: 16384)
            do {
                while true {
                    let count = Darwin.read(descriptor, &bytes, bytes.count)
                    if count < 0, errno == EINTR { continue }
                    guard count > 0 else { return }
                    buffer.append(contentsOf: bytes.prefix(count))
                    while let payload = try BrowserWire.takePayload(from: &buffer) {
                        var message: BrowserMessage
                        if safari {
                            message = try JSONDecoder().decode(BrowserMessage.self, from: payload)
                            try message.validate()
                            guard message.browserBundleID == "com.apple.Safari" else { throw BrowserWireError.invalidMessage }
                        } else if let paired {
                            message = try paired.open(payload)
                            message.browserBundleID = browserID
                            message.browserProcessID = browserPID
                        } else {
                            let hello = try JSONDecoder().decode(BrowserMessage.self, from: payload)
                            try hello.validate()
                            guard hello.kind == "configuration", ["status", "connect"].contains(hello.action),
                                  let key = hello.pairingClientKey, key.count == 65,
                                  let id = hello.browserBundleID, id != "com.apple.Safari",
                                  let pid = hello.browserProcessID, pid > 0
                            else { throw BrowserWireError.invalidMessage }
                            let channel = try PairedBrowserChannel(clientKey: key, identity: BrowserPairing.identity())
                            try writer.sync {
                                let reply = try JSONEncoder().encode(["pairingSalt": channel.salt])
                                try BrowserSocket.write(BrowserWire.frame(reply), to: descriptor)
                                transport = .paired(channel)
                            }
                            paired = channel
                            browserID = id
                            browserPID = pid
                            message = BrowserMessage(kind: "configuration", session: hello.session, action: hello.action,
                                                     browserBundleID: id, browserProcessID: pid)
                        }
                        onMessage(message)
                    }
                    guard buffer.count <= BrowserWire.maximumLength + 4 else { return }
                }
            } catch {
                Logger.warning("Browser connection rejected an invalid message", category: Logger.general)
            }
        }
    }

    func send(_ message: BrowserMessage) {
        writer.async { [self] in
            lock.lock()
            let canWrite = !closed
            lock.unlock()
            guard canWrite else { return }
            if case .pending = transport { return }
            func encodePacket(for value: BrowserMessage) throws -> Data {
                switch transport {
                case .pending: throw BrowserWireError.disconnected
                case .safari: return try BrowserWire.encode(value)
                case let .paired(channel): return try channel.seal(value)
                }
            }
            do {
                let packet: Data
                do {
                    packet = try encodePacket(for: message)
                } catch BrowserWireError.oversizedMessage where message.kind == "result" {
                    let notice = BrowserMessage(kind: "result", session: message.session, revision: message.revision, errors: [],
                                                status: "Too many suggestions to display at once. Check a shorter section.", action: "grammarUnavailable")
                    packet = try encodePacket(for: notice)
                }
                try BrowserSocket.write(packet, to: descriptor)
            } catch {
                shutdown(descriptor, SHUT_RDWR)
            }
        }
    }

    func close() {
        lock.lock()
        defer { lock.unlock() }
        guard !closed else { return }
        closed = true
        shutdown(descriptor, SHUT_RDWR)
        // The descriptor stays owned until the reader exits; shutdown wakes a blocked read.
    }

    deinit { Darwin.close(descriptor) }
}
