import AppKit
import SafariServices
import SwiftUI

struct BrowserSettingsView: View {
    @ObservedObject private var integration = BrowserIntegration.shared
    @State private var chromeURL: URL?
    @State private var braveURL: URL?
    @State private var safariURL: URL?
    @State private var firefoxURL: URL?
    @State private var zenURL: URL?
    @State private var vivaldiURL: URL?
    @State private var showingSetup: BrowserExtensionSetup?

    var body: some View {
        Form {
            Section {
                browserRow("com.google.Chrome", name: "Google Chrome", browserURL: chromeURL)
                browserRow("com.brave.Browser", name: "Brave", browserURL: braveURL)
                browserRow("org.mozilla.firefox", name: "Firefox", browserURL: firefoxURL)
                browserRow("app.zen-browser.zen", name: "Zen", browserURL: zenURL)
                browserRow("com.apple.Safari", name: "Safari", browserURL: safariURL)
                if let vivaldiURL {
                    browserRow("com.vivaldi.Vivaldi", name: "Vivaldi", browserURL: vivaldiURL)
                }
            } header: {
                Text("Browsers")
            } footer: {
                Text("Install the extension for each browser where you want TextWarden to check your writing.")
            }

            if !integration.isListening {
                LabeledContent {
                    Button("Try Again") { integration.start() }
                } label: {
                    Text("Browser connection unavailable")
                    Text("Try again, or reinstall TextWarden if the problem continues.")
                }
            }

            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Website Rules")
                        Text("Manage pages and websites where checking is paused.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Manage Websites…") { PreferencesWindowController.shared.selectTab(.websites) }
                        .buttonStyle(.bordered)
                }
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Application Settings")
                        Text("Pause checking for an entire browser.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Manage Applications…") { PreferencesWindowController.shared.selectTab(.applications) }
                        .buttonStyle(.bordered)
                }
            } header: {
                Text("Checking Preferences")
                    .font(.headline)
            } footer: {
                Text("For quick page controls, click the TextWarden extension in your browser’s toolbar.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding()
        .sheet(item: $showingSetup) { browser in
            BrowserExtensionSetupView(browser: browser)
        }
        .onAppear { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }

    private func browserRow(_ bundleID: String, name: String, browserURL: URL?) -> some View {
        let connected = integration.connectedBrowsers.contains(bundleID)
        return HStack(spacing: 12) {
            browserIcon(browserURL)
            VStack(alignment: .leading, spacing: 3) {
                Text(name).fontWeight(.medium)
                if connected {
                    Label("Connected", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green).font(.caption)
                } else {
                    Text(browserURL == nil ? "Browser not installed" : "Not connected")
                        .foregroundStyle(.secondary).font(.caption)
                }
            }
            Spacer()
            if browserURL != nil {
                Button(connected ? "Manage Extension…" : "Install Extension…") {
                    showingSetup = BrowserExtensionSetup(id: bundleID, name: name)
                }
                .accessibilityLabel("\(connected ? "Manage" : "Install") extension for \(name)")
            }
        }
        .padding(.vertical, 2)
        .settingAnchor(name)
    }

    private func browserIcon(_ url: URL?) -> some View {
        Group {
            if let url {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable()
            } else {
                Image(systemName: "globe")
                    .resizable()
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 32, height: 32)
        .accessibilityHidden(true)
    }

    private func refresh() {
        chromeURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome")
        braveURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.brave.Browser")
        safariURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari")
        firefoxURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "org.mozilla.firefox")
        vivaldiURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.vivaldi.Vivaldi")
        zenURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "app.zen-browser.zen")
    }
}

private struct BrowserExtensionSetup: Identifiable {
    let id: String
    let name: String
}

private struct BrowserExtensionSetupView: View {
    let browser: BrowserExtensionSetup
    @Environment(\.dismiss) private var dismiss
    @State private var feedback: String?

    private var bundleID: String {
        browser.id
    }

    private var name: String {
        browser.name
    }

