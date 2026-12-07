import SwiftUI
import UniformTypeIdentifiers

/// Panel nad listą „Aplikacje LC”: ustawienia LiveContainer, podpis i wbudowany JIT.
@available(iOS 16.0, *)
struct ArivaLCPanel: View {
    @EnvironmentObject var model: ArivaModel
    @EnvironmentObject var sharedModel: SharedModel
    @AppStorage("arivaBuiltInJIT") private var builtInJIT = false
    @AppStorage("arivaSwapEnabled") private var swapEnabled = false
    @AppStorage("arivaSwapLimitMB") private var swapLimitMB = 3800
    @State private var bakeSelection: Set<String> = []
    @State private var unbakeSelection: Set<String> = []
    @State private var bakeRefresh = 0

    private var bakePanel: some View {
        let _ = bakeRefresh
        return DisclosureGroup("Wbuduj aplikacje w ArivaStore (bez podpisu w LC)") {
            VStack(alignment: .leading, spacing: 6) {
                Text("Od iOS 26 system ładuje tylko biblioteki z pakietu zainstalowanego razem z aplikacją. Wbudowana apka jest podpisywana wraz z ArivaStore i uruchamia się bez certyfikatu w LC. ArivaStore zrestartuje się po wbudowaniu, a rozmiar jej instalacji wzrośnie o rozmiar aplikacji.")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(ArivaBaked.installable, id: \.self) { name in
                    Toggle(name.replacingOccurrences(of: ".app", with: ""), isOn: Binding(
                        get: { bakeSelection.contains(name) },
                        set: { if $0 { bakeSelection.insert(name) } else { bakeSelection.remove(name) } }))
                }
                if ArivaBaked.installable.isEmpty {
                    Text("Brak zwykłych aplikacji do wbudowania.").font(.caption)
                }
                ForEach(ArivaBaked.names, id: \.self) { name in
                    Toggle("Wbudowana: \(name.replacingOccurrences(of: ".app", with: "")) (zaznacz, by usunąć)", isOn: Binding(
                        get: { unbakeSelection.contains(name) },
                        set: { if $0 { unbakeSelection.insert(name) } else { unbakeSelection.remove(name) } }))
                }
                Button {
                    model.bake(Array(bakeSelection), remove: Array(unbakeSelection))
                    bakeSelection = []
                    unbakeSelection = []
                } label: {
                    Label("Zastosuj i zaktualizuj ArivaStore", systemImage: "square.and.arrow.down.on.square")
                }
                .disabled((bakeSelection.isEmpty && unbakeSelection.isEmpty) || model.busy != nil)
            }
        }
    }

