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
        textField.placeholderString = placeholder
        textField.delegate = context.coordinator
        textField.bezelStyle = .roundedBezel
        textField.focusRingType = .exterior
        textField.alignment = .left
        textField.lineBreakMode = .byTruncatingTail
        return textField
    }

    func updateNSView(_ nsView: NSTextField, context _: Context) {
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
struct SearchField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String = "Search..."
    var controlSize: NSControl.ControlSize = .regular
    var focusRequest = 0
    var onCommand: ((Selector) -> Bool)?

    func makeNSView(context: Context) -> NSSearchField {
        let searchField = NSSearchField()
        searchField.controlSize = controlSize
        searchField.font = .systemFont(ofSize: NSFont.systemFontSize(for: controlSize))
        searchField.placeholderString = placeholder
        searchField.delegate = context.coordinator
        searchField.bezelStyle = .roundedBezel
        searchField.focusRingType = .exterior
        return searchField
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView _: NSSearchField, context _: Context) -> CGSize? {
        guard controlSize == .large, let width = proposal.width, let height = proposal.height else { return nil }
        return CGSize(width: width, height: height)
    }

    func updateNSView(_ nsView: NSSearchField, context: Context) {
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
