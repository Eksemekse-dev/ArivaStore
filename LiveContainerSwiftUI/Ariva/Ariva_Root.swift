import SwiftUI
import UniformTypeIdentifiers

// MARK: - Kolory

extension Color {
    init(arivaHex hex: String) {
        var value: UInt64 = 0
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        if cleaned.count != 6 || !Scanner(string: cleaned).scanHexInt64(&value) { value = 0x0A84FF }
        self.init(.sRGB,
                  red: Double((value >> 16) & 0xFF) / 255,
                  green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255,
                  opacity: 1)
    }

    var arivaHex: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ x: CGFloat) -> Int { Int((min(max(x, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b))
    }

    static let arivaInk = Color(UIColor { $0.userInterfaceStyle == .dark
        ? .white : UIColor(red: 0.06, green: 0.09, blue: 0.16, alpha: 1) })
    static let arivaMuted = Color(UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(white: 0.66, alpha: 1) : UIColor(red: 0.37, green: 0.44, blue: 0.55, alpha: 1) })
    static let arivaLine = Color.primary.opacity(0.08)
}

// MARK: - Tło i karty

struct ArivaCanvas: View {
    @EnvironmentObject var model: ArivaModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            scheme == .dark
                ? Color(red: 0.04, green: 0.05, blue: 0.08)
                : Color(red: 0.945, green: 0.95, blue: 0.965)
            LinearGradient(colors: [model.accentColor.opacity(scheme == .dark ? 0.22 : 0.12), .clear],
                           startPoint: .top, endPoint: .center)
        }
        .ignoresSafeArea()
    }
}

/// Powierzchnia „Liquid Glass”: rozmycie, jasny brzeg i miękki cień.
struct ArivaGlass: ViewModifier {
    @EnvironmentObject var model: ArivaModel
    @Environment(\.colorScheme) private var scheme
    let radius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let dark = scheme == .dark
        let tint = dark ? Color(red: 0.09, green: 0.11, blue: 0.17) : Color.white
        let opacity = dark ? model.glassOpacityDark : model.glassOpacityLight
        return content
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(tint.opacity(opacity))
                }
                .shadow(color: .black.opacity(dark ? 0.4 : 0.07), radius: 16, y: 8)
            }
            .overlay { shape.strokeBorder(Color.white.opacity(dark ? 0.12 : 0.85), lineWidth: 1) }
    }
}

extension View {
    func arivaGlass(_ radius: CGFloat = 30) -> some View { modifier(ArivaGlass(radius: radius)) }

    /// Duża karta sekcji jak w projekcie.
    func arivaCard(padding: CGFloat = 22) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .arivaGlass(30)
    }
}

struct ArivaTitle: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 34, weight: .bold)).foregroundColor(.arivaInk)
            Text(subtitle).font(.system(size: 15)).foregroundColor(.arivaMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ArivaCardTitle: View {
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 19, weight: .bold)).foregroundColor(.arivaInk)
            if let subtitle {
                Text(subtitle).font(.system(size: 13)).foregroundColor(.arivaMuted)
            }
        }
    }
}

// MARK: - Przyciski i przełączniki

/// Kapsułka: wypełniona kolorem akcentu albo szklana.
struct ArivaPillStyle: ButtonStyle {
    var filled = false
    var wide = false

    func makeBody(configuration: Configuration) -> some View {
        ArivaPill(configuration: configuration, filled: filled, wide: wide)
    }
}

/// Osobny widok, bo sam ButtonStyle nie odświeża @EnvironmentObject.
private struct ArivaPill: View {
    @EnvironmentObject var model: ArivaModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled
    let configuration: ButtonStyle.Configuration
    let filled: Bool
    let wide: Bool

    var body: some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundColor(filled ? .white : .arivaInk)
            .padding(.horizontal, 18)
            .frame(maxWidth: wide ? .infinity : nil, minHeight: 44)
            .background {
                if filled {
                    Capsule().fill(model.accentColor)
                        .shadow(color: model.accentColor.opacity(0.3), radius: 10, y: 6)
                } else {
                    Capsule().fill(Color.white.opacity(scheme == .dark ? 0.08 : 0.7))
                }
            }
            .overlay { Capsule().strokeBorder(Color.white.opacity(scheme == .dark ? 0.14 : 0.8)) }
            .opacity(enabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// Segmenty z przesuwającą się „soczewką”.
struct ArivaSegments<Value: Hashable>: View {
    @Environment(\.colorScheme) var scheme
    let options: [(value: Value, title: String, icon: String?)]
    @Binding var selection: Value
    @Namespace var lens

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options.map(\.value), id: \.self) { value in segment(value) }
        }
        .padding(4)
        .background { Capsule().fill(Color.white.opacity(scheme == .dark ? 0.05 : 0.45)) }
        .overlay { Capsule().strokeBorder(Color.arivaLine) }
    }

    @ViewBuilder
    private func segment(_ value: Value) -> some View {
        if let option = options.first(where: { $0.value == value }) {
            Button {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) { selection = value }
            } label: {
                HStack(spacing: 5) {
                    if let icon = option.icon { Image(systemName: icon) }
                    Text(option.title).lineLimit(1).minimumScaleFactor(0.8)
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(selection == value ? .arivaInk : .arivaMuted)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background {
                    if selection == value {
                        Capsule().fill(Color.white.opacity(scheme == .dark ? 0.16 : 0.95))
                            .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
                            .matchedGeometryEffect(id: "lens", in: lens)
                    }
                }
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
    }
}

/// Pole tekstowe w zaokrąglonej ramce.
struct ArivaFieldStyle: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .font(.system(size: 15))
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .background {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.white.opacity(scheme == .dark ? 0.05 : 0.5))
            }
            .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.arivaLine) }
    }
}

