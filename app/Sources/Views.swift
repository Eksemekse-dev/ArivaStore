import Darwin
import SwiftUI
import UniformTypeIdentifiers

struct StoreView: View {
    @EnvironmentObject var model: Model
    @State private var adding = false
    @State private var address = ""
    @State private var importing = false

    var body: some View {
        NavigationStack {
            List {
                if model.sources.isEmpty {
                    Text("Dodaj źródło przyciskiem +, aby zobaczyć aplikacje lub zainstaluj plik .ipa.")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.sources, id: \.self) { url in
                    Section {
                        ForEach(model.catalogs[url]?.apps ?? []) { app in
                            NavigationLink { AppDetailView(app: app) } label: { AppRow(app: app) }
                        }
                    } header: {
                        HStack {
                            Text(model.catalogs[url]?.name ?? url.host ?? url.absoluteString)
                            Spacer()
                            Button("Usuń", role: .destructive) { model.removeSource(url) }
                                .font(.caption)
                        }
                    }
                }
            }
            .navigationTitle("ArivaStore")
            .refreshable { await model.reload() }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { importing = true } label: { Image(systemName: "doc.badge.plus") }
                        .accessibilityLabel("Zainstaluj z pliku IPA")
                    Button { adding = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Dodaj źródło")
                }
            }
            .alert("Nowe źródło", isPresented: $adding) {
                TextField("https://…/apps.json", text: $address)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Dodaj") { model.addSource(address); address = "" }
                Button("Anuluj", role: .cancel) {}
            }
            .fileImporter(isPresented: $importing,
                          allowedContentTypes: [UTType(filenameExtension: "ipa") ?? .data]) { result in
                if case .success(let url) = result { model.installFile(url) }
            }
        }
    }
}

private struct AppIcon: View {
    let url: URL?
    let size: CGFloat
    var body: some View {
        AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color.secondary.opacity(0.2) }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.22))
    }
}

