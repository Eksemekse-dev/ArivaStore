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
    @AppStorage("defaultJITScript") var defaultJITScript = "universal.js"
    @AppStorage("hasLauncherShortcut") var hasLauncherShortcut = false
    @AppStorage("launcherWebURL") var launcherWebURL = "https://ais-pre-wsikjtppx3rhzlo7nvvjgm-742082803261.europe-west2.run.app/launch.html"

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
    @Published var shortcutSetupApp: InstalledApp?
    @Published var generatedPerAppShortcutURL: URL?
    @Published var generatedUniversalShortcutURL: URL?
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
        recoverSelfUpdate()
    }

    func reloadScripts() {
        jitScripts = JITEngine.loadScripts()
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
                bundleID: app.bundleIdentifier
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

    // MARK: Zimny start aplikacji w Ariva przez skrót + stronę przekierowania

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
        if !hasLauncherShortcut {
            prepareShortcutFiles(for: app)
            shortcutSetupApp = app
            return
        }
        run("Przygotowanie uruchomienia \(app.name)…") {
            try await self.signAndColdBootViaShortcut(app)
        }
    }

    @discardableResult
    func prepareShortcutFiles(for app: InstalledApp) -> (perApp: URL, universal: URL)? {
        guard let webURL = launchRedirectURL(for: app) else { return nil }
        guard let files = try? ArivaShortcutBuilder.writeShortcutFiles(
            for: app,
            launchURLString: webURL.absoluteString
        ) else {
            return nil
        }
        generatedPerAppShortcutURL = files.perApp
        generatedUniversalShortcutURL = files.universal
        return files
    }

    func createShortcutAndImport(_ app: InstalledApp, universal: Bool = false) {
        run("Generowanie i import skrótu dla \(app.name)…") {
            try await self.signGuestAppIfNeeded(app)

            guard let webURL = self.launchRedirectURL(for: app) else {
                throw CoreError(message: "Niepoprawny adres strony przekierowania launchera w Ustawieniach.")
            }
            let perAppData = try ArivaShortcutBuilder.buildBinaryShortcut(
                launchURLString: webURL.absoluteString,
                universal: false
            )
            let universalData = try ArivaShortcutBuilder.buildBinaryShortcut(
                launchURLString: webURL.absoluteString,
                universal: true
            )
            if let files = try? ArivaShortcutBuilder.writeShortcutFiles(
                for: app,
                launchURLString: webURL.absoluteString
            ) {
                self.generatedPerAppShortcutURL = files.perApp
                self.generatedUniversalShortcutURL = files.universal
            }

            let port = try await LocalShortcutServer.shared.serve(
                perAppData: perAppData,
                universalData: universalData
            )
            let endpoint = universal ? "ArivaStart.shortcut" : "app.shortcut"
            let shortcutTitle = ArivaShortcutBuilder.shortcutTitle(for: app.name, universal: universal)
            let localShortcutURL = "http://127.0.0.1:\(port)/\(endpoint)"

            var importComps = URLComponents(string: "shortcuts://import-shortcut")
            importComps?.queryItems = [
                URLQueryItem(name: "url", value: localShortcutURL),
                URLQueryItem(name: "name", value: shortcutTitle),
                URLQueryItem(name: "silent", value: "true"),
            ]

            self.hasLauncherShortcut = true
            self.shortcutSetupApp = nil

            guard let importURL = importComps?.url, await UIApplication.shared.open(importURL) else {
                throw CoreError(message: "Nie udało się otworzyć aplikacji Skróty. Możesz udostępnić lub zapisać plik .shortcut ręcznie.")
            }
        }
    }

    func launchDirectlyAndColdBoot(_ app: InstalledApp) {
        shortcutSetupApp = nil
        hasLauncherShortcut = true
        run("Uruchamianie \(app.name)…") {
            try await self.signAndColdBootViaShortcut(app, bypassShortcut: true)
        }
    }

    func launchRedirectURL(for app: InstalledApp) -> URL? {
        var comps = URLComponents(string: launcherWebURL.trimmingCharacters(in: .whitespacesAndNewlines))
        comps?.queryItems = [
            URLQueryItem(name: "app", value: app.name),
            URLQueryItem(name: "jit", value: app.autoJITOnLaunch ? "1" : "0"),
            URLQueryItem(name: "script", value: app.jitScriptIdOrDefault),
        ]
        return comps?.url
    }

    private func signGuestAppIfNeeded(_ app: InstalledApp) async throws {
        if !app.signedWithCert, let appPath = app.appPath {
            if teamID == nil {
                guard let password = Keychain.load(), !email.isEmpty else {
                    throw CoreError(message: "Zaloguj się na Apple ID w Ustawieniach, aby podpisać plik .app certyfikatem.")
                }
                busy = "Logowanie…"
                try await signIn(password: password)
            }
            busy = "Podpisywanie \(app.name).app certyfikatem…"
            var req = optionalDeviceRequest()
            req["app_path"] = appPath
            _ = try await Core.signGuestApp(req)
            if let idx = installed.firstIndex(where: { $0.id == app.id }) {
                installed[idx].signedWithCert = true
                try? JSONEncoder().encode(installed).write(to: Paths.installed, options: .atomic)
            }
        }
    }

    private func signAndColdBootViaShortcut(_ app: InstalledApp, bypassShortcut: Bool = false) async throws {
        try await signGuestAppIfNeeded(app)

        guard let webURL = launchRedirectURL(for: app) else {
            throw CoreError(message: "Niepoprawny adres strony przekierowania launchera w Ustawieniach.")
        }

        if !bypassShortcut {
            var perAppComps = URLComponents(string: "shortcuts://run-shortcut")
            perAppComps?.queryItems = [
                URLQueryItem(name: "name", value: ArivaShortcutBuilder.shortcutTitle(for: app.name, universal: false)),
            ]

            var universalComps = URLComponents(string: "shortcuts://run-shortcut")
            universalComps?.queryItems = [
                URLQueryItem(name: "name", value: "ArivaStart"),
                URLQueryItem(name: "input", value: "text"),
                URLQueryItem(name: "text", value: webURL.absoluteString),
            ]

            if let perAppURL = perAppComps?.url, await UIApplication.shared.open(perAppURL) {
                try? await Task.sleep(nanoseconds: 250_000_000)
                exit(0)
            }
            if let universalURL = universalComps?.url, await UIApplication.shared.open(universalURL) {
                try? await Task.sleep(nanoseconds: 250_000_000)
                exit(0)
            }
        }

        if await UIApplication.shared.open(webURL) {
            try? await Task.sleep(nanoseconds: 250_000_000)
            exit(0)
        } else {
            throw CoreError(message: "Nie udało się uruchomić skrótu ani strony przekierowania.")
        }
    }

    func importJITScript(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let fileName = url.lastPathComponent
        guard url.pathExtension.lowercased() == "js" else {
            message = "\(fileName) nie jest plikiem .js"
            return
        }
        do {
            let data = try Data(contentsOf: url)
            try data.write(to: Paths.scripts.appendingPathComponent(fileName), options: .atomic)
            reloadScripts()
            message = "Dodano skrypt \(fileName)."
        } catch {
            message = error.localizedDescription
        }
    }

    func activateJIT(for app: InstalledApp, scriptName: String, onLaunch: Bool = false) async {
        guard !jitRunning else { return }
        jitRunning = true
        jitLogs = ["Przygotowanie \(scriptName) dla \(app.name)..."]
        defer { jitRunning = false }

        let script = jitScripts.first(where: { $0.name == scriptName }) ?? jitScripts.first
        guard let script else {
            jitLogs.append("Błąd: brak dostępnego skryptu .js.")
            return
        }

        do {
            try await JITEngine.run(
                script: script,
                app: app,
                deviceRequest: optionalDeviceRequest(),
                onLaunch: onLaunch
            ) { line in
                Task { @MainActor in
                    self.jitLogs.append(line)
                }
            }
            jitLogs.append("JIT aktywny dla \(app.name) (\(script.name)).")
            if !onLaunch {
                if app.target == .iphone {
                    let opened = await openInstalledApp(bundleID: app.bundleID, urlScheme: app.urlScheme)
                    if !opened {
                        message = "Aktywowano JIT dla \(app.name). Otwórz aplikację z ekranu początkowego."
                    }
                } else {
                    launchInAriva(app)
                }
            }
        } catch {
            jitLogs.append("Błąd: \(error.localizedDescription)")
            if !onLaunch {
                message = error.localizedDescription
            }
        }
    }
}

private extension InstalledApp {
    var jitScriptIdOrDefault: String {
        jitScriptName.isEmpty ? "universal.js" : jitScriptName
    }
}