extension View {
    func arivaField() -> some View { modifier(ArivaFieldStyle()) }
}

// MARK: - Nagłówek i pasek zakładek

struct ArivaLogo: View {
    var body: some View {
        Group {
            if let image = Self.appIcon {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                LinearGradient(colors: [Color(red: 0.05, green: 0.1, blue: 0.28), Color(red: 0.1, green: 0.2, blue: 0.45)],
                               startPoint: .top, endPoint: .bottom)
                    .overlay { Image(systemName: "paperplane.fill").foregroundColor(.white) }
            }
        }
        .frame(width: 42, height: 42)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private static var appIcon: UIImage? {
        let icons = Bundle.main.infoDictionary?["CFBundleIcons"] as? [String: Any]
        let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
        let files = primary?["CFBundleIconFiles"] as? [String]
        return files?.last.flatMap { UIImage(named: $0) }
    }
}

@available(iOS 16.0, *)
struct ArivaHeader: View {
    @EnvironmentObject var model: ArivaModel
    @Environment(\.colorScheme) private var scheme
    @State private var importing = false

    var body: some View {
        HStack(spacing: 10) {
            ArivaLogo()
            Text("Ariva Store")
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(.arivaInk)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 4)
            Button {
                model.toggleDarkMode(currentScheme: scheme)
            } label: {
                Image(systemName: scheme == .dark ? "sun.max" : "moon")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundColor(.arivaInk)
                    .frame(width: 44, height: 44)
                    .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.arivaLine) }
            }
            .accessibilityLabel(model.tr("Przełącz tryb ciemny", "Toggle dark mode"))
            Button {
                importing = true
            } label: {
                Label(model.tr("Zainstaluj .ipa", "Install .ipa"), systemImage: "square.and.arrow.up")
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                    .foregroundColor(.white)
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .background(model.accentColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .shadow(color: model.accentColor.opacity(0.35), radius: 10, y: 6)
            }
            .disabled(model.busy != nil)
        }
        .padding(12)
        .arivaGlass(26)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .fileImporter(isPresented: $importing,
                      allowedContentTypes: [UTType(filenameExtension: "ipa") ?? .data]) { result in
            if case .success(let url) = result { model.installFile(url) }
        }
    }
}

@available(iOS 16.0, *)
struct ArivaTabBar: View {
    @EnvironmentObject var model: ArivaModel
    @EnvironmentObject var sharedModel: SharedModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 4) {
            item(.ariva, model.tr("Sklep", "Store"), "bag")
            item(.install, model.tr("Biblioteka", "Library"), "square.grid.2x2")
            item(.jit, "JIT", "bolt")
            item(.arivaMore, model.tr("Ustawienia", "Settings"), "gearshape")
        }
        .padding(8)
        .arivaGlass(36)
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
    }

    private func item(_ tab: LCTabIdentifier, _ title: String, _ icon: String) -> some View {
        // Lista silnika LiveContainer (.apps) należy do Biblioteki.
        let selected = sharedModel.selectedTab == tab || (tab == .install && sharedModel.selectedTab == .apps)
        return Button {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) { sharedModel.selectedTab = tab }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 20, weight: .medium))
                Text(title).font(.system(size: 11, weight: .semibold)).lineLimit(1)
            }
            .foregroundColor(selected ? model.accentColor : .arivaMuted)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background {
                if selected {
                    Capsule().fill(Color.white.opacity(scheme == .dark ? 0.12 : 0.95))
                        .shadow(color: model.accentColor.opacity(0.18), radius: 8, y: 3)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Wspólny układ ekranu: przewijana treść pod nagłówkiem i nad paskiem zakładek.
@available(iOS 16.0, *)
struct ArivaScreen<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        ZStack {
            ArivaCanvas()
            ScrollView {
                VStack(spacing: 18) { content() }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .safeAreaInset(edge: .top, spacing: 0) { ArivaHeader() }
        .safeAreaInset(edge: .bottom, spacing: 0) { ArivaTabBar() }
    }
}

// MARK: - Postęp i okna

/// Postęp i okna ArivaStore, wspólne dla wszystkich zakładek.
@available(iOS 16.0, *)
struct ArivaOverlays: ViewModifier {
    @EnvironmentObject var model: ArivaModel

    func body(content: Content) -> some View {
        content
        .overlay(alignment: .top) {
            if let busy = model.busy {
                VStack(alignment: .leading, spacing: 6) {
                    Text(busy).font(.subheadline.weight(.medium))
                    if let progress = model.progress {
                        ProgressView(value: progress)
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                }
                .padding(16)
                .arivaGlass(22)
                .padding(.horizontal, 12)
                .padding(.top, 8)
            }
        }
        // Osobne tła, żeby nie kolidować z oknami LiveContainera.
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
    let export: ArivaP12Export
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ShareLink(item: export.url) {
                        Label("Zapisz / udostępnij ArivaStore.p12", systemImage: "square.and.arrow.up")
                    }
                } footer: {
                    Text("Plik jest ważny, dopóki certyfikat nie wygaśnie lub nie zostanie unieważniony. Nie udostępniaj go nikomu: pozwala podpisywać aplikacje Twoim kontem.")
                }
                Section {
                    Text(export.password).font(.body.monospaced()).textSelection(.enabled)
                    Button("Kopiuj hasło") { UIPasteboard.general.string = export.password }
                } header: {
                    Text("Hasło do pliku")
                }
            }
            .navigationTitle("Podpis .p12")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Gotowe") { dismiss() } }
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
