import AppKit
import SwiftUI

/// The same panel stays open while the user switches to System Settings.
@MainActor
final class AccessibilityRecoveryPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        title = "Restore Accessibility Access"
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

    private func present(_ view: some View) {
        let host = NSHostingView(rootView: view)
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
            Text("In System Settings, open Privacy & Security → Accessibility and allow TextWarden.")
                .foregroundStyle(.secondary)
            Divider()
            DisclosureGroup("TextWarden isn’t listed") {
                VStack(alignment: .leading, spacing: 8) {
                    if #available(macOS 27.3, *) {
                        Text("Click + and select TextWarden. If a file picker opens, you can drag this icon into it to select the running app.")
                    } else {
                        Text("Drag this app icon into the Accessibility list, or click + and choose this copy of TextWarden.")
                    }
                    HStack(spacing: 10) {
                        HStack {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: appURL.path))
                                .resizable()
                                .frame(width: 36, height: 36)
                            Text(verbatim: appURL.lastPathComponent)
                                .fontWeight(.medium)
                        }
                        .onDrag { appDragItem() }
                        Spacer()
                        Button("Show in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([appURL])
                        }
                        .buttonStyle(.link)
                    }
                    .padding(8)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                }
                .padding(.top, 6)
            }
            DisclosureGroup("TextWarden is already enabled") {
                Text("Turn TextWarden off and on again. If access is still missing, remove its entry and use + to add the running app again.")
                    .padding(.top, 6)
            }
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