private struct AppRow: View {
    let app: StoreApp
    var body: some View {
        HStack(spacing: 12) {
            AppIcon(url: app.iconURL, size: 48)
            VStack(alignment: .leading) {
                Text(app.name).font(.headline)
                Text(app.subtitle ?? app.developerName ?? "")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

private struct AppDetailView: View {
    @EnvironmentObject var model: Model
    let app: StoreApp
    var body: some View {
        List {
            HStack(spacing: 16) {
                AppIcon(url: app.iconURL, size: 80)
                VStack(alignment: .leading, spacing: 4) {
                    Text(app.name).font(.title2.bold())
                    Text(app.developerName ?? "").foregroundStyle(.secondary)
                    Text(app.latestVersion.map { "Wersja \($0)" } ?? "").font(.caption)
                }
            }
            Button("Zainstaluj") { model.install(app) }
                .disabled(model.busy != nil)
            if let text = app.localizedDescription {
                Text(text)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct TargetChoiceView: View {
    @EnvironmentObject var model: Model
    let choice: PendingTargetChoice
    @State private var target: InstallTarget = .ariva
    @State private var autoJIT: Bool
    @State private var selectedScript: String

    init(choice: PendingTargetChoice, defaultAutoJIT: Bool, defaultScript: String) {
        self.choice = choice
        _autoJIT = State(initialValue: defaultAutoJIT)
        _selectedScript = State(initialValue: defaultScript)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Miejsce instalacji", selection: $target) {
                        Text("W samym Ariva").tag(InstallTarget.ariva)
                        Text("Na iPhonie normalnie").tag(InstallTarget.iphone)
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text(choice.title)
                } footer: {
                    Text(target == .ariva
                         ? "Aplikacja zostanie rozpakowana wewnątrz ArivaStore. Nie zużywa limitu aplikacji Apple ID i można ją uruchamiać z automatycznym JIT."
                         : "Klasyczna instalacja na ekran główny iPhone'a przy użyciu certyfikatu Apple ID oraz LocalDevVPN.")
                }

                if target == .ariva {
                    Section("Debugger i JIT przy uruchomieniu") {
                        Toggle("Automatyczny JIT przez debugger Ariva", isOn: $autoJIT)
                        Picker("Skrypt .js", selection: $selectedScript) {
                            ForEach(model.jitScripts) { script in
                                Text(script.name).tag(script.name)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Gdzie zainstalować?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Anuluj") { model.cancelTargetChoice(choice) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(target == .ariva ? "Zainstaluj w Ariva" : "Dalej") {
                        if target == .ariva {
                            model.installInAriva(choice, autoJIT: autoJIT, scriptName: selectedScript)
                        } else {
                            model.chooseIphoneInstall(choice)
                        }
                    }
                }
            }
        }
        .interactiveDismissDisabled()
    }
}

struct InstalledView: View {
    @EnvironmentObject var model: Model
    @State private var importing = false
    @State private var filter: Int = 0

    private var filteredApps: [InstalledApp] {
        switch filter {
        case 1: return model.installed.filter { $0.target == .ariva }
        case 2: return model.installed.filter { $0.target == .iphone }
        default: return model.installed
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Picker("Filtr", selection: $filter) {
                    Text("Wszystkie").tag(0)
                    Text("W Ariva").tag(1)
                    Text("Na iPhonie").tag(2)
                }
                .pickerStyle(.segmented)

                if filteredApps.isEmpty {
                    Text("Nic tu jeszcze nie ma. Zainstaluj coś ze sklepu albo z pliku IPA.")
                        .foregroundStyle(.secondary)
                }

                ForEach(filteredApps) { app in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(app.name).font(.headline)
                                Text(app.target == .ariva ? "Kontener Ariva" : "iPhone (Sideload)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                if app.target == .iphone, let expires = app.expires {
                                    Text(expires < Date() ? "Podpis wygasł" : "Ważne do \(expires.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption)
                                        .foregroundStyle(expires < Date() ? .red : .secondary)
                                }
                            }
                            Spacer()
                            if app.target == .ariva {
                                Button("Uruchom") { model.launchInAriva(app) }
                                    .buttonStyle(.borderedProminent)
                            } else {
                                Button("Odśwież") { model.refresh(app) }
                                    .buttonStyle(.bordered)
                                    .disabled(model.busy != nil)
                            }
                        }

                        if app.target == .ariva {
                            Toggle("Auto-JIT debuggerem przy starcie", isOn: Binding(
                                get: { app.autoJITOnLaunch },
                                set: { model.setAutoJIT(for: app, enabled: $0) }
                            ))
                            .font(.caption)

                            Picker("Skrypt .js", selection: Binding(
                                get: { app.jitScriptName },
                                set: { model.setJITScript(for: app, scriptName: $0) }
                            )) {
                                ForEach(model.jitScripts) { script in
                                    Text(script.name).tag(script.name)
                                }
                            }
                            .font(.caption)
                        }
                    }
                    .padding(.vertical, 4)
                    .swipeActions {
                        Button("Zapomnij", role: .destructive) { model.forget(app) }
                    }
                }
            }
            .navigationTitle("Moje aplikacje")
            .toolbar {
                Button("Odśwież wszystko") { model.refreshAll() }
                    .disabled(model.installed.filter { $0.target == .iphone }.isEmpty || model.busy != nil)
                Button { importing = true } label: { Image(systemName: "doc.badge.plus") }
                    .accessibilityLabel("Zainstaluj z pliku IPA")
            }
            .fileImporter(isPresented: $importing,
                          allowedContentTypes: [UTType(filenameExtension: "ipa") ?? .data]) { result in
                if case .success(let url) = result { model.installFile(url) }
            }
        }
    }
}

struct ArivaAppHostView: View {
    @EnvironmentObject var model: Model
    let app: InstalledApp
    @State private var loadedStatus = "Ładowanie pakietu .app…"
    @State private var appIconImage: UIImage?
    @State private var bundleFiles: [String] = []

    private func resolveAppURL() -> URL? {
        if let appPath = app.appPath {
            let url = URL(fileURLWithPath: appPath)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        if let containerDir = app.containerDir {
            let payload = Paths.arivaApps.appendingPathComponent(containerDir).appendingPathComponent("Payload")
            let contents = (try? FileManager.default.contentsOfDirectory(at: payload, includingPropertiesForKeys: nil)) ?? []
            return contents.first(where: { $0.pathExtension == "app" })
        }
        return nil
    }

    private func bootApplicationPackage() {
        guard let appURL = resolveAppURL() else {
            loadedStatus = "Nie znaleziono rozpakowanego folderu .app"
            return
        }
        let items = (try? FileManager.default.contentsOfDirectory(atPath: appURL.path)) ?? []
        bundleFiles = items.sorted()

        if let iconName = items.first(where: { $0.lowercased().contains("appicon") && $0.lowercased().hasSuffix(".png") }),
           let image = UIImage(contentsOfFile: appURL.appendingPathComponent(iconName).path) {
            appIconImage = image
        }

        if let exe = app.executableName {
            let exePath = appURL.appendingPathComponent(exe).path
            if let handle = dlopen(exePath, RTLD_LAZY | RTLD_LOCAL) {
                loadedStatus = "Załadowano binarkę Mach-O: \(exe)"
                _ = handle
            } else if let bundle = Bundle(url: appURL), bundle.isLoaded || (try? bundle.loadAndReturnError()) != nil {
                loadedStatus = "Załadowano pakiet Bundle: \(exe)"
            } else {
                let err = dlerror().map { String(cString: $0) } ?? "Uruchomiono GUI hosta"
                loadedStatus = "Gotowe GUI (\(exe)): \(err)"
            }
        } else {
            loadedStatus = "Gotowe GUI aplikacji \(app.name)"
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        if let appIconImage {
                            Image(uiImage: appIconImage)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 60, height: 60)
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                        } else {
                            RoundedRectangle(cornerRadius: 14)
                                .fill(Color.accentColor.opacity(0.15))
                                .frame(width: 60, height: 60)
                                .overlay(Image(systemName: "app.fill").font(.title2))
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(app.name).font(.title3.bold())
                            Text(app.bundleID).font(.caption.monospaced()).foregroundStyle(.secondary)
                            Text(app.autoJITOnLaunch ? "JIT aktywowany (\(app.jitScriptName))" : "Uruchomiono bez JIT")
                                .font(.caption)
                                .foregroundStyle(app.autoJITOnLaunch ? .green : .secondary)
                        }
                    }
                    .padding(.vertical, 4)
                    Text(loadedStatus)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }

                if !bundleFiles.isEmpty {
                    Section("Zasoby pakietu .app") {
                        ForEach(bundleFiles.prefix(20), id: \.self) { entry in
                            Text(entry).font(.caption.monospaced())
                        }
                    }
                }

                if !model.jitLogs.isEmpty {
                    Section("Dziennik uruchomienia i debuggera") {
                        ForEach(Array(model.jitLogs.enumerated()), id: \.offset) { _, line in
                            Text(line).font(.caption.monospaced())
                        }
                    }
                }
            }
            .navigationTitle(app.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Wróć do ArivaStore") { model.exitLaunchedApp() }
                }
            }
            .onAppear { bootApplicationPackage() }
        }
    }
}

