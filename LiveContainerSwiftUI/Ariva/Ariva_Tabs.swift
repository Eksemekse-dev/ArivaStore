import SwiftUI
import UniformTypeIdentifiers

// MARK: - Unified Library Header Panel

/// Czysty, zintegrowany panel Liquid Glass nad listą aplikacji w bibliotece.
@available(iOS 16.0, *)
struct ArivaLCPanel: View {
    @EnvironmentObject var model: ArivaModel
    @EnvironmentObject var sharedModel: SharedModel
    @AppStorage("arivaBuiltInJIT") private var builtInJIT = false
    @State private var showTools = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if #available(iOS 17.4, *) {
                Toggle(isOn: $builtInJIT) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.tr("Automatyczny JIT przy starcie", "Auto-JIT on launch"))
                            .font(.subheadline.weight(.semibold))
                        Text(model.tr(
                            "Uruchamia aplikacje płynnie z wbudowanym debuggerem.",
                            "Opens apps seamlessly with the built-in debugger."
                        ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
                .tint(model.accentColor)
            }

            if sharedModel.multiLCStatus != 2 {
                DisclosureGroup(isExpanded: $showTools) {
                    VStack(alignment: .leading, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(model.tr("Grupa aplikacji", "App Group")): \(LCSharedUtils.appGroupID() == "Unknown" ? model.tr("brak", "missing") : "OK")")
                            Text("\(model.tr("Zespół", "Team")): \(LCSharedUtils.teamIdentifier() ?? model.tr("nieznany", "unknown"))")
                            Text("\(model.tr("Certyfikat", "Certificate")): \(LCUtils.certificateData() == nil ? model.tr("brak", "missing") : "OK")")
                        }
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)

                        HStack(spacing: 8) {
                            Button {
                                model.importCertificateFromAriva()
                            } label: {
                                Label(model.tr("Importuj podpis", "Import cert"), systemImage: "signature")
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(ArivaGlassButtonStyle(fullWidth: true))
                            .disabled(model.busy != nil)

                            Button {
                                model.reinstallSelf()
                            } label: {
                                Label(model.tr("Napraw podpis", "Repair cert"), systemImage: "wrench.and.screwdriver")
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(ArivaGlassButtonStyle(fullWidth: true))
                            .disabled(model.busy != nil)
                        }

                        HStack(spacing: 12) {
                            Button(model.tr("Tweaki", "Tweaks")) { sharedModel.selectedTab = .tweaks }
                            Spacer()
                            Button(model.tr("Źródła", "Sources")) { sharedModel.selectedTab = .sources }
                            Spacer()
                            Button(model.tr("Ustawienia silnika", "Engine settings")) { sharedModel.selectedTab = .settings }
                        }
                        .font(.caption.weight(.medium))
                        .foregroundColor(model.accentColor)
                        .padding(.top, 2)
                    }
                } label: {
                    Label(
                        model.tr("Narzędzia podpisu i dodatki", "Signing tools & extras"),
                        systemImage: "slider.horizontal.3"
                    )
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                }
                .tint(model.accentColor)
            }
        }
        .arivaGlassCard(cornerRadius: 22, padding: 14)
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }
}

// MARK: - Install IPA Tab

@available(iOS 16.0, *)
struct ArivaInstallView: View {
    @EnvironmentObject var model: ArivaModel
    @State private var importing = false
    @State private var address = ""

