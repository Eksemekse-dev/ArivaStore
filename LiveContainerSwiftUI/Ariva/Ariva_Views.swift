import Darwin
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Store

@available(iOS 16.0, *)
struct ArivaStoreView: View {
    @EnvironmentObject var model: ArivaModel
    @State private var adding = false
    @State private var address = ""
    @State private var query = ""

    private var featuredApp: ArivaStoreApp? {
        for url in model.sources {
            if let first = model.catalogs[url]?.apps.first {
                return first
            }
        }
        return nil
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ArivaGlassCanvas()
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if let featured = featuredApp, query.trimmingCharacters(in: .whitespaces).isEmpty {
                            ArivaFeaturedHeroCard(app: featured)
                                .transition(.opacity.combined(with: .move(edge: .top)))
                        }

                        if model.sources.isEmpty {
                            VStack(spacing: 12) {
                                Image(systemName: "bag")
                                    .font(.system(size: 32, weight: .light))
                                    .foregroundColor(model.accentColor)
                                Text(model.tr(
                                    "Dodaj źródło przyciskiem +, aby zobaczyć aplikacje lub zainstaluj plik .ipa w zakładce Instaluj.",
                                    "Tap + to add a source URL or import an .ipa file from the Install tab."
                                ))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                Button {
                                    adding = true
                                } label: {
                                    Label(model.tr("Dodaj źródło", "Add Source"), systemImage: "plus")
                                }
                                .buttonStyle(ArivaAccentButtonStyle(color: model.accentColor))
                            }
                            .frame(maxWidth: .infinity)
                            .arivaGlassCard(cornerRadius: 26, padding: 24)
                        } else {
                            ForEach(model.sources, id: \.self) { url in
                                let apps = (model.catalogs[url]?.apps ?? []).filter { app in
                                    let q = query.trimmingCharacters(in: .whitespaces).lowercased()
                                    if q.isEmpty { return true }
                                    return app.name.lowercased().contains(q)
                                        || (app.developerName ?? "").lowercased().contains(q)
                                        || app.bundleIdentifier.lowercased().contains(q)
                                }

                                VStack(alignment: .leading, spacing: 12) {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(model.catalogs[url]?.name ?? url.host ?? url.absoluteString)
                                                .font(.headline)
                                            Text("\(apps.count) \(model.tr(apps.count == 1 ? "aplikacja" : "aplikacji", apps.count == 1 ? "app" : "apps"))")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Button(model.tr("Usuń", "Remove"), role: .destructive) {
                                            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                                model.removeSource(url)
                                            }
                                        }
                                        .font(.caption.weight(.medium))
                                    }
                                    .padding(.horizontal, 4)

                                    if !apps.isEmpty {
                                        VStack(spacing: 0) {
                                            ForEach(Array(apps.enumerated()), id: \.element.id) { idx, app in
                                                NavigationLink {
                                                    ArivaAppDetailView(app: app)
                                                } label: {
                                                    ArivaAppRow(app: app)
                                                }
                                                .buttonStyle(.plain)

                                                if idx < apps.count - 1 {
                                                    Divider().padding(.leading, 68)
                                                }
                                            }
                                        }
                                        .arivaGlassCard(cornerRadius: 24, padding: 6)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 28)
                }
                .searchable(
                    text: $query,
                    prompt: model.tr("Szukaj aplikacji...", "Search apps...")
                )
            }
            .navigationTitle(model.tr("Sklep", "Store"))
            .task { await model.reload() }
            .refreshable { await model.reload() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 8) {
                        ArivaThemeToggleButton()
                        Button {
                            adding = true
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(width: 34, height: 34)
                                .background(model.accentColor, in: Circle())
                        }
                        .accessibilityLabel(model.tr("Dodaj źródło", "Add source"))
                    }
                }
            }
            .alert(model.tr("Nowe źródło", "New Source"), isPresented: $adding) {
                TextField("https://…/apps.json", text: $address)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button(model.tr("Dodaj", "Add")) {
                    model.addSource(address)
                    address = ""
                }
                Button(model.tr("Anuluj", "Cancel"), role: .cancel) {}
            }
        }
    }
}