struct JITActivatorView: View {
    @EnvironmentObject var model: Model
    @State private var selectedAppID: String = ""
    @State private var selectedScriptName: String = "universal.js"
    @State private var importingScript = false

    private var selectedApp: InstalledApp? {
        model.installed.first(where: { $0.id == selectedAppID }) ?? model.installed.first
    }

    private var selectedScript: JITScript? {
        model.jitScripts.first(where: { $0.name == selectedScriptName }) ?? model.jitScripts.first
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if model.installed.isEmpty {
                        Text("Brak zainstalowanych aplikacji. Zainstaluj aplikację w Ariva lub na iPhonie.")
                            .foregroundStyle(.secondary)
                    } else {
                        Picker("Aplikacja", selection: $selectedAppID) {
                            ForEach(model.installed) { app in
                                Text("\(app.name) (\(app.target == .ariva ? "Ariva" : "iPhone"))")
                                    .tag(app.id)
                            }
                        }
                        .onAppear {
                            if selectedAppID.isEmpty, let first = model.installed.first {
                                selectedAppID = first.id
                            }
                        }
                    }
                } header: {
                    Text("Aplikacja docelowa")
                }

                Section {
                    Picker("Skrypt .js", selection: $selectedScriptName) {
                        ForEach(model.jitScripts) { script in
                            Text(script.isBundled ? "\(script.name) (wbudowany)" : script.name)
                                .tag(script.name)
                        }
                    }
                    if let script = selectedScript {
                        Text(script.description)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        DisclosureGroup("Podgląd kodu .js") {
                            ScrollView(.horizontal) {
                                Text(script.code)
                                    .font(.caption2.monospaced())
                                    .padding(.vertical, 4)
                            }
                        }
                    }
                    Button("Importuj własny plik .js") { importingScript = true }
                } header: {
                    Text("Skrypt JIT (.js)")
                }

