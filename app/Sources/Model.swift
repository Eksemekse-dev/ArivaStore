import SwiftUI
import UIKit

@MainActor
final class Model: ObservableObject {
    @AppStorage("email") var email = ""
    @AppStorage("anisetteURL") var anisetteURL = ""
    @AppStorage("clientInfo") var clientInfo = ""
    @AppStorage("userAgent") var userAgent = ""
    @AppStorage("deviceIP") var deviceIP = "10.7.0.1"
    @AppStorage("rpPort") var rpPort = 49152
    @AppStorage("sources") private var sourceList = ""
    @AppStorage("increasedMemoryLimit") var increasedMemoryLimit = true

    @Published var catalogs: [URL: Source] = [:]
    @Published var installed: [InstalledApp] = []
    @Published var teamID: String?
    @Published var busy: String?
    @Published var progress: Double?
    @Published var message: String?
    @Published var twoFactor: TwoFactorRequest?
    @Published var certificateChoice: CertificateRequest?
    @Published var pending: PendingInstall?
    @Published var hasPairing = FileManager.default.fileExists(atPath: Paths.pairing.path)

    var sources: [URL] {
        sourceList.split(separator: "\n").compactMap { URL(string: String($0)) }
    }

    init() {
        if let data = try? Data(contentsOf: Paths.installed),
           let apps = try? JSONDecoder().decode([InstalledApp].self, from: data) {
            installed = apps
        }
        recoverSelfUpdate()
    }

    /// Jedna operacja naraz; błędy trafiają do alertu.
    private func run(_ title: String, _ work: @escaping () async throws -> Void) {
        guard busy == nil else { return }
        busy = title
        UIApplication.shared.isIdleTimerDisabled = true
        let background = UIApplication.shared.beginBackgroundTask()
        Task {
            do { try await work() } catch { message = error.localizedDescription }
            busy = nil
            progress = nil
            twoFactor = nil
            certificateChoice = nil
            UIApplication.shared.isIdleTimerDisabled = false
            UIApplication.shared.endBackgroundTask(background)
        }
    }

    // MARK: Konto

    func login(password: String) {
        run("Logowanie…") { try await self.signIn(password: password) }
    }

    private func signIn(password: String) async throws {
        let request: [String: Any] = [
            "data_dir": Paths.signing.path,
            "email": email.trimmingCharacters(in: .whitespaces),
            "password": password,
            "anisette_url": anisetteURL.trimmingCharacters(in: .whitespaces),
            "client_info": clientInfo,
            "user_agent": userAgent,
        ]
        let team = try await Core.login(request) { challenge in
            Task { @MainActor in self.twoFactor = challenge }
        }
        teamID = team.team_id
        Keychain.save(password)
    }

    func logout() {
        run("Wylogowywanie…") {
            await Core.logout()
            Keychain.delete()
            self.teamID = nil
        }
    }

    // MARK: Urządzenie

    private func deviceRequest() throws -> [String: Any] {
        guard hasPairing else { throw CoreError(message: "Zaimportuj plik parowania w Ustawieniach.") }
        return [
            "pairing_path": Paths.pairing.path,
            "device_ip": deviceIP,
            "rp_port": rpPort,
            "fallback_ips": wifiAddresses(),
        ]
    }

