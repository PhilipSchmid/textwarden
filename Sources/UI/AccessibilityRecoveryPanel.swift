import AppKit
import SwiftUI

/// The same panel stays open while the user switches to System Settings.
@MainActor
final class AccessibilityRecoveryPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        title = DisplayLanguage.formatted("Restore Accessibility Access")
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        let intro = AccessibilityRecoveryView(
            onClose: { [weak self] in self?.close() },
            onOpen: { [weak self] in self?.openGuide() }
        )
        present(intro)
    }

    func openGuide() {
        level = .floating
        collectionBehavior.insert(.moveToActiveSpace)
        present(AccessibilityRecoveryGuide(appURL: Bundle.main.bundleURL))
        placeGuide(beside: nil)
        orderFront(nil)
        PermissionManager.shared.openSystemSettings()

        // System Settings can still be launching when Launch Services accepts the URL.
        let initialOrigin = frame.origin
        Task { @MainActor [weak self] in
            for _ in 0 ..< 6 {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, isVisible, frame.origin == initialOrigin else { return }
                if let settings = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").first,
                   let bounds = CGWindowHelper.getFrontmostWindowBounds(for: settings.processIdentifier)
                {
                    placeGuide(beside: CoordinateMapper.toCocoaCoordinates(bounds))
                    return
                }
            }
        }
    }

    func showAccessGranted(restored: Bool = false) {
        guard isVisible else { return }
        title = restored ? DisplayLanguage.formatted("Access restored") : DisplayLanguage.formatted("Access granted")
        let topLeft = CGPoint(x: frame.minX, y: frame.maxY)
        present(VStack(alignment: .leading, spacing: 10) {
            Label {
                Text(verbatim: title)
            } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
            .font(.title2.bold())
            .accessibilityAddTraits(.isHeader)
            Text("TextWarden can now check text and apply suggestions in other apps.")
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Done") { [weak self] in self?.close() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 360, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true))
        setFrameTopLeftPoint(topLeft)
        AccessibilityAnnouncement.post("TextWarden. " + title)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self, isVisible else { return }
            close()
        }
    }

    private func present(_ view: some View) {
        let host = NSHostingView(rootView: LocalizedRoot(content: view))
        contentView = host
        setContentSize(host.fittingSize)
    }

    private func placeGuide(beside settings: CGRect?) {
        let display = settings.flatMap(CoordinateMapper.findPrimaryScreen(for:)) ?? screen ?? NSScreen.main
        guard let visible = display?.visibleFrame else { return }
        setFrameOrigin(Self.guideOrigin(size: frame.size, settings: settings, visible: visible))
    }

    static func guideOrigin(size: CGSize, settings: CGRect?, visible: CGRect) -> CGPoint {
        let area = visible.insetBy(dx: 12, dy: 12)
        let right = area.maxX - size.width
        guard let settings else { return CGPoint(x: right, y: area.maxY - size.height) }
        let x: CGFloat = if settings.maxX + 12 <= right {
            settings.maxX + 12
        } else if settings.minX - 12 - size.width >= area.minX {
            settings.minX - 12 - size.width
        } else {
            area.maxX - settings.maxX >= settings.minX - area.minX ? right : area.minX
        }
        return CGPoint(x: x, y: max(area.minY, min(settings.maxY, area.maxY) - size.height))
    }
}

private struct AccessibilityRecoveryView: View {
    let onClose: () -> Void
    let onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image("TextWardenLogo")
                .resizable()
                .scaledToFit()
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)
            Text("Resume text checking")
                .font(.title.bold())
                .accessibilityAddTraits(.isHeader)
            Text("TextWarden needs Accessibility access to check text and apply corrections in other apps. Your settings are saved.")
                .foregroundStyle(.secondary)

            HStack {
                Button("Not Now", action: onClose)
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Open System Settings…", action: onOpen)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
            .padding(.top, 6)
        }
        .padding(20)
        .frame(width: 360, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct AccessibilityRecoveryGuide: View {
    let appURL: URL

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Turn on TextWarden")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            Text("In System Settings, click the switch beside TextWarden as shown below.")
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: appURL.path))
                        .resizable()
                        .frame(width: 30, height: 30)
                    Text(verbatim: appURL.lastPathComponent)
                        .fontWeight(.medium)
                }
                .onDrag { appDragItem() }
                .accessibilityElement(children: .combine)
                .accessibilityHint("Drag this app to add it to System Settings.")
                Spacer(minLength: 0)
                PermissionSwitchDemo()
            }
            .padding(10)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 5) {
                Text("TextWarden isn’t listed?").font(.headline)
                if #available(macOS 27.3, *) {
                    Text("Click + and select TextWarden. If a file picker opens, drag the app icon above into it.")
                } else {
                    Text("Drag the app icon above into the list, or click + and choose TextWarden.")
                }
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([appURL])
                }
                .buttonStyle(.link)
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("Switch already on?").font(.headline)
                Text("Turn it off and on again. If access is still missing, remove the old entry and add this copy again.")
            }
            Divider()
            Label("Waiting for access", systemImage: "clock")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(width: 360, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    func appDragItem() -> NSItemProvider {
        NSItemProvider(object: appURL as NSURL)
    }
}

/// Illustrates the action in System Settings without changing or simulating the actual grant.
private struct PermissionSwitchDemo: View {
    private enum Phase { case idle, hover, press, release, hold }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: Phase = .idle

    var body: some View {
        let enabled = reduceMotion || phase == .release || phase == .hold
        let showPointer = !reduceMotion && phase != .idle && phase != .hold

        Capsule()
            .fill(enabled ? Color.accentColor : Color.secondary.opacity(0.35))
            .frame(width: 34, height: 20)
            .overlay(alignment: .leading) {
                Circle()
                    .fill(.white)
                    .frame(width: 16, height: 16)
                    .offset(x: enabled ? 16 : 2)
            }
            .overlay {
                Image(nsImage: NSCursor.arrow.image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 32, height: 38)
                    .scaleEffect(phase == .press ? 0.86 : 1, anchor: .topLeading)
                    .offset(x: showPointer ? 12 : -2, y: showPointer ? 12 : 16)
                    .opacity(showPointer ? 1 : 0)
            }
            .accessibilityHidden(true)
            .allowsHitTesting(false)
            .task(id: reduceMotion) {
                phase = .idle
                guard !reduceMotion else { return }
                try? await demonstrateClicks()
            }
    }

    private func demonstrateClicks() async throws {
        while !Task.isCancelled {
            try await Task.sleep(for: .seconds(1.2))
            withAnimation(.easeInOut(duration: 0.65)) { phase = .hover }
            try await Task.sleep(for: .seconds(0.9))
            withAnimation(.easeOut(duration: 0.12)) { phase = .press }
            try await Task.sleep(for: .seconds(0.25))
            withAnimation(.easeOut(duration: 0.2)) { phase = .release }
            try await Task.sleep(for: .seconds(0.65))
            withAnimation(.easeOut(duration: 0.3)) { phase = .hold }
            try await Task.sleep(for: .seconds(5))
            phase = .idle
        }
    }
}