@available(iOS 16.0, *)
private struct ArivaFeaturedHeroCard: View {
    @EnvironmentObject var model: ArivaModel
    let app: ArivaStoreApp

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            model.accentColor.opacity(0.92),
                            Color(red: 0.06, green: 0.09, blue: 0.17)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.24), lineWidth: 1)
                )

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    ArivaAppIcon(url: app.iconURL, size: 60)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.tr("Polecane", "Featured") + (app.latestVersion.map { " · v\($0)" } ?? ""))
                            .font(.caption.weight(.medium))
                            .foregroundColor(.white.opacity(0.8))
                        Text(app.name)
                            .font(.title2.bold())
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Text(app.developerName ?? "")
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.75))
                            .lineLimit(1)
                    }
                    Spacer()
                }

                if let subtitle = app.subtitle ?? app.localizedDescription {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundColor(.white.opacity(0.9))
                        .lineLimit(2)
                }

                HStack(spacing: 10) {
                    NavigationLink {
                        ArivaAppDetailView(app: app)
                    } label: {
                        Text(model.tr("Szczegóły", "Details"))
                            .font(.subheadline.weight(.medium))
                            .foregroundColor(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(Color.white.opacity(0.18), in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.3), lineWidth: 1))
                    }

                    Button {
                        model.install(app)
                    } label: {
                        HStack(spacing: 5) {
                            Text(model.tr("Pobierz", "Get"))
                            Image(systemName: "arrow.up.right")
                                .font(.caption.weight(.bold))
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(model.accentColor)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 9)
                        .background(Color.white, in: Capsule())
                    }
                    .disabled(model.busy != nil)
                }
            }
            .padding(20)
        }
        .shadow(color: model.accentColor.opacity(0.28), radius: 22, x: 0, y: 12)
    }
}

@available(iOS 16.0, *)
struct ArivaAppIcon: View {
    let url: URL?
    let size: CGFloat

    var body: some View {
        AsyncImage(url: url) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
                .fill(Color.secondary.opacity(0.18))
                .overlay(
                    Image(systemName: "app.fill")
                        .font(.system(size: size * 0.38))
                        .foregroundColor(.secondary.opacity(0.55))
                )
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.23, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
                .strokeBorder(Color.white.opacity(0.25), lineWidth: 0.75)
        )
    }
}

@available(iOS 16.0, *)
private struct ArivaAppRow: View {
    @EnvironmentObject var model: ArivaModel
    let app: ArivaStoreApp

