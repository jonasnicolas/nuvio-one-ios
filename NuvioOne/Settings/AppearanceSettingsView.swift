import SwiftUI

/// Settings > Appearance (ui/screens/settings/ThemeSettingsScreen.kt,
/// ThemeSettingsViewModel.kt; strings appearance_*, theme_color_*,
/// custom_theme_*): the color theme row (Custom, White and the standard
/// themes), AMOLED Mode and Pure Black Surfaces. Custom opens a single
/// color editor, as the source shows non-supporters (a solid color).
/// Not ported: the supporter themes and gradient custom themes (Nuvio
/// membership), Settings style, launcher artwork, ambient mode, font (only
/// Inter is bundled) and language (PARITY case 78).
struct AppearanceSettingsView: View {
    @ObservedObject private var store = ThemeStore.shared
    @State private var showCustomEditor = false

    var body: some View {
        Form {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(NuvioAppTheme.allCases) { theme in
                            ThemeSwatchChip(
                                theme: theme,
                                palette: store.palette(for: theme),
                                isSelected: store.theme == theme,
                                onTap: {
                                    if theme == .custom {
                                        showCustomEditor = true
                                    } else {
                                        store.theme = theme
                                    }
                                }
                            )
                        }
                    }
                    .padding(.vertical, NuvioSpacing.xs)
                }
                Toggle(isOn: $store.amoledMode) {
                    row("AMOLED Mode", "Use pure black for app backgrounds")
                }
                if store.amoledMode {
                    Toggle(isOn: $store.amoledSurfacesMode) {
                        row("Pure Black Surfaces", "Also make cards, panels, and containers pure black")
                    }
                }
            } header: {
                Text("Color Theme")
            } footer: {
                Text("Pick the accent color used across the app")
            }

            Section {
                Button("Reset to default theme") { store.reset() }
                    .disabled(store.theme == .white && !store.amoledMode
                              && store.customColor == ThemeStore.defaultCustomColor)
            }
        }
        .foregroundStyle(NuvioTheme.textPrimary)
        .scrollContentBackground(.hidden)
        .background(NuvioTheme.background)
        .tint(NuvioTheme.accent)
        .navigationTitle("Appearance")
        .toolbarBackground(NuvioTheme.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .sheet(isPresented: $showCustomEditor) {
            CustomThemeEditor(initialColor: store.customColor) { color in
                store.customColor = color
                store.theme = .custom
                showCustomEditor = false
            } onCancel: {
                showCustomEditor = false
            }
        }
    }

    private func row(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.localized)
            Text(subtitle.localized)
                .font(.footnote)
                .foregroundStyle(NuvioTheme.textSecondary)
        }
    }
}

/// ThemeSettingsScreen.kt ThemeSwatchChip: a 40 pt accent circle with a
/// check when selected, and the theme name below.
private struct ThemeSwatchChip: View {
    let theme: NuvioAppTheme
    let palette: NuvioPalette
    let isSelected: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: NuvioSpacing.sm) {
                ZStack {
                    Circle()
                        .fill(Color(hex: palette.secondary))
                        .frame(width: 40, height: 40)
                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(Color(hex: palette.onSecondary))
                    } else if theme == .custom {
                        Image(systemName: "paintpalette")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color(hex: palette.onSecondary))
                    }
                }
                Text(theme.displayName)
                    .font(.caption)
                    .lineLimit(1)
                    .foregroundStyle(isSelected ? NuvioTheme.textPrimary : NuvioTheme.textSecondary)
            }
            .frame(width: 80)
            .padding(.vertical, NuvioSpacing.sm)
            .background(
                RoundedRectangle(cornerRadius: 18)
                    .stroke(isSelected ? Color(hex: palette.focusRing) : Color.clear, lineWidth: 2)
            )
            .contentShape(RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(theme.displayName)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// CustomThemeEditor.kt, single color mode (custom_theme_solid_*): the
/// system color picker plus a hex field, a preview, and "Save theme".
private struct CustomThemeEditor: View {
    let initialColor: UInt32
    let onSave: (UInt32) -> Void
    let onCancel: () -> Void

    @State private var color: Color = .white
    @State private var hexText = ""
    @State private var loaded = false

    private var currentHex: UInt32 { ThemeColorMath.hex(from: color) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ColorPicker("Color", selection: $color, supportsOpacity: false)
                        .onChange(of: color) { _, newColor in
                            hexText = ThemeColorMath.format(ThemeColorMath.hex(from: newColor))
                        }
                    HStack {
                        Text("Hex color")
                        Spacer()
                        TextField("#RRGGBB", text: $hexText)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .onSubmit { applyHex() }
                            .frame(maxWidth: 140)
                    }
                } header: {
                    Text("Your custom color")
                } footer: {
                    Text("Choose a color for your theme. A hex code is six characters (0-9, A-F).")
                }

                Section("Preview") {
                    preview
                }
            }
            .scrollContentBackground(.hidden)
            .background(NuvioTheme.background)
            .navigationTitle("Custom")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save theme") {
                        applyHex()
                        onSave(currentHex)
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            color = Color(hex: initialColor)
            hexText = ThemeColorMath.format(initialColor)
        }
    }

    private func applyHex() {
        if let value = ThemeColorMath.parse(hexText) {
            color = Color(hex: value)
        } else {
            hexText = ThemeColorMath.format(currentHex)
        }
    }

    /// custom_theme_preview: an accent button and a focused item on the
    /// tinted background.
    private var preview: some View {
        let palette = NuvioPalette.custom(currentHex)
        return HStack(spacing: NuvioSpacing.md) {
            Text("Play")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color(hex: palette.onSecondary))
                .padding(.horizontal, NuvioSpacing.lg)
                .padding(.vertical, NuvioSpacing.sm)
                .background(Color(hex: palette.secondary), in: Capsule())
            Text("Focused Item")
                .font(.subheadline)
                .foregroundStyle(NuvioTheme.textPrimary)
                .padding(.horizontal, NuvioSpacing.lg)
                .padding(.vertical, NuvioSpacing.sm)
                .background(Color(hex: palette.focusBackground), in: RoundedRectangle(cornerRadius: NuvioRadius.md))
                .overlay(
                    RoundedRectangle(cornerRadius: NuvioRadius.md)
                        .stroke(Color(hex: palette.focusRing), lineWidth: 2)
                )
            Spacer(minLength: 0)
        }
        .padding(NuvioSpacing.md)
        .background(Color(hex: palette.backgroundCard), in: RoundedRectangle(cornerRadius: NuvioRadius.lg))
    }
}
