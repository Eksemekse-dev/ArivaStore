import Darwin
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
    @AppStorage("autoJITDefault") var autoJITDefault = true
    @AppStorage("defaultJITScript") var defaultJITScript = "auto"

    @Published var catalogs: [URL: Source] = [:]
    @Published var installed: [InstalledApp] = []
    @Published var teamID: String?
    @Published var busy: String?
    @Published var progress: Double?
    @Published var message: String?
    @Published var twoFactor: TwoFactorRequest?
    @Published var certificateChoice: CertificateRequest?
    @Published var targetChoice: PendingTargetChoice?
    @Published var pending: PendingInstall?
    @Published var hasPairing = FileManager.default.fileExists(atPath: Paths.pairing.path)

    @Published var jitScripts: [JITScript] = []
    @Published var jitLogs: [String] = []
    @Published var jitRunning = false

    var sources: [URL] {
        sourceList.split(separator: "\n").compactMap { URL(string: String($0)) }
    }

    init() {
        if let data = try? Data(contentsOf: Paths.installed),
           let apps = try? JSONDecoder().decode([InstalledApp].self, from: data) {
            installed = apps
        }
        reloadScripts()
        replaceMissingScripts()
        recoverSelfUpdate()
    }

    func reloadScripts() {
        jitScripts = JITScripts.load()
    }

    /// Po aktualizacji zapisane ustawienia mogą wskazywać skrypty, których już nie ma.
    private func replaceMissingScripts() {
        let names = Set(jitScripts.map(\.name))
        if !names.contains(defaultJITScript) { defaultJITScript = JITScripts.automatic.name }
        for idx in installed.indices where !names.contains(installed[idx].jitScriptName) {
            installed[idx].jitScriptName = JITScripts.automatic.name
        }
    }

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

    private func optionalDeviceRequest() -> [String: Any] {
        var req: [String: Any] = [
            "device_ip": deviceIP,
            "rp_port": rpPort,
            "fallback_ips": wifiAddresses(),
        ]
        if hasPairing {
            req["pairing_path"] = Paths.pairing.path
        }
        return req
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

    // MARK: Instalacja (W Ariva lub Na iPhonie)

    func install(_ app: StoreApp) {
        guard let url = app.latestURL, url.scheme == "https" else {
            message = "Ta aplikacja nie ma adresu pobierania https."
            return
        }
        run("Pobieranie \(app.name)…") {
            let (temp, _) = try await URLSession.shared.download(from: url)
            let ipa = UUID().uuidString + ".ipa"
            try FileManager.default.moveItem(at: temp, to: Paths.ipas.appendingPathComponent(ipa))
            self.targetChoice = PendingTargetChoice(
                ipa: ipa,
                title: app.name,
                bundleID: app.bundleIdentifier,
                sourceURL: url
            )
        }
    }

    func installFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let ipa = UUID().uuidString + ".ipa"
        do {
            try FileManager.default.copyItem(at: url, to: Paths.ipas.appendingPathComponent(ipa))
            targetChoice = PendingTargetChoice(
                ipa: ipa,
                title: url.deletingPathExtension().lastPathComponent,
                bundleID: nil
            )
        } catch {
            message = error.localizedDescription
        }
    }

    func cancelTargetChoice(_ choice: PendingTargetChoice) {
        Paths.remove(ipa: choice.ipa)
        targetChoice = nil
    }

    func chooseIphoneInstall(_ choice: PendingTargetChoice) {
        targetChoice = nil
        pending = PendingInstall(ipa: choice.ipa, title: choice.title)
    }

    func installInAriva(_ choice: PendingTargetChoice, autoJIT: Bool, scriptName: String) {
        targetChoice = nil
        run("Instalowanie \(choice.title) w Ariva…") {
            let file = Paths.ipas.appendingPathComponent(choice.ipa)
            let containerDir = UUID().uuidString
            let dest = Paths.arivaApps.appendingPathComponent(containerDir)
            let unpacked = try await Core.unpackIPA([
                "ipa_path": file.path,
                "dest_dir": dest.path,
            ])

            var signed = false
            if let appPath = unpacked.app_path {
                if self.teamID == nil, let password = Keychain.load(), !self.email.isEmpty {
                    try? await self.signIn(password: password)
                }
                if self.teamID != nil {
                    self.busy = "Podpisywanie \(choice.title).app certyfikatem…"
                    var req = self.optionalDeviceRequest()
                    req["app_path"] = appPath
                    if let res = try? await Core.signGuestApp(req) {
                        signed = res.signed
                    }
                }
            }

            let bundleID = unpacked.bundle_id ?? choice.bundleID ?? choice.ipa
            let record = InstalledApp(
                bundleID: bundleID,
                name: unpacked.name ?? choice.title,
                version: unpacked.version,
                expires: nil,
                ipa: choice.ipa,
                options: nil,
                target: .ariva,
                autoJITOnLaunch: autoJIT,
                jitScriptName: scriptName,
                containerDir: containerDir,
                executableName: unpacked.executable,
                appPath: unpacked.app_path,
                urlScheme: unpacked.url_scheme,
                signedWithCert: signed
            )
            try self.save(record)
            self.message = signed
                ? "Zainstalowano i podpisano \(record.name) w ArivaStore."
                : "Zainstalowano \(record.name) w ArivaStore. Zaloguj się w Ustawieniach, aby podpisać plik .app certyfikatem przy starcie."
        }
    }

    func installInLiveContainer(_ choice: PendingTargetChoice, autoJIT: Bool) {
        targetChoice = nil
        run("Przekazywanie \(choice.title) do LiveContainer…") {
            var keep = false
            defer { if !keep { Paths.remove(ipa: choice.ipa) } }

            // Rozpakowujemy tymczasowo tylko po to, by odczytać bundle ID.
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: temp) }
            let info = try await Core.unpackIPA([
                "ipa_path": Paths.ipas.appendingPathComponent(choice.ipa).path,
                "dest_dir": temp.path,
            ])
            guard let bundleID = info.bundle_id ?? choice.bundleID else {
                throw CoreError(message: "Nie można odczytać bundle ID z pliku IPA.")
            }

            if let source = choice.sourceURL, let url = LiveContainer.installURL(source: source) {
                guard await UIApplication.shared.open(url, options: [:]) else {
                    throw CoreError(message: LiveContainer.notInstalled)
                }
            }

            try self.save(InstalledApp(
                bundleID: bundleID,
                name: info.name ?? choice.title,
                version: info.version,
                ipa: choice.ipa,
                target: .liveContainer,
                autoJITOnLaunch: autoJIT,
                jitScriptName: JITScripts.automatic.name,
                sourceURL: choice.sourceURL))
            keep = true
            if choice.sourceURL == nil {
                self.message = "Dodano. W Moje aplikacje użyj „Udostępnij IPA” i wybierz LiveContainer, aby dokończyć instalację."
            }
        }
    }

    func reinstallInLiveContainer(_ app: InstalledApp) {
        guard let source = app.sourceURL, let url = LiveContainer.installURL(source: source) else { return }
        run("Otwieranie LiveContainer…") {
            guard await UIApplication.shared.open(url, options: [:]) else {
                throw CoreError(message: LiveContainer.notInstalled)
            }
        }
    }

    func launchInLiveContainer(_ app: InstalledApp) {
        run("Otwieranie LiveContainer…") { try await self.openInLiveContainer(app, jit: app.autoJITOnLaunch) }
    }

    private func openInLiveContainer(_ app: InstalledApp, jit: Bool) async throws {
        guard let url = LiveContainer.launchURL(bundleID: app.bundleID, jit: jit),
              await UIApplication.shared.open(url, options: [:]) else {
            throw CoreError(message: LiveContainer.notInstalled)
        }
    }

    func cancel(_ item: PendingInstall) {
        Paths.remove(ipa: item.ipa)
        pending = nil
    }

    func confirm(_ item: PendingInstall, options: InstallOptions) {
        pending = nil
        run("Instalowanie \(item.title)…") {
            try await self.sideload(ipa: item.ipa, title: item.title, options: options)
        }
    }

    private func options(for app: InstalledApp) -> InstallOptions {
        app.options ?? InstallOptions(increasedMemoryLimit: increasedMemoryLimit)
    }

    func refresh(_ app: InstalledApp) {
        guard app.target == .iphone else { return }
        run("Odświeżanie \(app.name)…") {
            try await self.sideload(ipa: app.ipa, title: app.name, options: self.options(for: app))
        }
    }

    func refreshAll() {
        let own = Bundle.main.bundleIdentifier
        let iphoneApps = installed.filter { $0.target == .iphone }
        let apps = iphoneApps.filter { $0.bundleID != own } + iphoneApps.filter { $0.bundleID == own }
        guard !apps.isEmpty else { return }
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
            options: options,
            target: .iphone,
            autoJITOnLaunch: false,
            jitScriptName: defaultJITScript,
            urlScheme: result.url_scheme
        )
        keep = true
        try save(record)
        if options.increasedMemoryLimit && result.memory_limit != true {
            message = "Zainstalowano, ale Apple nie przyznało zwiększonego limitu pamięci."
        }
    }

    private func save(_ record: InstalledApp) throws {
        let id = record.id
        let ipa = record.ipa
        if let old = installed.first(where: { $0.id == id }), old.ipa != ipa {
            Paths.remove(ipa: old.ipa, containerDir: old.containerDir)
        }
        installed.removeAll { $0.id == id }
        installed.append(record)
        try JSONEncoder().encode(installed).write(to: Paths.installed, options: .atomic)
        if record.target == .iphone {
            scheduleExpiryReminder(for: record)
        }
    }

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
            ipa: ipa,
            target: .iphone))
    }

    func forget(_ app: InstalledApp) {
        Paths.remove(ipa: app.ipa, containerDir: app.containerDir)
        installed.removeAll { $0.id == app.id }
        try? JSONEncoder().encode(installed).write(to: Paths.installed, options: .atomic)
    }

    // MARK: Zimny start aplikacji w Ariva przez natywny launcher iOS (bez serwera HTTP i bez Skrótów)

    func setAutoJIT(for app: InstalledApp, enabled: Bool) {
        guard let idx = installed.firstIndex(where: { $0.id == app.id }) else { return }
        installed[idx].autoJITOnLaunch = enabled
        try? JSONEncoder().encode(installed).write(to: Paths.installed, options: .atomic)
    }

    func setJITScript(for app: InstalledApp, scriptName: String) {
        guard let idx = installed.firstIndex(where: { $0.id == app.id }) else { return }
        installed[idx].jitScriptName = scriptName
        try? JSONEncoder().encode(installed).write(to: Paths.installed, options: .atomic)
    }

    func launchInAriva(_ app: InstalledApp) {
        run("Przygotowanie uruchomienia \(app.name)…") {
            try await self.signAndColdBoot(app, jit: app.autoJITOnLaunch, scriptName: app.jitScriptName)
        }
    }

    private func decodeHexData(_ hex: String) -> Data? {
        let chars = Array(hex.utf8)
        guard chars.count % 2 == 0, !chars.isEmpty else { return nil }
        var data = Data(capacity: chars.count / 2)
        var i = 0
        while i < chars.count {
            let pair = String(decoding: chars[i..<(i + 2)], as: UTF8.self)
            guard let byte = UInt8(pair, radix: 16) else { return nil }
            data.append(byte)
            i += 2
        }
        return data
    }

    private func signGuestAppIfNeeded(_ app: InstalledApp) async throws {
        guard let appURL = GuestBinaryLoader.resolveAppURL(for: app) else {
            throw CoreError(message: "Nie znaleziono rozpakowanego pakietu .app dla \(app.name).")
        }
        guard let exeURL = GuestBinaryLoader.executableURL(for: app) else {
            throw CoreError(message: "Brak pliku wykonywalnego w pakiecie \(app.name).app.")
        }

        let isDylib = GuestBinaryLoader.isMachODylib(at: exeURL)
        var sigError: NSString?
        let sigValid = app.signedWithCert && isDylib && ArivaSecuritySigner.verifyExecutableSignature(atPath: exeURL.path, errorMessage: &sigError)
        if sigValid {
            return
        }

        if teamID == nil {
            guard let password = Keychain.load(), !email.isEmpty else {
                throw CoreError(message: "Zaloguj się na Apple ID w Ustawieniach, aby podpisać plik .app certyfikatem.")
            }
            busy = "Logowanie…"
            try await signIn(password: password)
        }

        busy = "Konwersja i podpisywanie \(app.name).app certyfikatem…"
        let req: [String: Any] = [
            "app_path": appURL.path,
            "data_dir": Paths.signing.path,
        ]
        let signRes = try await Core.signGuestApp(req)

        if let ownTeam = ArivaSecuritySigner.ownTeamIdentifier(),
           let certTeam = signRes.team_id,
           ownTeam != certTeam {
            throw CoreError(message: "Zalogowane Apple ID ma inny Team ID (\(certTeam)) niż zainstalowana ArivaStore (\(ownTeam)). Użyj tego samego Apple ID lub włącz JIT.")
        }

        guard let p12Hex = signRes.p12_hex,
              let p12Data = decodeHexData(p12Hex),
              let p12Pass = signRes.password else {
            throw CoreError(message: "Rdzeń nie zwrócił certyfikatu podpisującego PKCS#12.")
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try ArivaSecuritySigner.signGuestBundle(at: appURL, p12Data: p12Data, password: p12Pass)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }

        var verifyErr: NSString?
        guard ArivaSecuritySigner.verifyExecutableSignature(atPath: exeURL.path, errorMessage: &verifyErr) else {
            let detail = verifyErr as String? ?? "nieznany błąd"
            throw CoreError(message: "Podpis \(app.name).app został odrzucony przez iOS: \(detail)")
        }

        if let idx = installed.firstIndex(where: { $0.id == app.id }) {
            installed[idx].signedWithCert = true
            installed[idx].appPath = appURL.path
            try? JSONEncoder().encode(installed).write(to: Paths.installed, options: .atomic)
        }
    }

    private func buildColdBootSchemeURL(for app: InstalledApp) -> URL {
        var comps = URLComponents()
        comps.scheme = "arivastore"
        comps.host = "start"
        comps.queryItems = [
            URLQueryItem(name: "app", value: app.name),
            URLQueryItem(name: "jit", value: "0"),
        ]
        return comps.url ?? URL(string: "arivastore://start")!
    }

    private func signAndColdBoot(_ app: InstalledApp, jit: Bool, scriptName: String) async throws {
        try await signGuestAppIfNeeded(app)
        busy = "Uruchamianie \(app.name)…"

        if jit {
            try await coldBootThroughStikDebug(app, scriptName: scriptName)
        } else {
            try await coldBootNatively(app)
        }
    }

    /// StikDebug uruchamia ArivaStore na nowo pod debuggerem, a `main.swift` startuje wybraną .app.
    /// JIT dotyczy procesu, więc włączony przed restartem przepadłby.
    private func coldBootThroughStikDebug(_ app: InstalledApp, scriptName: String) async throws {
        guard ArivaJITStatus.hasGetTaskAllow() else {
            throw CoreError(message: "ArivaStore nie ma uprawnienia get-task-allow. Zainstaluj ją ponownie, podpisując certyfikatem deweloperskim (Apple ID).")
        }
        guard let ownID = Bundle.main.bundleIdentifier else {
            throw CoreError(message: "Nie można odczytać bundle ID ArivaStore.")
        }
        let url = try StikDebug.enableJITURL(bundleID: ownID, script: JITScripts.named(scriptName))

        // Dłuższy czas ważności: StikDebug prosi o potwierdzenie i zestawia tunel.
        PendingColdBoot.save(appName: app.bundleID, jit: true, scriptName: scriptName, ttlSeconds: 180)
        guard await UIApplication.shared.open(url, options: [:]) else {
            PendingColdBoot.clear()
            throw CoreError(message: StikDebug.notInstalled)
        }
        // Kończymy proces, żeby StikDebug uruchomił nowy, zamiast wrócić do tego.
        kill(getpid(), SIGKILL)
    }

    private func coldBootNatively(_ app: InstalledApp) async throws {
        PendingColdBoot.save(appName: app.bundleID, jit: false, scriptName: app.jitScriptName, ttlSeconds: 45)
        let launchURL = buildColdBootSchemeURL(for: app)

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            ArivaNativeLauncher.relaunchAriva(with: launchURL) { success, errMsg in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: CoreError(message: errMsg ?? "Nie udało się uruchomić natywnego launchera iOS."))
                }
            }
        }
    }

    /// Zwraca nazwę dodanego skryptu.
    @discardableResult
    func importJITScript(from url: URL) -> String? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let fileName = url.lastPathComponent
        guard url.pathExtension.lowercased() == "js" else {
            message = "\(fileName) nie jest plikiem .js"
            return nil
        }
        guard !["universal.js", "legacy.js"].contains(fileName) else {
            message = "Nazwa \(fileName) jest zajęta przez skrypt StikDebug. Zmień nazwę pliku."
            return nil
        }
        do {
            let data = try Data(contentsOf: url)
            guard !JITScripts.isOldArivaScript(String(decoding: data, as: UTF8.self)) else {
                message = "To skrypt dla starego silnika Ariva. Potrzebny jest skrypt w formacie StikDebug."
                return nil
            }
            try data.write(to: Paths.scripts.appendingPathComponent(fileName), options: .atomic)
            reloadScripts()
            message = "Dodano skrypt \(fileName)."
            return fileName
        } catch {
            message = error.localizedDescription
            return nil
        }
    }

    func activateJIT(for app: InstalledApp, scriptName: String) async {
        guard !jitRunning, busy == nil else { return }
        jitRunning = true
        jitLogs = []
        defer { jitRunning = false }

        do {
            switch app.target {
            case .iphone:
                let url = try StikDebug.enableJITURL(bundleID: app.bundleID, script: JITScripts.named(scriptName))
                jitLogs.append("Otwieram StikDebug dla \(app.name) (\(app.bundleID))…")
                guard await UIApplication.shared.open(url, options: [:]) else {
                    throw CoreError(message: StikDebug.notInstalled)
                }
                jitLogs.append("Żądanie wysłane. Wynik pokaże StikDebug.")
            case .ariva:
                jitLogs.append("Podpisuję \(app.name) i przekazuję ArivaStore do StikDebug…")
                busy = "Przygotowanie uruchomienia \(app.name)…"
                defer { busy = nil }
                try await signAndColdBoot(app, jit: true, scriptName: scriptName)
            case .liveContainer:
                jitLogs.append("Otwieram \(app.name) w LiveContainer z JIT…")
                try await openInLiveContainer(app, jit: true)
                jitLogs.append("Żądanie wysłane. JIT włącza LiveContainer przez ustawiony w nim JIT Enabler.")
            }
        } catch {
            jitLogs.append("Błąd: \(error.localizedDescription)")
            message = error.localizedDescription
        }
    }
}
