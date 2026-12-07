//
//  GeneralPreferencesView.swift
//  TextWarden
//
//  General checking, login, and permission settings.
//

import LaunchAtLogin
import SwiftUI

// MARK: - General Preferences

struct GeneralPreferencesView: View {
    @ObservedObject var preferences: UserPreferences
    @ObservedObject private var permissionManager = PermissionManager.shared

    var body: some View {
        Form {
            Section {
                DisplayLanguagePicker().settingAnchor("Display language")
            } footer: {
                Text(DisplayLanguagePicker.proofreadingHint)
            }

            // MARK: Application Settings Group

            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("TextWarden status", selection: $preferences.pauseDuration) {
                        ForEach(PauseDuration.allCases, id: \.self) { duration in
                            Text(LocalizedStringKey(duration.rawValue)).tag(duration)
                        }
                    }
                    .help("Resume or pause automatic grammar and style suggestions across apps")

                    if let until = preferences.pausedUntil, preferences.pauseDuration != .active {
                        Text("Will resume at \(until.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: DisplayLanguage.formattingLocale)))")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                .settingAnchor("TextWarden status")

                LaunchAtLogin.Toggle { Text("Launch at login") }
                    .settingAnchor("Launch at login")
            } header: {
                Text("Text checking")
            }

            Section("Permissions") {
                VStack(alignment: .leading, spacing: 6) {
                    LabeledContent("Accessibility") {
                        Label {
                            Text(permissionManager.isPermissionGranted ? "Granted" : "Permission needed")
                        } icon: {
                            Image(systemName: permissionManager.isPermissionGranted ? "checkmark.circle.fill" : "exclamationmark.circle")
                                .foregroundStyle(permissionManager.isPermissionGranted ? Color.green : Color.orange)
                        }
                        .font(.callout)
                        .labelStyle(.titleAndIcon)
                    }

                    Text("Allows TextWarden to read editable text and apply suggestions in other apps.")
                        .font(.callout)
                        .foregroundStyle(.secondary)

                    Button("Open Accessibility Settings…") {
                        NSApp.sendAction(#selector(AppDelegate.openAccessibilitySettingsWithGuide), to: nil, from: nil)
                    }
                    .buttonStyle(.link)

                    if !permissionManager.isPermissionGranted {
                        Button("Request Permission…") {
                            NSApp.sendAction(#selector(AppDelegate.requestAccessibilityPermission), to: nil, from: nil)
                        }
                    }
                }
                .settingAnchor("Accessibility")
            }
        }
        .formStyle(.grouped)
        .padding()
    }
}