    func importPairing(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            try Data(contentsOf: url).write(to: Paths.pairing, options: [.atomic, .completeFileProtection])
            hasPairing = true
        } catch {
            message = error.localizedDescription
        }
    }

    func testDevice() {
        run("Łączenie z urządzeniem…") {
            let info = try await Core.checkDevice(try self.deviceRequest())
            self.message = "Połączono: \(info.name)"
        }
    }

    // MARK: Źródła

    func addSource(_ text: String) {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme == "https" else {
            message = "Adres źródła musi zaczynać się od https://"
            return
        }
        guard !sources.contains(url) else { return }
        sourceList = (sources + [url]).map(\.absoluteString).joined(separator: "\n")
        Task { await reload() }
    }

    func removeSource(_ url: URL) {
        sourceList = sources.filter { $0 != url }.map(\.absoluteString).joined(separator: "\n")
        catalogs[url] = nil
    }

    func reload() async {
        for url in sources {
            do {
                let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
                let (data, _) = try await URLSession.shared.data(for: request)
                catalogs[url] = try JSONDecoder().decode(Source.self, from: data)
            } catch {
                message = "Źródło \(url.host ?? url.absoluteString): \(error.localizedDescription)"
            }
        }
    }

    // MARK: Instalacja

    func install(_ app: StoreApp) {
        guard let url = app.latestURL, url.scheme == "https" else {
            message = "Ta aplikacja nie ma adresu pobierania https."
            return
        }
        run("Pobieranie \(app.name)…") {
            let (file, response) = try await URLSession.shared.download(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw CoreError(message: "Serwer nie zwrócił pliku IPA.")
            }
            let name = UUID().uuidString + ".ipa"
            try FileManager.default.moveItem(at: file, to: Paths.ipas.appendingPathComponent(name))
            self.pending = PendingInstall(ipa: name, title: app.name)
        }
    }

    func installFile(_ url: URL) {
        run("Kopiowanie…") {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let name = UUID().uuidString + ".ipa"
            try FileManager.default.copyItem(at: url, to: Paths.ipas.appendingPathComponent(name))
            self.pending = PendingInstall(ipa: name, title: url.deletingPathExtension().lastPathComponent)
        }
    }

    func confirm(_ item: PendingInstall, options: InstallOptions) {
        pending = nil
        run("Instalowanie \(item.title)…") {
            try await self.sideload(ipa: item.ipa, title: item.title, options: options)
        }
    }

    func cancel(_ item: PendingInstall) {
        pending = nil
        Paths.remove(ipa: item.ipa)
    }

    private func options(for app: InstalledApp) -> InstallOptions {
        app.options ?? InstallOptions(increasedMemoryLimit: increasedMemoryLimit)
    }

    func refresh(_ app: InstalledApp) {
        run("Odświeżanie \(app.name)…") {
            try await self.sideload(ipa: app.ipa, title: app.name, options: self.options(for: app))
        }
    }

    func refreshAll() {
        // Własna aplikacja na końcu: iOS zamyka ją przy aktualizacji.
        let own = Bundle.main.bundleIdentifier
        let apps = installed.filter { $0.bundleID != own } + installed.filter { $0.bundleID == own }
        run("Odświeżanie…") {
            for app in apps {
                try await self.sideload(ipa: app.ipa, title: app.name, options: self.options(for: app))
            }
        }
    }

    private func sideload(ipa: String, title: String, options: InstallOptions) async throws {
        let file = Paths.ipas.appendingPathComponent(ipa)
        var keep = installed.contains { $0.ipa == ipa }
        defer { if !keep { Paths.remove(ipa: ipa) } }

        if teamID == nil {
            guard let password = Keychain.load(), !email.isEmpty else {
                throw CoreError(message: "Zaloguj się na Apple ID w Ustawieniach.")
            }
            busy = "Logowanie…"
            try await signIn(password: password)
        }

        busy = "Instalowanie \(title)…"
        progress = 0
        var request = try deviceRequest()
        request["ipa_path"] = file.path
        request["increased_memory_limit"] = options.increasedMemoryLimit
        let mods = Paths.mods(ipa)
        request["mods"] = [
            "name": options.name,
            "bundle_id": options.bundleID,
            "icon_files": options.hasIcon ? iconSizes.map { mods.appendingPathComponent($0.name).path } : [],
            "dylibs": options.dylibs.map { mods.appendingPathComponent($0).path },
        ] as [String: Any]
        // Przy instalacji samego siebie iOS zamyka proces, zanim wróci wynik.
        UserDefaults.standard.set(ipa, forKey: "pendingIPA")
        UserDefaults.standard.set(Date(), forKey: "pendingDate")
        defer { UserDefaults.standard.removeObject(forKey: "pendingIPA") }
        let result = try await Core.install(request, progress: { fraction in
            Task { @MainActor in self.progress = min(fraction, 1) }
        }, choose: { choice in
            Task { @MainActor in self.certificateChoice = choice }
        })

        let bundleID = result.bundle_id ?? ipa
        let record = InstalledApp(
            bundleID: bundleID,
            name: result.name ?? title,
            version: result.version,
            expires: result.expires.flatMap { ISO8601DateFormatter().date(from: $0) },
            ipa: ipa,
            options: options)
        keep = true
        try save(record)
        if options.increasedMemoryLimit && result.memory_limit != true {
            message = "Zainstalowano, ale Apple nie przyznało zwiększonego limitu pamięci."
        }
    }

    private func save(_ record: InstalledApp) throws {
        let bundleID = record.bundleID
        let ipa = record.ipa
        if let old = installed.first(where: { $0.bundleID == bundleID }), old.ipa != ipa {
            Paths.remove(ipa: old.ipa)
        }
        installed.removeAll { $0.bundleID == bundleID }
        installed.append(record)
        try JSONEncoder().encode(installed).write(to: Paths.installed, options: .atomic)
        scheduleExpiryReminder(for: record)
    }

    /// Jeśli poprzedni proces zginął w trakcie, a nasz profil jest nowszy
    /// niż początek instalacji, to była udana aktualizacja ArivaStore.
    private func recoverSelfUpdate() {
        let defaults = UserDefaults.standard
        defer { defaults.removeObject(forKey: "pendingIPA") }
        guard let ipa = defaults.string(forKey: "pendingIPA"),
              let started = defaults.object(forKey: "pendingDate") as? Date,
              let bundleID = Bundle.main.bundleIdentifier,
              let profile = ownProfile(),
              let created = profile["CreationDate"] as? Date,
              created > started.addingTimeInterval(-300) else { return }
        try? save(InstalledApp(
            bundleID: bundleID,
            name: "ArivaStore",
            version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
            expires: profile["ExpirationDate"] as? Date,
            ipa: ipa))
    }

    /// Usuwa wpis i zachowany plik IPA; aplikację usuwa się z ekranu początkowego.
    func forget(_ app: InstalledApp) {
        Paths.remove(ipa: app.ipa)
        installed.removeAll { $0.bundleID == app.bundleID }
        try? JSONEncoder().encode(installed).write(to: Paths.installed, options: .atomic)
    }
}