                Section {
                    Button {
                        guard let app = selectedApp else { return }
                        Task {
                            await model.activateJIT(for: app, scriptName: selectedScriptName, onLaunch: false)
                        }
                    } label: {
                        HStack {
                            Image(systemName: "bolt.fill")
                            Text(model.jitRunning ? "Aktywacja w toku…" : "Aktywuj JIT")
                        }
                    }
                    .disabled(selectedApp == nil || model.jitRunning)
                }

                Section("Konsola debuggera") {
                    if model.jitLogs.isEmpty {
                        Text("Wybierz aplikację i uruchom skrypt universal.js lub własny .js.")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(model.jitLogs.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.caption.monospaced())
                        }
                    }
                }
            }
            .navigationTitle("Aktywator JIT")
            .fileImporter(isPresented: $importingScript,
                          allowedContentTypes: [UTType(filenameExtension: "js") ?? .text]) { result in
                if case .success(let url) = result {
                    model.importJITScript(from: url)
                    selectedScriptName = url.lastPathComponent
                }
            }
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var model: Model
    @State private var password = ""
    @State private var importing = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Automatyczny JIT przy starcie w Ariva", isOn: model.$autoJITDefault)
                    Picker("Domyślny skrypt .js", selection: model.$defaultJITScript) {
                        ForEach(model.jitScripts) { script in
                            Text(script.name).tag(script.name)
                        }
                    }
                } header: {
                    Text("Debugger Ariva i Auto-JIT")
                } footer: {
                    Text("Gdy włączone, aplikacje uruchamiane wewnątrz Ariva otrzymują JIT automatycznie od debuggera Ariva.")
                }

                Section {
                    if let team = model.teamID {
                        LabeledContent("Zalogowano", value: model.email)
                        LabeledContent("Zespół", value: team)
                        Button("Wyloguj", role: .destructive) { model.logout() }
                    } else {
                        TextField("Apple ID (e-mail)", text: model.$email)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("Hasło", text: $password)
                        Button("Zaloguj") { model.login(password: password); password = "" }
                            .disabled(model.email.isEmpty || password.isEmpty || model.busy != nil)
                    }
                } header: {
                    Text("Apple ID")
                } footer: {
                    Text("Hasło trafia do pęku kluczy tego telefonu i do serwerów Apple. Najbezpieczniej użyć osobnego Apple ID.")
                }

                Section {
                    LabeledContent("Plik parowania", value: model.hasPairing ? "Wczytany" : "Brak")
                    Button("Importuj plik parowania") { importing = true }
                    LabeledContent("IP urządzenia") {
                        TextField("10.7.0.1", text: model.$deviceIP).multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Port RPPairing") {
                        TextField("49152", value: model.$rpPort, format: .number.grouping(.never))
                            .multilineTextAlignment(.trailing)
                            .keyboardType(.numberPad)
                    }
                    Button("Sprawdź połączenie") { model.testDevice() }
                        .disabled(!model.hasPairing || model.busy != nil)
                } header: {
                    Text("Urządzenie")
                } footer: {
                    Text("Włącz LocalDevVPN. Od iOS 26.4 potrzebny jest plik RPPairing.")
                }

                Section {
                    Toggle("Zwiększony limit pamięci", isOn: model.$increasedMemoryLimit)
                } header: {
                    Text("Instalacja na iPhonie")
                } footer: {
                    Text("ArivaStore prosi Apple o to uprawnienie dla każdej aplikacji instalowanej na ekranie głównym.")
                }

                Section {
                    TextField("Serwer anisette (puste = domyślny)", text: model.$anisetteURL)
                    TextField("X-Mme-Client-Info (puste = domyślny)", text: model.$clientInfo, axis: .vertical)
                    TextField("User-Agent (puste = domyślny)", text: model.$userAgent, axis: .vertical)
                } header: {
                    Text("Zaawansowane")
                } footer: {
                    Text("Gdy Apple znów zmieni logowanie, wpisz nowe wartości (Client-Info i User-Agent razem), wyloguj się i zaloguj ponownie.")
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            }
            .navigationTitle("Ustawienia")
            .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
                if case .success(let url) = result { model.importPairing(from: url) }
            }
        }
    }
}

