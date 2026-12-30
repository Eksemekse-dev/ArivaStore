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
                        Text("Na iPhonie").tag(InstallTarget.iphone)
                        Text("LiveContainer").tag(InstallTarget.liveContainer)
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text(choice.title)
                } footer: {
                    Text(footer)
                }

                if target == .ariva {
                    Section("JIT przy uruchomieniu") {
                        Toggle("Włączaj JIT", isOn: $autoJIT)
                        Picker("Skrypt .js", selection: $selectedScript) {
                            ForEach(model.jitScripts) { script in
                                Text(script.name).tag(script.name)
                            }
                        }
                    }
                } else if target == .liveContainer {
                    Section("JIT w LiveContainer") {
                        Toggle("Uruchamiaj z JIT", isOn: $autoJIT)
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
                    Button(target == .iphone ? "Dalej" : "Zainstaluj") {
                        switch target {
                        case .ariva:
                            model.installInAriva(choice, autoJIT: autoJIT, scriptName: selectedScript)
                        case .iphone:
                            model.chooseIphoneInstall(choice)
                        case .liveContainer:
                            model.installInLiveContainer(choice, autoJIT: autoJIT)
                        }
                    }
                }
            }
        }
        .interactiveDismissDisabled()
    }

    private var footer: String {
        switch target {
        case .ariva:
            return "Aplikacja zostanie rozpakowana wewnątrz ArivaStore. Nie zużywa limitu aplikacji Apple ID."
        case .iphone:
            return "Klasyczna instalacja na ekran główny iPhone'a przy użyciu certyfikatu Apple ID oraz LocalDevVPN."
        case .liveContainer:
            return "Instalacja i uruchamianie w osobno zainstalowanej aplikacji LiveContainer."
        }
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
        case 3: return model.installed.filter { $0.target == .liveContainer }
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
                    Text("LC").tag(3)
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
                                Text(app.target.title)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                if app.target == .iphone, let expires = app.expires {
                                    Text(expires < Date() ? "Podpis wygasł" : "Ważne do \(expires.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption)
                                        .foregroundStyle(expires < Date() ? .red : .secondary)
                                }
                            }
                            Spacer()
                            switch app.target {
                            case .ariva:
                                Button("Uruchom") { model.launchInAriva(app) }
                                    .buttonStyle(.borderedProminent)
                                    .disabled(model.busy != nil)
                            case .liveContainer:
                                Button("Uruchom") { model.launchInLiveContainer(app) }
                                    .buttonStyle(.borderedProminent)
                                    .disabled(model.busy != nil)
                            case .iphone:
                                Button("Odśwież") { model.refresh(app) }
                                    .buttonStyle(.bordered)
                                    .disabled(model.busy != nil)
                            }
                        }

                        if app.target == .ariva {
                            Toggle("JIT przy starcie", isOn: Binding(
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
                        } else if app.target == .liveContainer {
                            Toggle("Uruchamiaj z JIT", isOn: Binding(
                                get: { app.autoJITOnLaunch },
                                set: { model.setAutoJIT(for: app, enabled: $0) }
                            ))
                            .font(.caption)

                            // Dwa przyciski w jednym wierszu listy muszą mieć własny styl.
                            HStack {
                                ShareLink("Udostępnij IPA", item: Paths.ipas.appendingPathComponent(app.ipa))
                                    .buttonStyle(.borderless)
                                if app.sourceURL != nil {
                                    Spacer()
                                    Button("Zainstaluj ponownie") { model.reinstallInLiveContainer(app) }
                                        .buttonStyle(.borderless)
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

struct JITActivatorView: View {
    @EnvironmentObject var model: Model
    @State private var selectedAppID: String = ""
    @State private var selectedScriptName: String = "auto"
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
                                Text("\(app.name) (\(app.target.title))")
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

                if selectedApp?.target == .liveContainer {
                    Section("Silnik: LiveContainer") {
                        Text("W ustawieniach LiveContainer wybierz JIT Enabler: StikDebug. Skrypt JIT ustawia się tam osobno dla każdej aplikacji.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section {
                        Picker("Skrypt .js", selection: $selectedScriptName) {
                            ForEach(model.jitScripts) { script in
                                Text(script.name).tag(script.name)
                            }
                        }
                        if let script = selectedScript {
                            Text(script.description)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if !script.isBundled {
                                DisclosureGroup("Podgląd kodu .js") {
                                    ScrollView(.horizontal) {
                                        Text(script.code)
                                            .font(.caption2.monospaced())
                                            .padding(.vertical, 4)
                                    }
                                }
                            }
                        }
                        Button("Importuj własny plik .js") { importingScript = true }
                        Button("Przygotuj JIT (sprawdź silnik)") { model.prepareJIT() }
                            .disabled(model.busy != nil)
                    } header: {
                        Text("Silnik: StikDebug (wbudowany)")
                    } footer: {
                        Text("Wymaga iOS 17.4+, pliku RPPairing z Ustawień i włączonego LocalDevVPN. Skrypt jest używany tylko na urządzeniach z TXM (iOS 26+).")
                    }
                }

                Section {
                    Button {
                        guard let app = selectedApp else { return }
                        Task {
                            await model.activateJIT(for: app, scriptName: selectedScriptName)
                        }
                    } label: {
                        HStack {
                            Image(systemName: "bolt.fill")
                            Text(model.jitRunning ? "Aktywacja w toku…" : "Aktywuj JIT")
                        }
                    }
                    .disabled(selectedApp == nil || model.jitRunning || model.busy != nil)
                }

                Section("Dziennik") {
                    if model.jitLogs.isEmpty {
                        Text("Wybierz aplikację i naciśnij Aktywuj JIT.")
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
                    if let name = model.importJITScript(from: url) {
                        selectedScriptName = name
                    }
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
                    Toggle("JIT dla nowych aplikacji", isOn: model.$autoJITDefault)
                    Picker("Domyślny skrypt .js", selection: model.$defaultJITScript) {
                        ForEach(model.jitScripts) { script in
                            Text(script.name).tag(script.name)
                        }
                    }
                } header: {
                    Text("JIT (wbudowany StikDebug)")
                } footer: {
                    Text("Gdy włączone, nowe aplikacje w Ariva startują z JIT. Silnik: StikJIT (MPL-2.0), szczegóły w THIRD_PARTY.md.")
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