    var body: some View {
        HStack(spacing: 13) {
            ArivaAppIcon(url: app.iconURL, size: 50)
            VStack(alignment: .leading, spacing: 3) {
                Text(app.name)
                    .font(.body.weight(.semibold))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                Text([app.developerName, app.latestVersion.map { "v\($0)" }]
                    .compactMap { $0 }
                    .joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let sub = app.subtitle {
                    Text(sub)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            Button {
                model.install(app)
            } label: {
                Text(model.tr("Pobierz", "Get"))
                    .font(.caption.weight(.semibold))
                    .foregroundColor(model.accentColor)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(model.accentColor.opacity(0.14), in: Capsule())
            }
            .disabled(model.busy != nil)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}

@available(iOS 16.0, *)
private struct ArivaAppDetailView: View {
    @EnvironmentObject var model: ArivaModel
    let app: ArivaStoreApp

    var body: some View {
        ZStack {
            ArivaGlassCanvas()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(spacing: 16) {
                            ArivaAppIcon(url: app.iconURL, size: 78)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(app.name)
                                    .font(.title2.bold())
                                if let dev = app.developerName {
                                    Text(dev)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                                if let v = app.latestVersion {
                                    Text("\(model.tr("Wersja", "Version")) \(v)")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                        }

                        Button {
                            model.install(app)
                        } label: {
                            Label(model.tr("Zainstaluj", "Install"), systemImage: "arrow.down.circle.fill")
                        }
                        .buttonStyle(ArivaAccentButtonStyle(color: model.accentColor, fullWidth: true))
                        .disabled(model.busy != nil)
                    }
                    .arivaGlassCard(cornerRadius: 26, padding: 18)

                    if let text = app.localizedDescription ?? app.subtitle {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(model.tr("Opis", "About"))
                                .font(.headline)
                            Text(text)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineSpacing(3)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .arivaGlassCard(cornerRadius: 24, padding: 18)
                    }

                    Text(app.bundleIdentifier)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                }
                .padding(16)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Target Choice Sheet

@available(iOS 16.0, *)
struct ArivaTargetChoiceView: View {
    @EnvironmentObject var model: ArivaModel
    let choice: ArivaPendingTargetChoice
    @State private var toLiveContainer = true

    var body: some View {
        NavigationStack {
            ZStack {
                ArivaGlassCanvas()
                VStack(spacing: 18) {
                    VStack(spacing: 6) {
                        Text(choice.title)
                            .font(.title3.bold())
                            .multilineTextAlignment(.center)
                        Text(model.tr(
                            "Wybierz, gdzie aplikacja ma być uruchamiana.",
                            "Choose where this app should run."
                        ))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    }
                    .padding(.top, 10)

                    HStack(spacing: 12) {
                        targetCard(
                            selected: toLiveContainer,
                            icon: "square.stack.3d.up.fill",
                            title: model.tr("Wewnątrz Ariva", "Inside Ariva"),
                            detail: model.tr(
                                "Bez limitu aplikacji i gotowa do startu jednym stuknięciem.",
                                "No app limit and ready to launch in one tap."
                            )
                        ) {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                                toLiveContainer = true
                            }
                        }

                        targetCard(
                            selected: !toLiveContainer,
                            icon: "iphone",
                            title: model.tr("Na iPhonie", "On iPhone"),
                            detail: model.tr(
                                "Osobna ikona na ekranie głównym podpisywana Apple ID.",
                                "Standalone home screen icon signed with your Apple ID."
                            )
                        ) {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                                toLiveContainer = false
                            }
                        }
                    }

                    Spacer()

                    Button {
                        if toLiveContainer {
                            model.installInLiveContainer(choice)
                        } else {
                            model.chooseIphoneInstall(choice)
                        }
                    } label: {
                        Text(toLiveContainer
                             ? model.tr("Zainstaluj w Ariva", "Install in Ariva")
                             : model.tr("Dalej", "Continue"))
                    }
                    .buttonStyle(ArivaAccentButtonStyle(color: model.accentColor, fullWidth: true))
                }
                .padding(20)
            }
            .navigationTitle(model.tr("Gdzie zainstalować?", "Install Destination"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(model.tr("Anuluj", "Cancel")) { model.cancelTargetChoice(choice) }
                }
            }
        }
        .interactiveDismissDisabled()
    }

    @ViewBuilder
    private func targetCard(
        selected: Bool,
        icon: String,
        title: String,
        detail: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundColor(selected ? model.accentColor : .secondary)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.primary)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .arivaGlassCard(cornerRadius: 22, padding: 14)
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(model.accentColor, lineWidth: 2)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Installed on iPhone (with get-task-allow check)

@available(iOS 16.0, *)
struct ArivaInstalledView: View {
    @EnvironmentObject var model: ArivaModel

    private var eligibleCount: Int {
        model.installed.filter { model.isRefreshAllowed(for: $0) }.count
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ArivaGlassCanvas()
                ScrollView {
                    VStack(spacing: 14) {
                        if !model.installed.isEmpty {
                            HStack(spacing: 10) {
                                Button {
                                    model.verifyInstalledOnDevice()
                                } label: {
                                    Label(
                                        model.tr("Sprawdź (get-task-allow)", "Check (get-task-allow)"),
                                        systemImage: "checkmark.shield"
                                    )
                                }
                                .buttonStyle(ArivaGlassButtonStyle(fullWidth: true))
                                .disabled(!model.hasPairing || model.busy != nil)

                                Button {
                                    model.refreshAll()
                                } label: {
                                    Label(
                                        model.tr("Odśwież zgodne", "Refresh valid"),
                                        systemImage: "arrow.clockwise"
                                    )
                                }
                                .buttonStyle(ArivaAccentButtonStyle(color: model.accentColor, fullWidth: true))
                                .disabled(eligibleCount == 0 || model.busy != nil)
                            }
                        }

                        if model.installed.isEmpty {
                            VStack(spacing: 10) {
                                Image(systemName: "iphone")
                                    .font(.system(size: 32, weight: .light))
                                    .foregroundColor(model.accentColor)
                                Text(model.tr(
                                    "Nic tu jeszcze nie ma. Tutaj pojawiają się aplikacje zainstalowane na ekranie głównym iPhone'a wraz z weryfikacją get-task-allow.",
                                    "Nothing here yet. Apps installed on your iPhone home screen appear here with live get-task-allow verification."
                                ))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .arivaGlassCard(cornerRadius: 24, padding: 24)
                        } else {
                            VStack(spacing: 0) {
                                ForEach(Array(model.installed.enumerated()), id: \.element.id) { idx, app in
                                    let state = model.installState(for: app.bundleID)
                                    let allowed = model.isRefreshAllowed(for: app)

                                    HStack(spacing: 12) {
                                        Image(systemName: allowed ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                                            .font(.title3)
                                            .foregroundColor(
                                                state == .verified ? .green :
                                                    (state == .unknown ? model.accentColor : .red)
                                            )

                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(app.name)
                                                .font(.body.weight(.semibold))
                                                .foregroundColor(allowed ? .primary : .secondary)
                                            Text(statusLine(for: app, state: state))
                                                .font(.caption)
                                                .foregroundColor(
                                                    allowed ? .secondary : .red
                                                )
                                                .lineLimit(2)
                                        }
                                        Spacer()

                                        if allowed {
                                            Button(model.tr("Odśwież", "Refresh")) {
                                                model.refresh(app)
                                            }
                                            .font(.caption.weight(.semibold))
                                            .foregroundColor(model.accentColor)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            .background(model.accentColor.opacity(0.14), in: Capsule())
                                            .disabled(model.busy != nil)
                                        } else {
                                            Text(model.tr("Nie pasuje", "Mismatch"))
                                                .font(.caption.weight(.semibold))
                                                .foregroundColor(.red)
                                                .padding(.horizontal, 11)
                                                .padding(.vertical, 7)
                                                .background(Color.red.opacity(0.12), in: Capsule())
                                        }
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 12)
                                    .contextMenu {
                                        Button(model.tr("Zapomnij", "Remove"), role: .destructive) {
                                            model.forget(app)
                                        }
                                    }

                                    if idx < model.installed.count - 1 {
                                        Divider().padding(.leading, 48)
                                    }
                                }
                            }
                            .arivaGlassCard(cornerRadius: 24, padding: 4)
                        }

                        if let lastVerified = model.lastVerifiedAt {
                            Text("\(model.tr("Ostatnie sprawdzenie", "Last checked")): \(lastVerified.formatted(date: .omitted, time: .shortened))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 90)
                }
            }
            .navigationTitle(model.tr("Na iPhonie", "On iPhone"))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    ArivaThemeToggleButton()
                }
            }
        }
    }

    private func statusLine(for app: ArivaInstalledApp, state: ArivaDeviceInstallState) -> String {
        switch state {
        case .notInstalled:
            return model.tr(
                "Odinstalowana · nie pasuje (brak get-task-allow) · odświeżanie zablokowane",
                "Uninstalled · mismatch (missing get-task-allow) · refresh blocked"
            )
        case .mismatch:
            return model.tr(
                "Niezgodny podpis · brak get-task-allow · odświeżanie zablokowane",
                "Signature mismatch · missing get-task-allow · refresh blocked"
            )
        case .verified:
            let expiry = app.expires.map {
                $0 < Date()
                    ? model.tr("Podpis wygasł", "Signature expired")
                    : "\(model.tr("Ważne do", "Expires")) \($0.formatted(date: .abbreviated, time: .shortened))"
            } ?? ""
            return [expiry, "get-task-allow OK"].filter { !$0.isEmpty }.joined(separator: " · ")
        case .unknown:
            if let expires = app.expires {
                return expires < Date()
                    ? model.tr("Podpis wygasł", "Signature expired")
                    : "\(model.tr("Ważne do", "Expires")) \(expires.formatted(date: .abbreviated, time: .shortened))"
            }
            return app.bundleID
        }
    }
}

// MARK: - Settings (Theme, Accent, Language, Glass, Account, Credits)

@available(iOS 16.0, *)
struct ArivaSettingsView: View {
    @EnvironmentObject var model: ArivaModel
    @State private var password = ""
    @State private var importing = false
    @AppStorage(ArivaBackground.enabledKey) private var backgroundRefresh = true

    private var customColorBinding: Binding<Color> {
        Binding(
            get: { model.accentColor },
            set: { newColor in
                model.accentHex = newColor.arivaHexString()
            }
        )
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ArivaGlassCanvas()
                Form {
                    // Appearance & Personalization
                    Section {
                        Picker(
                            model.tr("Motyw", "Appearance"),
                            selection: Binding(
                                get: { model.colorSchemeMode },
                                set: { val in
                                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                                        model.colorSchemeMode = val
                                    }
                                }
                            )
                        ) {
                            Text(model.tr("System", "System")).tag("system")
                            Text(model.tr("Jasny", "Light")).tag("light")
                            Text(model.tr("Ciemny", "Dark")).tag("dark")
                        }
                        .pickerStyle(.segmented)

                        Picker(
                            model.tr("Język", "Language"),
                            selection: Binding(
                                get: { model.language },
                                set: { val in
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                        model.language = val
                                    }
                                }
                            )
                        ) {
                            Text("Polski").tag("pl")
                            Text("English").tag("en")
                        }
                        .pickerStyle(.segmented)

                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text(model.tr("Główny kolor", "Accent Color"))
                                    .font(.subheadline.weight(.medium))
                                Spacer()
                                Text(model.accentHex.uppercased())
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 12) {
                                    ForEach(arivaAccentPresets) { preset in
                                        let isSelected = model.accentHex.uppercased() == preset.hex.uppercased()
                                        Button {
                                            withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) {
                                                model.accentHex = preset.hex
                                            }
                                        } label: {
                                            VStack(spacing: 4) {
                                                Circle()
                                                    .fill(Color(arivaHex: preset.hex))
                                                    .frame(width: 34, height: 34)
                                                    .overlay {
                                                        if isSelected {
                                                            Image(systemName: "checkmark")
                                                                .font(.caption.bold())
                                                                .foregroundColor(.white)
                                                        }
                                                    }
                                                    .overlay(
                                                        Circle()
                                                            .strokeBorder(
                                                                isSelected ? Color.primary : Color.white.opacity(0.35),
                                                                lineWidth: isSelected ? 2 : 1
                                                            )
                                                    )
                                                Text(model.isEnglish ? preset.en : preset.pl)
                                                    .font(.caption2)
                                                    .foregroundStyle(.secondary)
                                            }
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                            ColorPicker(
                                model.tr("Własny kolor", "Custom color"),
                                selection: customColorBinding,
                                supportsOpacity: false
                            )
                            .font(.subheadline)
                        }
                        .padding(.vertical, 4)

                        Picker(
                            model.tr("Przezroczystość szkła", "Liquid Glass depth"),
                            selection: Binding(
                                get: { model.glassIntensity },
                                set: { model.glassIntensity = $0 }
                            )
                        ) {
                            Text(model.tr("Delikatne", "Subtle")).tag("subtle")
                            Text("Standard").tag("standard")
                            Text(model.tr("Głębokie", "Deep")).tag("deep")
                        }
                        .pickerStyle(.segmented)
                    } header: {
                        Text(model.tr("Wygląd i personalizacja", "Appearance & Personalization"))
                    }

                    // Apple ID
                    Section {
                        if let team = model.teamID {
                            LabeledContent(model.tr("Zalogowano", "Signed in"), value: model.email)
                            LabeledContent(model.tr("Zespół", "Team"), value: team)
                            Button(model.tr("Wyloguj", "Sign out"), role: .destructive) {
                                model.logout()
                            }
                        } else {
                            TextField(model.tr("Apple ID (e-mail)", "Apple ID (email)"), text: model.$email)
                                .keyboardType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            SecureField(model.tr("Hasło", "Password"), text: $password)
                            Button(model.tr("Zaloguj", "Sign in")) {
                                model.login(password: password)
                                password = ""
                            }
                            .disabled(model.email.isEmpty || password.isEmpty || model.busy != nil)
                        }
                    } header: {
                        Text("Apple ID")
                    } footer: {
                        Text(model.tr(
                            "Hasło trafia do pęku kluczy tego telefonu i do serwerów Apple. Najbezpieczniej użyć osobnego Apple ID.",
                            "Your password is stored in this device's Keychain and sent only to Apple servers. Using a secondary Apple ID is recommended."
                        ))
                    }

                    // Device
                    Section {
                        LabeledContent(
                            model.tr("Plik parowania", "Pairing file"),
                            value: model.hasPairing ? model.tr("Wczytany", "Loaded") : model.tr("Brak", "Missing")
                        )
                        Button(model.tr("Importuj plik parowania", "Import pairing file")) {
                            importing = true
                        }
                        LabeledContent(model.tr("IP urządzenia", "Device IP")) {
                            TextField("10.7.0.1", text: model.$deviceIP)
                                .multilineTextAlignment(.trailing)
                        }
                        LabeledContent(model.tr("Port RPPairing", "RPPairing Port")) {
                            TextField("49152", value: model.$rpPort, format: .number.grouping(.never))
                                .multilineTextAlignment(.trailing)
                                .keyboardType(.numberPad)
                        }
                        Button(model.tr("Sprawdź połączenie", "Test connection")) {
                            model.testDevice()
                        }
                        .disabled(!model.hasPairing || model.busy != nil)
                    } header: {
                        Text(model.tr("Urządzenie", "Device"))
                    } footer: {
                        Text(model.tr(
                            "Włącz LocalDevVPN. Od iOS 26.4 potrzebny jest plik RPPairing.",
                            "Enable LocalDevVPN. iOS 26.4+ requires an RPPairing file."
                        ))
                    }

                    // Background refresh
                    Section {
                        Toggle(model.tr("Odświeżaj w tle codziennie", "Daily background refresh"), isOn: $backgroundRefresh)
                            .onChange(of: backgroundRefresh) { _ in ArivaBackground.schedule() }
                        if let status = UserDefaults.standard.string(forKey: ArivaBackground.statusKey) {
                            Text("\(model.tr("Ostatnio", "Last run")): \(status)")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    } header: {
                        Text(model.tr("Odświeżanie w tle", "Background Refresh"))
                    } footer: {
                        Text(model.tr(
                            "iOS uruchamia to sam, zwykle w nocy lub na ładowarce, po 10:00. Potrzebny włączony LocalDevVPN.",
                            "iOS schedules this automatically, usually overnight while charging. LocalDevVPN is required."
                        ))
                    }

                    // Certificate
                    Section {
                        Button(model.tr("Eksportuj podpis (.p12)", "Export signature (.p12)")) {
                            model.exportP12()
                        }
                        .disabled(model.busy != nil)
                    } header: {
                        Text(model.tr("Certyfikat podpisu", "Signing Certificate"))
                    }

                    // iPhone install
                    Section {
                        Toggle(model.tr("Zwiększony limit pamięci", "Increased memory limit"), isOn: model.$increasedMemoryLimit)
                    } header: {
                        Text(model.tr("Instalacja na iPhonie", "iPhone Install"))
                    }

                    // Advanced
                    Section {
                        TextField(model.tr("Serwer anisette (puste = domyślny)", "Anisette server (empty = default)"), text: model.$anisetteURL)
                        TextField(model.tr("X-Mme-Client-Info (puste = domyślny)", "X-Mme-Client-Info (empty = default)"), text: model.$clientInfo, axis: .vertical)
                        TextField(model.tr("User-Agent (puste = domyślny)", "User-Agent (empty = default)"), text: model.$userAgent, axis: .vertical)
                    } header: {
                        Text(model.tr("Zaawansowane", "Advanced"))
                    }
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                    // About & Credits
                    Section {
                        if let lcURL = URL(string: "https://github.com/LiveContainer/LiveContainer") {
                            Link(destination: lcURL) {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("LiveContainer")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundColor(.primary)
                                        Text("github.com/LiveContainer/LiveContainer")
                                            .font(.caption2.monospaced())
                                            .foregroundColor(model.accentColor)
                                    }
                                    Spacer()
                                    Image(systemName: "arrow.up.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }

                        if let sjURL = URL(string: "https://github.com/StikDebug/StikJIT") {
                            Link(destination: sjURL) {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("StikJIT")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundColor(.primary)
                                        Text("github.com/StikDebug/StikJIT")
                                            .font(.caption2.monospaced())
                                            .foregroundColor(model.accentColor)
                                    }
                                    Spacer()
                                    Image(systemName: "arrow.up.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }

                        if let repoURL = URL(string: "https://github.com/Eksemekse-dev/ArivaStore") {
                            Link(destination: repoURL) {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(model.tr("Ariva Store na GitHubie", "Ariva Store on GitHub"))
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundColor(.primary)
                                        Text("github.com/Eksemekse-dev/ArivaStore")
                                            .font(.caption2.monospaced())
                                            .foregroundColor(model.accentColor)
                                    }
                                    Spacer()
                                    Image(systemName: "arrow.up.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    } header: {
                        Text(model.tr("O aplikacji i autorach", "About & Credits"))
                    } footer: {
                        Text(model.tr(
                            "Ariva Store została zbudowana na bazie otwartoźródłowych projektów LiveContainer oraz StikJIT. Twórcy LiveContainer i StikJIT nie odpowiadają za ten projekt ani nie są z nim powiązani.",
                            "Ariva Store is built on top of the open-source projects LiveContainer and StikJIT. The creators of LiveContainer and StikJIT are not responsible for or affiliated with this project."
                        ))
                    }
                }
                .scrollContentBackground(.hidden)
                .contentMarginsPadding()
            }
            .navigationTitle(model.tr("Ustawienia", "Settings"))
            .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
                if case .success(let url) = result { model.importPairing(from: url) }
            }
        }
    }
}

@available(iOS 16.0, *)
private extension View {
    func contentMarginsPadding() -> some View {
        self.safeAreaInset(edge: .bottom) {
            Color.clear.frame(height: 64)
        }
    }
}

// MARK: - Certificate & 2FA Sheets

@available(iOS 16.0, *)
struct ArivaCertificateView: View {
    @EnvironmentObject var model: ArivaModel
    let request: ArivaCertificateRequest
    @State private var selected: ArivaCertificate?
    private let own = arivaOwnCertificateSerials()

    private func reply(_ serial: String?) {
        request.answer(serial)
        model.certificateChoice = nil
    }

    private func isOwn(_ certificate: ArivaCertificate) -> Bool {
        own.contains(arivaNormalizedSerial(certificate.serial))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ArivaGlassCanvas()
                List {
                    Section {
                        ForEach(request.certificates) { certificate in
                            Button { selected = certificate } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(certificate.machine ?? certificate.name ?? model.tr("Certyfikat", "Certificate"))
                                    Text("…\(String(certificate.serial.suffix(8)))")
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                    if isOwn(certificate) {
                                        Text(model.tr(
                                            "Nim jest podpisana ArivaStore. Nie wybieraj go.",
                                            "ArivaStore is signed with this certificate. Do not revoke it."
                                        ))
                                        .font(.caption.bold())
                                        .foregroundStyle(.red)
                                    }
                                }
                            }
                        }
                    } header: {
                        Text(model.tr("Limit certyfikatów", "Certificate limit"))
                    } footer: {
                        Text(model.tr(
                            "Wybierz certyfikat do unieważnienia, aby zrobić miejsce na nowy.",
                            "Choose a certificate to revoke to make room for a new one."
                        ))
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle(model.tr("Certyfikaty", "Certificates"))
            .toolbar {
                Button(model.tr("Anuluj", "Cancel")) { reply(nil) }
            }
            .confirmationDialog(
                model.tr("Unieważnić ten certyfikat?", "Revoke this certificate?"),
                isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } }),
                titleVisibility: .visible,
                presenting: selected
            ) { certificate in
                Button(model.tr("Unieważnij", "Revoke"), role: .destructive) { reply(certificate.serial) }
            } message: { certificate in
                Text(isOwn(certificate)
                     ? model.tr("ArivaStore przestanie się otwierać i trzeba ją będzie zainstalować z komputera.",
                                "ArivaStore will stop opening and must be reinstalled from a computer.")
                     : model.tr("Tej operacji nie można cofnąć.", "This action cannot be undone."))
            }
        }
        .interactiveDismissDisabled()
    }
}

@available(iOS 16.0, *)
struct ArivaTwoFactorView: View {
    @EnvironmentObject var model: ArivaModel
    let request: ArivaTwoFactorRequest
    @State private var code = ""

    private func reply(_ value: ArivaTwoFactorReply) {
        request.answer(value)
        model.twoFactor = nil
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ArivaGlassCanvas()
                Form {
                    if let error = request.params.lastError {
                        Text(error).foregroundStyle(.red)
                    }
                    Section(model.tr("Kod weryfikacyjny", "Verification code")) {
                        TextField("000000", text: $code)
                            .keyboardType(.numberPad)
                            .textContentType(.oneTimeCode)
                        Button(model.tr("Potwierdź", "Confirm")) {
                            reply(.code(code.trimmingCharacters(in: .whitespaces)))
                        }
                        .disabled(code.isEmpty)
                    }
                    Section(model.tr("Nie dostałeś kodu?", "Didn't receive a code?")) {
                        if !request.params.unknown {
                            Button(model.tr("Wyślij ponownie", "Resend")) { reply(.resend) }
                        }
                        if request.params.sms || request.params.unknown {
                            Button(model.tr("Wyślij na moje urządzenia Apple", "Send to my Apple devices")) {
                                reply(.devices)
                            }
                        }
                        ForEach(request.params.numbers) { number in
                            Button("SMS \(number.numberWithDialCode)") { reply(.sms(number.id)) }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle(model.tr("Weryfikacja", "Verification"))
            .toolbar {
                Button(model.tr("Anuluj", "Cancel")) { reply(.abort) }
            }
        }
        .interactiveDismissDisabled()
    }
}