    var body: some View {
        NavigationStack {
            ZStack {
                ArivaGlassCanvas()
                ScrollView {
                    VStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 12) {
                                Image(systemName: "doc.badge.plus")
                                    .font(.title2)
                                    .foregroundColor(model.accentColor)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(model.tr("Instaluj z pliku .ipa", "Install from .ipa file"))
                                        .font(.headline)
                                    Text(model.tr(
                                        "Po wybraniu zdecydujesz: wewnątrz Ariva albo na ekranie głównym iPhone'a.",
                                        "After picking a file you'll choose inside Ariva or on your iPhone home screen."
                                    ))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                }
                            }
                            Button {
                                importing = true
                            } label: {
                                Label(model.tr("Wybierz plik .ipa", "Choose .ipa file"), systemImage: "folder")
                            }
                            .buttonStyle(ArivaAccentButtonStyle(color: model.accentColor, fullWidth: true))
                        }
                        .arivaGlassCard(cornerRadius: 26, padding: 18)

                        VStack(alignment: .leading, spacing: 12) {
                            Text(model.tr("Pobierz z adresu URL", "Download from URL"))
                                .font(.headline)
                            TextField("https://…/app.ipa", text: $address)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)
                                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                                )
                            Button {
                                model.installURL(address)
                            } label: {
                                Label(model.tr("Pobierz i zainstaluj", "Download & Install"), systemImage: "arrow.down.circle.fill")
                            }
                            .buttonStyle(ArivaGlassButtonStyle(fullWidth: true))
                            .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                        .arivaGlassCard(cornerRadius: 26, padding: 18)
                    }
                    .padding(16)
                }
                .disabled(model.busy != nil)
            }
            .navigationTitle(model.tr("Instaluj", "Install"))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    ArivaThemeToggleButton()
                }
            }
            .fileImporter(
                isPresented: $importing,
                allowedContentTypes: [UTType(filenameExtension: "ipa") ?? .data]
            ) { result in
                if case .success(let url) = result { model.installFile(url) }
            }
        }
    }
}

// MARK: - JIT Activator Studio

@available(iOS 16.0, *)
struct ArivaJITView: View {
    @EnvironmentObject var model: ArivaModel
    @EnvironmentObject var sharedModel: SharedModel
    @ObservedObject private var sessions = ArivaJITSessions.shared
    @AppStorage("arivaJITScript") private var script = "universal.js"
    @AppStorage("arivaJITBundleID") private var bundleID = ""
    @State private var imported = ArivaJITScript.imported
    @State private var importing = false
    @State private var importingScript = false
    @State private var launchError: String?