    var body: some View {
        let isSafari = bundleID == "com.apple.Safari"
        let isGecko = ["org.mozilla.firefox", "app.zen-browser.zen"].contains(bundleID)
        let signedExtension = isGecko ? BrowserSetup.signedFirefoxExtension() : nil
        let address = ["com.google.Chrome": "chrome://extensions", "com.brave.Browser": "brave://extensions"][bundleID]

        VStack(alignment: .leading, spacing: 16) {
            Text("\(name) extension").font(.title2.bold())

            if isSafari {
                Text("TextWarden is included with the Mac app. Enable it in Safari Settings under Extensions.")
                Button("Open Safari Extensions") { openExtensions(bundleID) }
            } else if let signedExtension {
                Text("Install the bundled Mozilla-signed extension, then approve the installation in \(name).")
                HStack {
                    Button("Install in \(name)") { install(signedExtension, in: bundleID, name: name) }
                    Button("Open Extensions") { openExtensions(bundleID) }
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. Open the extensions page").font(.headline)
                    if let address {
                        Text("Paste \(address) into \(name)’s address bar and press Return.")
                        Button("Copy Extensions Address") {
                            let pasteboard = NSPasteboard.general
                            pasteboard.clearContents()
                            feedback = pasteboard.setString(address, forType: .string)
                                ? "Copied \(address)." : "Could not copy \(address)."
                        }
                    } else {
                        Button("Open \(name) Extensions") { openExtensions(bundleID, temporary: isGecko) }
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("2. Load the bundled extension").font(.headline)
                    Text(isGecko
                        ? "Choose Load Temporary Add-on and select manifest.json from the extension folder. Repeat after restarting \(name), or install a TextWarden release for a signed extension."
                        : "Turn on Developer mode and choose Load unpacked. Drag the BrowserExtension folder from Finder into the chooser, then confirm.")
                    Button("Open Extension Folder") {
                        guard let folder = BrowserSetup.extensionFolder(for: bundleID),
                              FileManager.default.isReadableFile(atPath: folder.appendingPathComponent("manifest.json").path)
                        else {
                            feedback = "The extension is missing from this build. Reinstall TextWarden."
                            return
                        }
                        feedback = NSWorkspace.shared.open(folder) ? nil : "Finder could not open \(folder.path)."
                    }
                }
            }
            if let feedback { Text(feedback).font(.callout).textSelection(.enabled) }
            Divider()
            Text(bundleID == "app.zen-browser.zen"
                ? "Keep TextWarden running. On a web page, open the settings icon in Zen’s address bar, click the TextWarden feather, then click a text field."
                : "Keep TextWarden running. On a web page, click TextWarden in \(name)’s toolbar, then click a text field.")
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .frame(width: 460)
        .onExitCommand { dismiss() }
        .task {
            guard BrowserSetup.hostDirectories[bundleID] != nil else { return }
            do {
                try await Task.detached(priority: .userInitiated) { try BrowserSetup.registerHost(for: browser.id) }.value
            } catch {
                guard !Task.isCancelled else { return }
                feedback = "Could not configure \(name)’s connection: \(error.localizedDescription)"
            }
        }
    }

    private func install(_ extensionURL: URL, in bundleID: String, name: String) {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            feedback = "Could not find \(name)."
            return
        }
        NSWorkspace.shared.open([extensionURL], withApplicationAt: app, configuration: .init()) { _, error in
            Task { @MainActor in
                feedback = error.map { "Could not open the extension: \($0.localizedDescription)" }
                    ?? "Approve the TextWarden extension installation in \(name)."
            }
        }
    }

    private func openExtensions(_ bundleID: String, temporary: Bool = false) {
        feedback = nil
        if bundleID == "com.apple.Safari" {
            SFSafariApplication.showPreferencesForExtension(withIdentifier: BrowserWire.safariExtensionID) { error in
                if error != nil { Task { @MainActor in feedback = "Open Safari → Settings → Extensions to enable TextWarden." } }
            }
            return
        }
        let address = bundleID == "com.vivaldi.Vivaldi" ? "vivaldi://extensions"
            : temporary ? "about:debugging#/runtime/this-firefox" : "about:addons"
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
              let url = URL(string: address) else { return }
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: .init()) { _, error in
            if let error {
                Task { @MainActor in feedback = "Could not open the browser: \(error.localizedDescription)" }
            }
        }
    }
}
