import SwiftUI

// MARK: - Color & Theme Helpers

struct ArivaAccentPreset: Identifiable, Hashable {
    let id: String
    let pl: String
    let en: String
    let hex: String
}

let arivaAccentPresets: [ArivaAccentPreset] = [
    .init(id: "ocean", pl: "Ocean", en: "Ocean", hex: "#0A84FF"),
    .init(id: "indigo", pl: "Indygo", en: "Indigo", hex: "#5E5CE6"),
    .init(id: "emerald", pl: "Szmaragd", en: "Emerald", hex: "#10B981"),
    .init(id: "rose", pl: "Róż", en: "Rose", hex: "#F43F5E"),
    .init(id: "amber", pl: "Bursztyn", en: "Amber", hex: "#F59E0B"),
    .init(id: "graphite", pl: "Grafit", en: "Graphite", hex: "#64748B"),
]

extension Color {
    init(arivaHex hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let r, g, b: Double
        if cleaned.count == 6 {
            r = Double((value >> 16) & 0xFF) / 255.0
            g = Double((value >> 8) & 0xFF) / 255.0
            b = Double(value & 0xFF) / 255.0
        } else {
            r = 10.0 / 255.0
            g = 132.0 / 255.0
            b = 255.0 / 255.0
        }
        self.init(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
    }

    func arivaHexString() -> String {
        let ui = UIColor(self)
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(round(r * 255)), Int(round(g * 255)), Int(round(b * 255)))
    }
}

// MARK: - iOS 26 Liquid Glass Surfaces

@available(iOS 16.0, *)
struct ArivaGlassCanvas: View {
    @EnvironmentObject var model: ArivaModel
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            (colorScheme == .dark
                ? Color(red: 0.03, green: 0.04, blue: 0.07)
                : Color(red: 0.945, green: 0.955, blue: 0.975))
            RadialGradient(
                colors: [
                    model.accentColor.opacity(colorScheme == .dark ? 0.24 : 0.16),
                    .clear
                ],
                center: .topLeading,
                startRadius: 20,
                endRadius: 420
            )
            RadialGradient(
                colors: [
                    model.accentColor.opacity(colorScheme == .dark ? 0.12 : 0.09),
                    .clear
                ],
                center: .bottomTrailing,
                startRadius: 20,
                endRadius: 360
            )
        }
        .ignoresSafeArea()
    }
}

@available(iOS 16.0, *)
struct ArivaGlassCardModifier: ViewModifier {
    @EnvironmentObject var model: ArivaModel
    @Environment(\.colorScheme) private var colorScheme
    var cornerRadius: CGFloat = 24
    var padding: CGFloat = 16

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let borderTop = colorScheme == .dark ? Color.white.opacity(0.18) : Color.white.opacity(0.85)
        let borderBottom = colorScheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.06)
        let tintOpacity = colorScheme == .dark ? model.glassOpacityDark * 0.22 : model.glassOpacityLight * 0.35

        content
            .padding(padding)
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(
                        (colorScheme == .dark ? Color(red: 0.07, green: 0.10, blue: 0.16) : Color.white)
                            .opacity(tintOpacity)
                    )
                }
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [borderTop, borderBottom],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
            }
            .shadow(
                color: colorScheme == .dark ? .black.opacity(0.45) : .black.opacity(0.07),
                radius: 18,
                x: 0,
                y: 8
            )
    }
}

@available(iOS 16.0, *)
extension View {
    func arivaGlassCard(cornerRadius: CGFloat = 24, padding: CGFloat = 16) -> some View {
        modifier(ArivaGlassCardModifier(cornerRadius: cornerRadius, padding: padding))
    }
}

@available(iOS 16.0, *)
struct ArivaAccentButtonStyle: ButtonStyle {
    var color: Color
    var fullWidth: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundColor(.white)
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: 42)
            .background {
                Capsule()
                    .fill(color)
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
                    )
            }
            .shadow(color: color.opacity(0.35), radius: 10, x: 0, y: 5)
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .opacity(configuration.isPressed ? 0.92 : 1.0)
            .animation(.spring(response: 0.25, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

@available(iOS 16.0, *)
struct ArivaGlassButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme
    var fullWidth: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.medium))
            .foregroundColor(colorScheme == .dark ? .white : .primary)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: 42)
            .background {
                Capsule()
                    .fill(.thinMaterial)
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.16 : 0.72), lineWidth: 1)
                    )
            }
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .animation(.spring(response: 0.25, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

@available(iOS 16.0, *)
struct ArivaThemeToggleButton: View {
    @EnvironmentObject var model: ArivaModel
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button {
            model.toggleDarkMode(currentScheme: colorScheme)
        } label: {
            Image(systemName: colorScheme == .dark ? "sun.max.fill" : "moon.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(colorScheme == .dark ? model.accentColor : .primary)
                .frame(width: 34, height: 34)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(
                    Circle().strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.18 : 0.7), lineWidth: 1)
                )
        }
        .accessibilityLabel(model.tr("Przełącz tryb ciemny", "Toggle dark mode"))
    }
}