    var body: some View {
        NavigationStack {
            ZStack {
                ArivaGlassCanvas()
                Form {
                    Section {
                        LabeledContent(
                            model.tr("Plik parowania", "Pairing file"),
                            value: model.hasPairing ? model.tr("Wczytany", "Loaded") : model.tr("Brak", "Missing")
                        )
                        Button(model.tr("Importuj plik parowania", "Import pairing file")) {
                            importingScript = false
                            importing = true
                        }
                        Button(model.tr("Przygotuj urządzenie", "Prepare device")) {
                            sessions.start(model.tr("Przygotowanie urządzenia", "Preparing device"), target: [:])
                        }
                        .disabled(!model.hasPairing || sessions.active > 0)
                    } header: {
                        Text(model.tr("Debugger JIT", "JIT Debugger"))
                    } footer: {
                        Text(model.tr(
                            "iOS 17.4+, włączony LocalDevVPN i plik RPPairing. Za pierwszym razem pobierany jest Developer Disk Image.",
                            "iOS 17.4+, LocalDevVPN enabled, and an RPPairing file. Developer Disk Image is mounted automatically."
                        ))
                    }

                    Section {
                        Picker(model.tr("Skrypt", "Script"), selection: $script) {
                            ForEach(ArivaJITScript.bundled + imported, id: \.self) { Text($0).tag($0) }
                        }
                        Button(model.tr("Importuj skrypt .js", "Import .js script")) {
                            importingScript = true
                            importing = true
                        }
                    } header: {
                        Text(model.tr("Skrypt .js", ".js Script"))
                    }

                    Section {
                        let apps = sharedModel.apps.filter { !$0.uiIsHidden && !$0.uiIsLocked }
                        if apps.isEmpty {
                            Text(model.tr(
                                "Brak aplikacji. Zainstaluj je w Sklepie lub zakładce Instaluj.",
                                "No apps yet. Install one from Store or the Install tab."
                            ))
                            .foregroundStyle(.secondary)
                        }
                        ForEach(apps, id: \.self) { app in
                            Button {
                                launch(app)
                            } label: {
                                HStack {
                                    Text(app.appInfo.displayName() ?? "?")
                                        .foregroundColor(.primary)
                                    Spacer()
                                    Text(model.tr("Uruchom", "Run"))
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(model.accentColor)
                                }
                            }
                        }
                    } header: {
                        Text(model.tr("W Ariva", "In Ariva"))
                    }

                    Section {
                        Button {
                            model.loadDeviceApps()
                        } label: {
                            Label(
                                model.tr("Wykryj aplikacje z iPhone'a", "Detect iPhone apps"),
                                systemImage: "arrow.clockwise"
                            )
                        }
                        .disabled(model.busy != nil)

                        ForEach(model.deviceApps.filter { $0.debuggable && $0.bundle_id != Bundle.main.bundleIdentifier }) { app in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(app.name)
                                    Text(app.bundle_id)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(model.tr("Aktywuj", "Enable")) {
                                    launch(bundleID: app.bundle_id, name: app.name)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(model.accentColor)
                                .disabled(sessions.active > 0)
                            }
                        }

                        TextField(
                            model.tr("albo bundle ID, np. com.firma.gra", "or bundle ID, e.g. com.example.app"),
                            text: $bundleID
                        )
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                        Button(model.tr("Uruchom z JIT", "Launch with JIT")) {
                            let value = bundleID.trimmingCharacters(in: .whitespaces)
                            launch(bundleID: value, name: value)
                        }
                        .disabled(bundleID.isEmpty)
                    } header: {
                        Text(model.tr("Na iPhonie", "On iPhone"))
                    } footer: {
                        Text(model.tr(
                            "JIT otrzymują tylko aplikacje podpisane certyfikatem deweloperskim (get-task-allow).",
                            "Only apps signed with get-task-allow entitlement can receive JIT."
                        ))
                    }
                    .disabled(!model.hasPairing)

                    if !sessions.log.isEmpty {
                        Section(
                            sessions.active > 0
                                ? model.tr("Dziennik (trwa sesja)", "Log (active)")
                                : model.tr("Dziennik", "Log")
                        ) {
                            Text(sessions.log.suffix(60).joined(separator: "\n"))
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("JIT")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    ArivaThemeToggleButton()
                }
            }
            .onAppear { imported = ArivaJITScript.imported }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .javaScript]) { result in
                guard case .success(let url) = result else { return }
                if importingScript {
                    importScript(url)
                } else {
                    model.importPairing(from: url)
                }
            }
            .alert("ArivaStore", isPresented: Binding(
                get: { launchError != nil },
                set: { if !$0 { launchError = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(launchError ?? "")
            }
        }
    }

    private func launch(_ app: LCAppModel) {
        let chosen = ArivaJITScript.named(script)
        Task {
            do {
                try await app.runApp(arivaScript: chosen)
            } catch {
                launchError = error.localizedDescription
            }
        }
    }

    private func launch(bundleID: String, name: String) {
        sessions.start("JIT: \(name)", target: ["bundleID": bundleID], script: .named(script))
    }

    private func importScript(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let name = url.lastPathComponent
        guard name.lowercased().hasSuffix(".js"), !ArivaJITScript.bundled.contains(name) else {
            launchError = model.tr(
                "Wybierz plik .js o nazwie innej niż universal.js i legacy.js.",
                "Pick a .js file named differently from universal.js and legacy.js."
            )
            return
        }
        do {
            let target = ArivaJITScript.folder.appendingPathComponent(name)
            try Data(contentsOf: url).write(to: target, options: .atomic)
            imported = ArivaJITScript.imported
            script = name
        } catch {
            launchError = error.localizedDescription
        }
    }
}

// MARK: - More / Settings Container with Sliding Liquid Glass Lens

@available(iOS 16.0, *)
struct ArivaMoreView: View {
    @EnvironmentObject var model: ArivaModel
    @State private var section = 1

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                if section == 0 {
                    ArivaInstalledView()
                } else {
                    ArivaSettingsView()
                }
            }

            ArivaSegmentedLens(
                options: [
                    (value: 0, title: model.tr("Na iPhonie", "On iPhone"), icon: "iphone"),
                    (value: 1, title: model.tr("Ustawienia", "Settings"), icon: "gearshape.fill")
                ],
                selection: $section
            )
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        }
    }
}