struct CertificateView: View {
    @EnvironmentObject var model: Model
    let request: CertificateRequest
    @State private var selected: Certificate?
    private let own = ownCertificateSerials()

    private func reply(_ serial: String?) {
        request.answer(serial)
        model.certificateChoice = nil
    }

    private func isOwn(_ certificate: Certificate) -> Bool {
        own.contains(normalizedSerial(certificate.serial))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(request.certificates) { certificate in
                        Button { selected = certificate } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(certificate.machine ?? certificate.name ?? "Certyfikat")
                                Text("…\(String(certificate.serial.suffix(8)))")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                if isOwn(certificate) {
                                    Text("Nim jest podpisana ArivaStore. Nie wybieraj go.")
                                        .font(.caption.bold())
                                        .foregroundStyle(.red)
                                }
                            }
                        }
                    }
                } header: {
                    Text("Limit certyfikatów")
                } footer: {
                    Text("Wybierz certyfikat do unieważnienia, aby zrobić miejsce na nowy. Aplikacje nim podpisane mogą przestać się otwierać, dopóki nie zainstalujesz ich ponownie.")
                }
            }
            .navigationTitle("Certyfikaty")
            .toolbar {
                Button("Anuluj") { reply(nil) }
            }
            .confirmationDialog(
                "Unieważnić ten certyfikat?",
                isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } }),
                titleVisibility: .visible,
                presenting: selected
            ) { certificate in
                Button("Unieważnij", role: .destructive) { reply(certificate.serial) }
            } message: { certificate in
                Text(isOwn(certificate)
                     ? "ArivaStore przestanie się otwierać i trzeba ją będzie zainstalować z komputera."
                     : "Tej operacji nie można cofnąć.")
            }
        }
        .interactiveDismissDisabled()
    }
}

struct TwoFactorView: View {
    @EnvironmentObject var model: Model
    let request: TwoFactorRequest
    @State private var code = ""

    private func reply(_ value: TwoFactorReply) {
        request.answer(value)
        model.twoFactor = nil
    }

    var body: some View {
        NavigationStack {
            Form {
                if let error = request.params.lastError {
                    Text(error).foregroundStyle(.red)
                }
                Section("Kod weryfikacyjny") {
                    TextField("000000", text: $code)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                    Button("Potwierdź") { reply(.code(code.trimmingCharacters(in: .whitespaces))) }
                        .disabled(code.isEmpty)
                }
                Section("Nie dostałeś kodu?") {
                    if !request.params.unknown {
                        Button("Wyślij ponownie") { reply(.resend) }
                    }
                    if request.params.sms || request.params.unknown {
                        Button("Wyślij na moje urządzenia Apple") { reply(.devices) }
                    }
                    ForEach(request.params.numbers) { number in
                        Button("SMS na \(number.numberWithDialCode)") { reply(.sms(number.id)) }
                    }
                }
            }
            .navigationTitle("Weryfikacja")
            .toolbar {
                Button("Anuluj") { reply(.abort) }
            }
        }
        .interactiveDismissDisabled()
    }
}