@available(iOS 16.0, *)
struct ArivaSegmentedLens<Value: Hashable>: View {
    @EnvironmentObject var model: ArivaModel
    @Environment(\.colorScheme) private var colorScheme
    let options: [(value: Value, title: String, icon: String?)]
    @Binding var selection: Value
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                let isSelected = selection == option.value
                Button {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.8)) {
                        selection = option.value
                    }
                } label: {
                    HStack(spacing: 5) {
                        if let icon = option.icon {
                            Image(systemName: icon)
                                .font(.caption.weight(.semibold))
                        }
                        Text(option.title)
                            .font(.caption.weight(isSelected ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .foregroundColor(
                        isSelected
                            ? (colorScheme == .dark ? .white : .primary)
                            : .secondary
                    )
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(
                                    colorScheme == .dark
                                        ? model.accentColor.opacity(0.32)
                                        : Color.white.opacity(0.92)
                                )
                                .overlay(
                                    Capsule()
                                        .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.22 : 1.0), lineWidth: 1)
                                )
                                .shadow(color: model.accentColor.opacity(0.18), radius: 6, x: 0, y: 2)
                                .matchedGeometryEffect(id: "arivaLens", in: namespace)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background {
            Capsule()
                .fill(.ultraThinMaterial)
                .overlay(
                    Capsule()
                        .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.12 : 0.6), lineWidth: 1)
                )
        }
    }
}

// MARK: - Root Overlays & Sheets

/// Postęp i okna ArivaStore, wspólne dla wszystkich zakładek.
@available(iOS 16.0, *)
struct ArivaOverlays: ViewModifier {
    @EnvironmentObject var model: ArivaModel

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if let busy = model.busy {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            ProgressView()
                                .tint(model.accentColor)
                            Text(busy)
                                .font(.subheadline.weight(.medium))
                                .lineLimit(1)
                            Spacer()
                            if let progress = model.progress {
                                Text("\(Int(round(progress * 100)))%")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if let progress = model.progress {
                            ProgressView(value: progress)
                                .tint(model.accentColor)
                        }
                    }
                    .arivaGlassCard(cornerRadius: 20, padding: 14)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.34, dampingFraction: 0.82), value: model.busy != nil)
            .background {
                Color.clear.alert("ArivaStore", isPresented: Binding(
                    get: { model.message != nil },
                    set: { if !$0 { model.message = nil } })
                ) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(model.message ?? "")
                }
            }
            .modifier(ArivaSheetsA())
            .modifier(ArivaSheetsB())
    }
}

@available(iOS 16.0, *)
struct ArivaP12ExportView: View {
    @EnvironmentObject var model: ArivaModel
    let export: ArivaP12Export
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                ArivaGlassCanvas()
                Form {
                    Section {
                        ShareLink(item: export.url) {
                            Label(
                                model.tr("Zapisz / udostępnij ArivaStore.p12", "Save / share ArivaStore.p12"),
                                systemImage: "square.and.arrow.up"
                            )
                        }
                    } footer: {
                        Text(model.tr(
                            "Plik jest ważny, dopóki certyfikat nie wygaśnie lub nie zostanie unieważniony. Nie udostępniaj go nikomu: pozwala podpisywać aplikacje Twoim kontem.",
                            "This file stays valid until the certificate expires or is revoked. Do not share it — it allows signing apps with your account."
                        ))
                    }
                    Section {
                        Text(export.password).font(.body.monospaced()).textSelection(.enabled)
                        Button(model.tr("Kopiuj hasło", "Copy password")) {
                            UIPasteboard.general.string = export.password
                        }
                    } header: {
                        Text(model.tr("Hasło do pliku", "File password"))
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle(model.tr("Podpis .p12", ".p12 Signature"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(model.tr("Gotowe", "Done")) { dismiss() }
                }
            }
        }
    }
}

@available(iOS 16.0, *)
private struct ArivaSheetsA: ViewModifier {
    @EnvironmentObject var model: ArivaModel
    func body(content: Content) -> some View {
        content
            .background {
                Color.clear.sheet(item: $model.twoFactor) { request in
                    ArivaTwoFactorView(request: request)
                }
            }
            .background {
                Color.clear.sheet(item: $model.certificateChoice) { request in
                    ArivaCertificateView(request: request)
                }
            }
            .background {
                Color.clear.sheet(item: $model.targetChoice) { choice in
                    ArivaTargetChoiceView(choice: choice)
                }
            }
    }
}

@available(iOS 16.0, *)
private struct ArivaSheetsB: ViewModifier {
    @EnvironmentObject var model: ArivaModel
    func body(content: Content) -> some View {
        content
            .background {
                Color.clear.sheet(item: $model.exportedP12) { export in
                    ArivaP12ExportView(export: export)
                }
            }
            .background {
                Color.clear.sheet(item: $model.pending) { item in
                    ArivaOptionsView(item: item, memoryLimit: model.increasedMemoryLimit)
                }
            }
    }
}
