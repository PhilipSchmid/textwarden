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

    static func register(support: URL = applicationSupport, app: URL = Bundle.main.bundleURL, isInstalled: (String) -> Bool = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }) throws {
        let identifier = try extensionID(in: app)
        let manager = FileManager.default
        let helper = app.appendingPathComponent("Contents/MacOS/TextWardenBrowserHost")
        guard manager.isExecutableFile(atPath: helper.path) else { throw CocoaError(.fileNoSuchFile) }
        let extensionManifest = app.appendingPathComponent("Contents/Resources/BrowserExtension-Firefox/manifest.json")
        let settings = try JSONSerialization.jsonObject(with: Data(contentsOf: extensionManifest)) as? [String: Any]
        let browserSettings = settings?["browser_specific_settings"] as? [String: Any]
        let gecko = browserSettings?["gecko"] as? [String: Any]
        guard gecko?["id"] as? String == BrowserWire.geckoExtensionID else { throw CocoaError(.fileReadCorruptFile) }
        let bridge = support.appendingPathComponent("TextWarden/BrowserBridge", isDirectory: true)
        let hosts = ["Google/Chrome", "BraveSoftware/Brave-Browser", "Mozilla", "zen"].map {
            support.appendingPathComponent($0 + "/NativeMessagingHosts", isDirectory: true)
        }
        for directory in [bridge] + hosts {
            if let attributes = try? manager.attributesOfItem(atPath: directory.path) {
                guard attributes[.type] as? FileAttributeType == .typeDirectory else { throw CocoaError(.fileWriteNoPermission) }
            }
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: bridge.path)
        let identity = bridge.appendingPathComponent("extension-id")
        let manifests = hosts.map { $0.appendingPathComponent("io.textwarden.browser.json") }
        for file in [identity] + manifests {
            if let attributes = try? manager.attributesOfItem(atPath: file.path) {
                guard attributes[.type] as? FileAttributeType == .typeRegular else { throw CocoaError(.fileWriteNoPermission) }
            }
        }
        let data = try chromiumManifest(helper: helper, identifier: identifier)
        let geckoData = try JSONSerialization.data(withJSONObject: [
            "name": "io.textwarden.browser",
            "description": "TextWarden local browser connection",
            "path": helper.path,
            "type": "stdio",
            "allowed_extensions": [BrowserWire.geckoExtensionID],
        ], options: [.prettyPrinted, .sortedKeys])
        // Refresh moved/updated app paths without rewriting unchanged registration on every launch.
        for (index, manifest) in manifests.enumerated() {
            let registration = index < 2 ? data : geckoData
            if (try? Data(contentsOf: manifest)) != registration { try registration.write(to: manifest, options: .atomic) }
        }
        let identityData = Data((identifier + "\n").utf8)
        if (try? Data(contentsOf: identity)) != identityData { try identityData.write(to: identity, options: .atomic) }
        for file in [identity] + manifests {
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        }
        // Optional Vivaldi setup must never prevent the existing browser listeners from starting.
        if isInstalled("com.vivaldi.Vivaldi") {
            do {
                try writeVivaldiManifest(data, support: support)
            } catch {
                Logger.warning("Could not register Vivaldi browser extension: \(error.localizedDescription)", category: Logger.general)
            }
        }
    }

    static func registerVivaldi(support: URL = applicationSupport, app: URL = Bundle.main.bundleURL) throws {
        let helper = app.appendingPathComponent("Contents/MacOS/TextWardenBrowserHost")
        guard FileManager.default.isExecutableFile(atPath: helper.path) else { throw CocoaError(.fileNoSuchFile) }
        let data = try chromiumManifest(helper: helper, identifier: extensionID(in: app))
        try writeVivaldiManifest(data, support: support)
    }

    private static func chromiumManifest(helper: URL, identifier: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "name": "io.textwarden.browser",
            "description": "TextWarden local browser connection",
            "path": helper.path,
            "type": "stdio",
            "allowed_origins": ["chrome-extension://\(identifier)/"],
        ], options: [.prettyPrinted, .sortedKeys])
    }

    private static func writeVivaldiManifest(_ data: Data, support: URL) throws {
        let manager = FileManager.default
        let directory = support.appendingPathComponent("Vivaldi/NativeMessagingHosts", isDirectory: true)
        if let attributes = try? manager.attributesOfItem(atPath: directory.path) {
            guard attributes[.type] as? FileAttributeType == .typeDirectory else { throw CocoaError(.fileWriteNoPermission) }
        }
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let manifest = directory.appendingPathComponent("io.textwarden.browser.json")
        if let attributes = try? manager.attributesOfItem(atPath: manifest.path) {
            guard attributes[.type] as? FileAttributeType == .typeRegular else { throw CocoaError(.fileWriteNoPermission) }
        }
        if (try? Data(contentsOf: manifest)) != data { try data.write(to: manifest, options: .atomic) }
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: manifest.path)
    }
}
