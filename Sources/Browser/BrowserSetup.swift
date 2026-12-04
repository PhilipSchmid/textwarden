import AppKit
import CryptoKit
import Foundation

enum BrowserSetup {
    static let applicationSupport = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")

    static func signedFirefoxExtension(in app: URL = Bundle.main.bundleURL) -> URL? {
        let extensionURL = app.appendingPathComponent("Contents/Resources/TextWarden-Browser-Extension-Firefox.xpi")
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: extensionURL.path),
              attributes[.type] as? FileAttributeType == .typeRegular
        else { return nil }
        return extensionURL
    }

    static func extensionFolder(for browser: String) -> URL? {
        let folder = ["org.mozilla.firefox", "app.zen-browser.zen"].contains(browser) ? "BrowserExtension-Firefox" : "BrowserExtension"
        return Bundle.main.resourceURL?.appendingPathComponent(folder, isDirectory: true)
    }

    static func extensionID(in app: URL) throws -> String {
        let manifest = app.appendingPathComponent("Contents/Resources/BrowserExtension/manifest.json")
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: manifest)) as? [String: Any]
        guard let key = object?["key"] as? String, key.utf8.count <= 4096,
              let data = Data(base64Encoded: key), !data.isEmpty
        else { throw CocoaError(.fileReadCorruptFile) }
        // Chrome maps the first 128 bits of the public-key hash to letters a–p.
        let letters = Array("abcdefghijklmnop")
        return SHA256.hash(data: data).prefix(16).map { byte in
            String(letters[Int(byte >> 4)]) + String(letters[Int(byte & 15)])
        }.joined()
    }

    /// Safari uses its embedded app extension and app-group socket.
    static let hostDirectories = [
        "com.google.Chrome": "Google/Chrome", "com.brave.Browser": "BraveSoftware/Brave-Browser",
        "com.vivaldi.Vivaldi": "Vivaldi", "org.mozilla.firefox": "Mozilla", "app.zen-browser.zen": "zen",
    ]

    static func register(support: URL = applicationSupport, app: URL = Bundle.main.bundleURL, isInstalled: (String) -> Bool = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }) throws {
        let identifier = try extensionID(in: app)
        let bridge = support.appendingPathComponent("TextWarden/BrowserBridge", isDirectory: true)
        try ensureDirectory(bridge)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: bridge.path)
        try write(Data((identifier + "\n").utf8), to: bridge.appendingPathComponent("extension-id"))
        for browser in hostDirectories.keys where isInstalled(browser) {
            do {
                try registerHost(for: browser, support: support, app: app)
            } catch {
                Logger.warning("Could not register browser host for \(browser): \(error.localizedDescription)", category: Logger.general)
            }
        }
    }

    static func registerHost(for browser: String, support: URL = applicationSupport, app: URL = Bundle.main.bundleURL) throws {
        guard let parent = hostDirectories[browser] else { return }
        let helper = app.appendingPathComponent("Contents/MacOS/TextWardenBrowserHost")
        guard FileManager.default.isExecutableFile(atPath: helper.path) else { throw CocoaError(.fileNoSuchFile) }
        var manifest: [String: Any] = [
            "name": "io.textwarden.browser", "description": "TextWarden local browser connection",
            "path": helper.path, "type": "stdio",
        ]
        if ["org.mozilla.firefox", "app.zen-browser.zen"].contains(browser) {
            let url = app.appendingPathComponent("Contents/Resources/BrowserExtension-Firefox/manifest.json")
            let settings = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
            let browserSettings = settings?["browser_specific_settings"] as? [String: Any]
            let gecko = browserSettings?["gecko"] as? [String: Any]
            guard gecko?["id"] as? String == BrowserWire.geckoExtensionID else { throw CocoaError(.fileReadCorruptFile) }
            manifest["allowed_extensions"] = [BrowserWire.geckoExtensionID]
        } else {
            manifest["allowed_origins"] = try ["chrome-extension://\(extensionID(in: app))/"]
        }
        let directory = support.appendingPathComponent(parent + "/NativeMessagingHosts", isDirectory: true)
        try ensureDirectory(directory)
        let data = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
        try write(data, to: directory.appendingPathComponent("io.textwarden.browser.json"))
    }

    private static func ensureDirectory(_ directory: URL) throws {
        if let attributes = try? FileManager.default.attributesOfItem(atPath: directory.path) {
            guard attributes[.type] as? FileAttributeType == .typeDirectory else { throw CocoaError(.fileWriteNoPermission) }
            return
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private static func write(_ data: Data, to file: URL) throws {
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
        if let attributes {
            guard attributes[.type] as? FileAttributeType == .typeRegular else { throw CocoaError(.fileWriteNoPermission) }
        }
        if (try? Data(contentsOf: file)) != data {
            try data.write(to: file, options: .atomic)
        } else if attributes?[.posixPermissions] as? Int == 0o600 {
            return
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}
