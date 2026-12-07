//
//  PreferencesTextFields.swift
//  TextWarden
//
//  Native macOS text field wrappers for use in preferences UI.
//

import AppKit
import SwiftUI

// MARK: - Native macOS Text Field (left-aligned)

/// A native macOS text field wrapper for SwiftUI with left-aligned text
struct LeftAlignedTextField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String = ""
    var onSubmit: (() -> Void)?

    func makeNSView(context: Context) -> NSTextField {
        let textField = NSTextField()
        textField.placeholderString = DisplayLanguage.text(placeholder, in: context.environment.locale.identifier)
        textField.delegate = context.coordinator
        textField.bezelStyle = .roundedBezel
        textField.focusRingType = .exterior
        textField.alignment = .left
        textField.lineBreakMode = .byTruncatingTail
        return textField
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        nsView.placeholderString = DisplayLanguage.text(placeholder, in: context.environment.locale.identifier)
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, onSubmit: onSubmit)
    }

    class Coordinator: NSObject, NSTextFieldDelegate {
        @Binding var text: String
        var onSubmit: (() -> Void)?

        init(text: Binding<String>, onSubmit: (() -> Void)?) {
            _text = text
            self.onSubmit = onSubmit
        }

        func controlTextDidChange(_ obj: Notification) {
            if let textField = obj.object as? NSTextField {
                text = textField.stringValue
            }
        }

        func control(_: NSControl, textView _: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                onSubmit?()
                return true
            }
            return false
        }
    }
}

// MARK: - Native macOS Search Field

/// A native macOS search field wrapper for SwiftUI
struct SearchField: View {
    @Binding var text: String
    var placeholder: String
    var focusRequest = 0
    var onCommand: ((Selector) -> Bool)?

    var body: some View {
        NativeSearchField(text: $text, placeholder: placeholder, focusRequest: focusRequest, onCommand: onCommand)
            .controlSize(.large)
    }
}

private struct NativeSearchField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let focusRequest: Int
    let onCommand: ((Selector) -> Bool)?

    func makeNSView(context: Context) -> NSSearchField {
        let searchField = NSSearchField()
        searchField.controlSize = .large
        searchField.font = .systemFont(ofSize: NSFont.systemFontSize(for: .large))
        searchField.placeholderString = DisplayLanguage.text(placeholder, in: context.environment.locale.identifier)
        searchField.setAccessibilityLabel(DisplayLanguage.text(placeholder, in: context.environment.locale.identifier))
        searchField.delegate = context.coordinator
        searchField.bezelStyle = .roundedBezel
        searchField.focusRingType = .exterior
        return searchField
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSSearchField, context _: Context) -> CGSize? {
        CGSize(width: proposal.width ?? nsView.fittingSize.width, height: 28)
    }

    func updateNSView(_ nsView: NSSearchField, context: Context) {
        nsView.placeholderString = DisplayLanguage.text(placeholder, in: context.environment.locale.identifier)
        nsView.setAccessibilityLabel(DisplayLanguage.text(placeholder, in: context.environment.locale.identifier))
        nsView.isEnabled = context.environment.isEnabled
        context.coordinator.onCommand = onCommand
        if context.coordinator.lastFocusRequest != focusRequest {
            context.coordinator.lastFocusRequest = focusRequest
            DispatchQueue.main.async { [weak nsView] in
                guard let nsView else { return }
                nsView.window?.makeFirstResponder(nsView)
            }
        }
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    class Coordinator: NSObject, NSSearchFieldDelegate {
        @Binding var text: String
        var lastFocusRequest = 0
        var onCommand: ((Selector) -> Bool)?

        func control(_: NSControl, textView _: NSTextView, doCommandBy command: Selector) -> Bool {
            onCommand?(command) ?? false
        }

        init(text: Binding<String>) {
            _text = text
        }

        func controlTextDidChange(_ obj: Notification) {
            if let searchField = obj.object as? NSSearchField {
                text = searchField.stringValue
            }
        }
    }
}

// MARK: - Settings Copy Button

struct SettingsCopyButton: View {
    let title: LocalizedStringKey
    let value: String
    @State private var copiedAt: Date?
    @State private var failed = false

    var body: some View {
        Button {
            failed = !ClipboardManager.copy(value)
            copiedAt = failed ? nil : Date()
            AccessibilityAnnouncement.post(failed ? "Copy failed. Try again." : "Copied to clipboard.")
        } label: {
            ZStack {
                Label(title, systemImage: "doc.on.doc")
                    .opacity(copiedAt == nil && !failed ? 1 : 0)
                if copiedAt != nil {
                    Label("Copied", systemImage: "checkmark")
                } else if failed {
                    Label("Copy failed", systemImage: "exclamationmark.triangle")
                }
            }
        }
        .accessibilityLabel(title)
        .accessibilityValue(failed ? "Copy failed" : copiedAt == nil ? "" : "Copied")
        .help(Text(failed ? "Copy failed. Click to retry." : title))
        .task(id: copiedAt) {
            guard copiedAt != nil else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            copiedAt = nil
        }
    }
}