    private var swapPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Eksperymentalny swap na dysk", isOn: $swapEnabled)
                .onChange(of: swapEnabled) { _ in syncSwapSettings() }
            if swapEnabled {
                Stepper("Próg: \(swapLimitMB) MB", value: $swapLimitMB, in: 1000...8000, step: 100)
                    .onChange(of: swapLimitMB) { _ in syncSwapSettings() }
            }
            Text("Gdy aplikacja uruchomiona w LC przekroczy ten poziom pamięci, jej duże alokacje trafiają do plików na dysku zamiast do RAM-u. Zmniejsza ryzyko zabicia aplikacji przez iOS, ale zwalnia pracę. Działa po ponownym uruchomieniu aplikacji; nie obejmuje pamięci przydzielonej wcześniej. Opcja eksperymentalna.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    /// Bootstrap LC czyta te wartości z grupy aplikacji (obecne też w procesach LiveProcess).
    private func syncSwapSettings() {
        LCUtils.appGroupUserDefault.set(swapEnabled, forKey: "arivaSwapEnabled")
        LCUtils.appGroupUserDefault.set(swapLimitMB, forKey: "arivaSwapLimitMB")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            swapPanel
            bakePanel

            Button {
                sharedModel.selectedTab = .settings
            } label: {
                Label("Ustawienia LC", systemImage: "gearshape")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Diagnostyka: bez grupy aplikacji i certyfikatu LiveContainer nie uruchomi żadnej aplikacji.
            VStack(alignment: .leading, spacing: 2) {
                Text("Grupa aplikacji: \(LCSharedUtils.appGroupID() == "Unknown" ? "BRAK" : "jest")")
                Text("Zespół podpisu: \(LCSharedUtils.teamIdentifier() ?? "nieznany")")
                Text("Certyfikat w LC: \(LCUtils.certificateData() == nil ? "BRAK" : "jest")")
            }
            .font(.caption.monospaced())
            .foregroundStyle(.secondary)

            if sharedModel.multiLCStatus != 2 {
                Button {
                    model.importCertificateFromAriva()
                } label: {
                    Label("Importuj podpis z ArivaStore", systemImage: "signature")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .disabled(model.busy != nil)
                Button {
                    model.reinstallSelf()
                } label: {
                    Label("Podpisz ArivaStore od nowa (naprawa)", systemImage: "wrench.and.screwdriver")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .disabled(model.busy != nil)
                Text("Gdy test JIT-Less pisze o błędzie certyfikatu: najpierw zaimportuj podpis, potem podpisz ArivaStore od nowa. Aplikacja się zrestartuje.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(LCSharedUtils.certificatePassword() == nil
                     ? "Brak podpisu w LC. Od iOS 26 bez niego aplikacje się nie uruchomią."
                     : "Podpis jest zaimportowany.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack {
                    Button("Tweaki") { sharedModel.selectedTab = .tweaks }
                    Spacer()
                    Button("Źródła LC") { sharedModel.selectedTab = .sources }
                }
            }

            if #available(iOS 17.4, *) {
                Toggle("JIT z ArivaStore przy uruchamianiu", isOn: $builtInJIT)
                if builtInJIT {
                    Text("Dotyczy aplikacji z zaznaczonym w ustawieniach LiveContainera „Uruchom z JIT”: otworzą się na cały ekran w trybie wielozadaniowym, a wbudowany debugger podłączy się do nich. Pozostałe aplikacje uruchamiają się normalnie, bez JIT. Potrzebny plik parowania i LocalDevVPN.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(.borderless)
        .padding()
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal)
    }
}

@available(iOS 16.0, *)
struct ArivaInstallView: View {
    @EnvironmentObject var model: ArivaModel
    @State private var importing = false
    @State private var address = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button { importing = true } label: {
                        Label("Wybierz plik .ipa", systemImage: "doc.badge.plus")
                    }
                } header: {
                    Text("Z pliku")
                } footer: {
                    Text("Po wybraniu zdecydujesz: Aplikacje LC albo ekran główny iPhone'a.")
                }
                Section("Z adresu") {
                    TextField("https://…/aplikacja.ipa", text: $address)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Button("Pobierz i zainstaluj") { model.installURL(address) }
                        .disabled(address.isEmpty)
                }
            }
            .disabled(model.busy != nil)
            .navigationTitle("Instaluj IPA")
            .fileImporter(isPresented: $importing,
                          allowedContentTypes: [UTType(filenameExtension: "ipa") ?? .data]) { result in
                if case .success(let url) = result { model.installFile(url) }
            }
        }
    }
}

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
            Form {
                Section {
                    LabeledContent("Plik parowania", value: model.hasPairing ? "Wczytany" : "Brak")
                    Button("Importuj plik parowania") {
                        importingScript = false
                        importing = true
                    }
                    Button("Przygotuj urządzenie") {
                        sessions.start("Przygotowanie urządzenia", target: [:])
                    }
                    .disabled(!model.hasPairing || sessions.active > 0)
                } header: {
                    Text("Wbudowany debugger")
                } footer: {
                    Text("iOS 17.4+, włączony LocalDevVPN i plik RPPairing. Za pierwszym razem (i po restarcie telefonu) pobierany i montowany jest Developer Disk Image, więc przygotuj urządzenie przed uruchomieniem aplikacji.")
                }

                Section {
                    Picker("Skrypt", selection: $script) {
                        ForEach(ArivaJITScript.bundled + imported, id: \.self) { Text($0).tag($0) }
                    }
                    Button("Importuj skrypt .js") {
                        importingScript = true
                        importing = true
                    }
                } header: {
                    Text("Skrypt JIT")
                } footer: {
                    Text("Skrypt działa na urządzeniach z TXM. Na pozostałych wystarcza samo podłączenie debuggera.")
                }

                Section {
                    let apps = sharedModel.apps.filter { !$0.uiIsHidden && !$0.uiIsLocked }
                    if apps.isEmpty {
                        Text("Brak aplikacji. Zainstaluj je w „Instaluj IPA”.").foregroundStyle(.secondary)
                    }
                    ForEach(apps, id: \.self) { app in
                        Button("\(app.appInfo.displayName() ?? "?") — uruchom z JIT") { launch(app) }
                    }
                } header: {
                    Text("Aplikacje LC")
                }

                Section {
                    Button {
                        model.loadDeviceApps()
                    } label: {
                        Label("Wykryj aplikacje z iPhone'a", systemImage: "arrow.clockwise")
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
                            Button("Aktywuj JIT") { launch(bundleID: app.bundle_id, name: app.name) }
                                .buttonStyle(.borderedProminent)
                                .disabled(sessions.active > 0)
                        }
                    }
                    TextField("albo bundle ID, np. com.firma.gra", text: $bundleID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Uruchom z JIT") {
                        let value = bundleID.trimmingCharacters(in: .whitespaces)
                        launch(bundleID: value, name: value)
                    }
                    .disabled(bundleID.isEmpty)
                } header: {
                    Text("Na iPhonie")
                } footer: {
                    Text("JIT dostają tylko aplikacje podpisane certyfikatem deweloperskim (get-task-allow); pozostałe są oznaczone na pomarańczowo.")
                }
                .disabled(!model.hasPairing)

                if !sessions.log.isEmpty {
                    Section(sessions.active > 0 ? "Dziennik (trwa sesja)" : "Dziennik") {
                        Text(sessions.log.suffix(60).joined(separator: "\n"))
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    }
                }
            }
            .navigationTitle("Aktywuj JIT")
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
            launchError = "Wybierz plik .js o nazwie innej niż universal.js i legacy.js."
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

/// Zakładka „Ariva”: aplikacje na iPhonie i ustawienia konta.
@available(iOS 16.0, *)
struct ArivaMoreView: View {
    @State private var section = 0

    var body: some View {
        Group {
            if section == 0 {
                ArivaInstalledView()
            } else {
                ArivaSettingsView()
            }
        }
        .safeAreaInset(edge: .bottom) {
            Picker("Sekcja", selection: $section) {
                Text("Na iPhonie").tag(0)
                Text("Ustawienia").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 6)
            .background(.bar)
        }
    }
}
