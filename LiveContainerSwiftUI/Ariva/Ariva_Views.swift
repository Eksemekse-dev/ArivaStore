import Darwin
import SwiftUI
import UniformTypeIdentifiers

@available(iOS 16.0, *)
struct ArivaStoreView: View {
    @EnvironmentObject var model: ArivaModel
    @State private var adding = false
    @State private var address = ""

    var body: some View {
        NavigationStack {
            List {
                if model.sources.isEmpty {
                    Text("Dodaj źródło przyciskiem +, aby zobaczyć aplikacje lub zainstaluj plik w zakładce „Instaluj IPA”.")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.sources, id: \.self) { url in
                    Section {
                        ForEach(model.catalogs[url]?.apps ?? []) { app in
                            NavigationLink { ArivaAppDetailView(app: app) } label: { ArivaAppRow(app: app) }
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
            .navigationTitle("Sklep")
            .task { await model.reload() }
            .refreshable { await model.reload() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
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
        }
    }
}

@available(iOS 16.0, *)
private struct ArivaAppIcon: View {
    let url: URL?
    let size: CGFloat
    var body: some View {
        AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color.secondary.opacity(0.2) }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.22))
    }
}

@available(iOS 16.0, *)
private struct ArivaAppRow: View {
    let app: ArivaStoreApp
    var body: some View {
        HStack(spacing: 12) {
            ArivaAppIcon(url: app.iconURL, size: 48)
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

@available(iOS 16.0, *)
private struct ArivaAppDetailView: View {
    @EnvironmentObject var model: ArivaModel
    let app: ArivaStoreApp
    var body: some View {
        List {
            HStack(spacing: 16) {
                ArivaAppIcon(url: app.iconURL, size: 80)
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

@available(iOS 16.0, *)
struct ArivaTargetChoiceView: View {
    @EnvironmentObject var model: ArivaModel
    let choice: ArivaPendingTargetChoice
    @State private var toLiveContainer = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Miejsce instalacji", selection: $toLiveContainer) {
                        Text("Aplikacje LC").tag(true)
                        Text("Na iPhonie").tag(false)
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text(choice.title)
                } footer: {
                    Text(toLiveContainer
                         ? "Aplikacja trafi do zakładki „Aplikacje LC”. Nie zużywa limitu aplikacji Apple ID."
                         : "Klasyczna instalacja na ekran główny iPhone'a przy użyciu certyfikatu Apple ID oraz LocalDevVPN.")
                }
            }
            .navigationTitle("Gdzie zainstalować?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Anuluj") { model.cancelTargetChoice(choice) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(toLiveContainer ? "Zainstaluj" : "Dalej") {
                        if toLiveContainer {
                            model.installInLiveContainer(choice)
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

@available(iOS 16.0, *)
struct ArivaInstalledView: View {
    @EnvironmentObject var model: ArivaModel

    var body: some View {
        NavigationStack {
            List {
                if model.installed.isEmpty {
                    Text("Nic tu jeszcze nie ma. Aplikacje zainstalowane w LiveContainer są w zakładce „Aplikacje LC”. Tutaj pojawiają się te zainstalowane na ekranie głównym iPhone'a.")
                        .foregroundStyle(.secondary)
                }

                ForEach(model.installed) { app in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.name).font(.headline)
                            if let expires = app.expires {
                                Text(expires < Date() ? "Podpis wygasł" : "Ważne do \(expires.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption)
                                    .foregroundStyle(expires < Date() ? .red : .secondary)
                            }
                        }
                        Spacer()
                        Button("Odśwież podpis") { model.refresh(app) }
                            .buttonStyle(.bordered)
                            .disabled(model.busy != nil)
                    }
                    .padding(.vertical, 4)
                    .swipeActions {
                        Button("Zapomnij", role: .destructive) { model.forget(app) }
                    }
                }
            }
            .navigationTitle("Na iPhonie")
            .toolbar {
                Button("Odśwież wszystko") { model.refreshAll() }
                    .disabled(model.installed.isEmpty || model.busy != nil)
            }
        }
    }
}

@available(iOS 16.0, *)
struct ArivaSettingsView: View {
    @EnvironmentObject var model: ArivaModel
    @State private var password = ""
    @State private var importing = false
    @AppStorage(ArivaBackground.enabledKey) private var backgroundRefresh = true

    var body: some View {
        NavigationStack {
            Form {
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
                    Toggle("Odświeżaj w tle codziennie", isOn: $backgroundRefresh)
                        .onChange(of: backgroundRefresh) { _ in ArivaBackground.schedule() }
                    if let status = UserDefaults.standard.string(forKey: ArivaBackground.statusKey) {
                        Text("Ostatnio: \(status)").font(.footnote).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Odświeżanie w tle")
                } footer: {
                    Text("iOS uruchamia to sam, zwykle w nocy lub na ładowarce, po 10:00, ale nie gwarantuje godziny. Potrzebny włączony LocalDevVPN. Dokładną porę da automatyzacja w Skrótach.")
                }

                ArivaMemorySection()

                Section {
                    Button("Eksportuj podpis (.p12)") { model.exportP12() }
                        .disabled(model.busy != nil)
                } header: {
                    Text("Certyfikat podpisu")
                } footer: {
                    Text("Zapisuje plik .p12 z certyfikatem, którym ArivaStore podpisuje aplikacje, razem z hasłem do niego. Przyda się np. w innym sideloaderze.")
                }

                Section {
                    Toggle("Zwiększony limit pamięci", isOn: model.$increasedMemoryLimit)
                } header: {
                    Text("Instalacja na iPhonie")
                } footer: {
                    Text("Aplikacja prosi Apple o to uprawnienie dla każdej aplikacji instalowanej na ekranie głównym iPhone'a.")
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
