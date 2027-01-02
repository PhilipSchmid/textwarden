import SwiftUI

struct AppearanceSettingsView: View {
    @ObservedObject var preferences: UserPreferences

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    ForEach(UserPreferences.themeOptions, id: \.self) { theme in
                        let selected = preferences.appTheme == theme
                        Button {
                            preferences.appTheme = theme
                        } label: {
                            VStack(spacing: 6) {
                                ZStack {
                                    Image(theme == "Dark" ? "SettingsPreviewDark" : "SettingsPreviewLight")
                                        .resizable()
                                    if theme == "System" {
                                        Image("SettingsPreviewDark").resizable()
                                            .mask { HStack(spacing: 0) { Color.clear; Color.black } }
                                    }
                                }
                                .aspectRatio(2.05, contentMode: .fit)
                                // Crop the pale corners baked into the artwork before applying the card's radius.
                                .scaleEffect(1.05)
                                .clipShape(RoundedRectangle(cornerRadius: 7))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 7)
                                        .strokeBorder(selected ? Color.accentColor : .secondary.opacity(0.25), lineWidth: selected ? 3 : 1)
                                }
                                HStack(spacing: 4) {
                                    if selected { Image(systemName: "checkmark").foregroundStyle(.tint) }
                                    Text(LocalizedStringKey(theme))
                                }
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(LocalizedStringKey(theme)))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(.vertical, 4)
                .settingAnchor("Settings theme")
            } header: {
                HStack(spacing: 5) {
                    Text("Settings")
                    Text(verbatim: "·")
                    Text("Sketch Pad")
                }
            }

            Section {
                Picker("Overlay theme", selection: $preferences.overlayTheme) {
                    ForEach(UserPreferences.themeOptions, id: \.self) { theme in Text(LocalizedStringKey(theme)).tag(theme) }
                }
                .settingAnchor("Overlay theme")
            } footer: {
                Text("Applies to suggestion popovers and floating indicators.")
            }
            Section {
                Toggle("Show error underlines", isOn: $preferences.showUnderlines)
                    .help("Show wavy underlines beneath spelling and grammar errors")
                    .settingAnchor("Show error underlines")

                if preferences.showUnderlines {
                    LabeledContent("Thickness") {
                        Slider(value: $preferences.underlineThickness, in: 1 ... 5, step: 0.5)
                            .frame(maxWidth: 150)
                            .accessibilityLabel("Underline thickness")
                        Text(String(format: "%.1f pt", preferences.underlineThickness))
                            .monospacedDigit().frame(width: 45, alignment: .trailing)
                    }
                    .settingAnchor("Thickness")

                    LabeledContent("Hide when errors exceed") {
                        Slider(value: Binding(
                            get: { Double(preferences.maxErrorsForUnderlines) },
                            set: { preferences.maxErrorsForUnderlines = Int($0) }
                        ), in: 1 ... 20, step: 1)
                            .frame(maxWidth: 150)
                            .accessibilityLabel("Maximum errors for underlines")
                        Text("\(preferences.maxErrorsForUnderlines)")
                            .monospacedDigit().frame(width: 45, alignment: .trailing)
                    }
                    .settingAnchor("Hide when errors exceed")
                }

            } header: {
                Text("Underlines")
            } footer: {
                Text("Underlines appear in supported fields. Other fields use the floating indicator. Above the error limit, only the indicator appears.")
            }

            Section {
                Picker("Position:", selection: $preferences.suggestionPosition) {
                    ForEach(UserPreferences.suggestionPositions, id: \.self) { position in
                        Text(LocalizedStringKey(position)).tag(position)
                    }
                }
                .help("Choose where suggestion popovers appear relative to text")
                .settingAnchor("Popover position")

                Toggle("Show on hover", isOn: $preferences.enableHoverPopover)
                    .help("Automatically show suggestions when hovering over underlines or the error indicator")
                    .settingAnchor("Show on hover")

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Text size:")
                        Spacer()
                        Text(String(format: "%.0fpt", preferences.suggestionTextSize))
                            .foregroundColor(.secondary)
                    }
                    Slider(value: $preferences.suggestionTextSize, in: 10.0 ... 20.0, step: 1.0)
                }
                .settingAnchor("Text size")

                Text("Position: Where the popover appears (Auto adjusts based on screen space). Show on hover: When disabled, click underlines or the indicator to show suggestions.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            } header: {
                Text("Suggestion Popover")
            }
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("Default position:", selection: $preferences.indicatorPosition) {
                        ForEach(UserPreferences.indicatorPositions, id: \.self) { position in
                            Text(LocalizedStringKey(position)).tag(position)
                        }
                    }
                    .help("Choose the default position for new applications. Drag the indicator to customize per-app positions.")

                    Text("Default position for the floating indicator. You can drag it to any position along the window border, and positions are remembered per application.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .settingAnchor("Default indicator position")

                Toggle(isOn: $preferences.alwaysShowCapsule) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Always show indicator")
                        Text("Show even when there are no issues, displaying a green checkmark as confirmation")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                .toggleStyle(.switch)
                .settingAnchor("Always show indicator")

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Hover delay:")
                        Spacer()
                        Text("\(preferences.popoverHoverDelayMs) ms")
                            .monospacedDigit()
                            .foregroundColor(.secondary)
                    }
                    Slider(
                        value: Binding(
                            get: { Double(preferences.popoverHoverDelayMs) },
                            set: { preferences.popoverHoverDelayMs = Int($0) }
                        ),
                        in: 0 ... 1000,
                        step: 50
                    )
                    Text("Delay before showing the suggestion popover when hovering over the indicator. Set to 0 for instant display.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .settingAnchor("Hover delay")
                .help("Time to wait before showing the suggestion popover when hovering over the indicator. 0 = instant.")
            } header: {
                Text("Indicator")
                    .font(.headline)
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .padding(.horizontal, 8)
    }
}
