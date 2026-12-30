import Darwin
import SwiftUI
import UIKit

func arivaTr(_ pl: String, _ en: String) -> String {
    (UserDefaults.standard.string(forKey: "arivaLanguage") ?? "en") == "en" ? en : pl
}

enum ArivaDeviceInstallState: String {
    case unknown
    case verified
    case notInstalled
    case mismatch
}

@MainActor
final class ArivaModel: ObservableObject {
    @AppStorage("email") var email = ""
    @AppStorage("anisetteURL") var anisetteURL = ""
    @AppStorage("clientInfo") var clientInfo = ""
    @AppStorage("userAgent") var userAgent = ""
    @AppStorage("deviceIP") var deviceIP = "10.7.0.1"
    @AppStorage("rpPort") var rpPort = 49152
    @AppStorage("sources") private var sourceList = ""
    @AppStorage("increasedMemoryLimit") var increasedMemoryLimit = true
    @AppStorage("arivaAccentHex") var accentHex = "#0A84FF"
    @AppStorage("arivaLiquidGlass") var liquidGlass = false
    @AppStorage("arivaGlassIntensity") var glassIntensity = "standard"
    @AppStorage("arivaColorSchemeMode") var colorSchemeMode = "system"
    @AppStorage("arivaLanguage") var language = "en"

    @Published var deviceAppVerification: [String: ArivaDeviceInstallState] = [:]
    @Published var lastVerifiedAt: Date?
    @Published var isVerifyingDeviceApps = false

    var isEnglish: Bool { language == "en" }

    func tr(_ pl: String, _ en: String) -> String {
        isEnglish ? en : pl
    }

    var preferredColorScheme: ColorScheme? {
        switch colorSchemeMode {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    var accentColor: Color {
        Color(arivaHex: accentHex)
    }

    var glassOpacityLight: Double {
        switch glassIntensity {
        case "subtle": return 0.78
        case "deep": return 0.50
        default: return 0.64
        }
    }

    var glassOpacityDark: Double {
        switch glassIntensity {
        case "subtle": return 0.70
        case "deep": return 0.42
        default: return 0.55
        }
    }

    func toggleDarkMode(currentScheme: ColorScheme) {
        withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
            if colorSchemeMode == "dark" {
                colorSchemeMode = "light"
            } else if colorSchemeMode == "light" {
                colorSchemeMode = "dark"
            } else {
                colorSchemeMode = currentScheme == .dark ? "light" : "dark"
            }
        }
    }

    func installState(for bundleID: String) -> ArivaDeviceInstallState {
        deviceAppVerification[bundleID] ?? .unknown
    }

    func isRefreshAllowed(for app: ArivaInstalledApp) -> Bool {
        let state = installState(for: app.bundleID)
        return state == .unknown || state == .verified
    }

    @Published var catalogs: [URL: ArivaSource] = [:]
    @Published var installed: [ArivaInstalledApp] = []
    @Published var teamID: String?
    @Published var busy: String?
    @Published var progress: Double?
    @Published var message: String?
    @Published var twoFactor: ArivaTwoFactorRequest?
    @Published var certificateChoice: ArivaCertificateRequest?
    @Published var targetChoice: ArivaPendingTargetChoice?
    @Published var pending: ArivaPendingInstall?
    @Published var exportedP12: ArivaP12Export?
    @Published var hasPairing = FileManager.default.fileExists(atPath: ArivaPaths.pairing.path)

    /// Ustawiane przez widok: przekazuje plik IPA do silnika LiveContainer (zakładka „Aplikacje LC”).
    var handoffToLiveContainer: ((URL) -> Void)?

    var sources: [URL] {
        sourceList.split(separator: "\n").compactMap { URL(string: String($0)) }
    }

    init() {
        if let data = try? Data(contentsOf: ArivaPaths.installed),
           let apps = ArivaInstalledApp.loadAll(from: data) {
            installed = apps
        }
        recoverSelfUpdate()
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
        run(tr("Logowanie…", "Signing in…")) { try await self.signIn(password: password) }
    }

    private func signIn(password: String) async throws {
        let request: [String: Any] = [
            "data_dir": ArivaPaths.signing.path,
            "email": email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
            "password": password,
            "anisette_url": anisetteURL.trimmingCharacters(in: .whitespaces),
            "client_info": clientInfo,
            "user_agent": userAgent,
        ]
        let team = try await ArivaCore.login(request) { challenge in
            Task { @MainActor in self.twoFactor = challenge }
        }
        teamID = team.team_id
        ArivaKeychain.save(password)
    }

    func logout() {
        run(tr("Wylogowywanie…", "Signing out…")) {
            await ArivaCore.logout()
            ArivaKeychain.delete()
            self.teamID = nil
        }
    }

    func resetAnisetteState() {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: ArivaPaths.signing, includingPropertiesForKeys: nil)) ?? []
        var removed = 0
        for file in files where file.lastPathComponent.hasPrefix("ani_state") {
            if (try? fm.removeItem(at: file)) != nil {
                removed += 1
            }
        }
        message = removed > 0
            ? tr("Stan Anisette został zresetowany. Możesz teraz zalogować się ponownie.",
                 "Anisette state has been reset. You can sign in again now.")
            : tr("Brak zapisanego stanu Anisette do usunięcia.",
                 "No saved Anisette state to remove.")
    }

    // MARK: Podpis dla LiveContainer

    /// Pobiera certyfikat podpisu ArivaStore jako dane .p12 i hasło (loguje się, jeśli trzeba).
    private func fetchP12() async throws -> (data: Data, password: String) {
        if teamID == nil {
            guard let password = ArivaKeychain.load(), !email.isEmpty else {
                throw ArivaCoreError(message: tr("Najpierw zaloguj się na Apple ID w Ustawieniach.", "Sign in with your Apple ID in Settings first."))
            }
            busy = tr("Logowanie…", "Signing in…")
            try await signIn(password: password)
            busy = tr("Pobieranie certyfikatu…", "Fetching certificate…")
        }
        let certificate = try await ArivaCore.exportCertificate { choice in
            Task { @MainActor in self.certificateChoice = choice }
        }
        var data = Data()
        var index = certificate.p12_hex.startIndex
        while index < certificate.p12_hex.endIndex {
            let next = certificate.p12_hex.index(index, offsetBy: 2)
            guard let byte = UInt8(certificate.p12_hex[index..<next], radix: 16) else {
                throw ArivaCoreError(message: tr("Uszkodzone dane certyfikatu.", "Corrupted certificate data."))
            }
            data.append(byte)
            index = next
        }
        return (data, certificate.password)
    }

    /// Zapisuje podpis do pliku .p12 i pokazuje okno z udostępnianiem oraz hasłem.
    func exportP12() {
        run(tr("Pobieranie certyfikatu…", "Fetching certificate…")) {
            let (data, password) = try await self.fetchP12()
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("ArivaStore.p12")
            try data.write(to: url, options: .atomic)
            self.exportedP12 = ArivaP12Export(url: url, password: password)
        }
    }

    /// Ustawia w LiveContainer ten sam certyfikat, którym ArivaStore podpisuje aplikacje.
    func importCertificateFromAriva() {
        run(tr("Pobieranie certyfikatu…", "Fetching certificate…")) {
            let (data, password) = try await self.fetchP12()

            guard let team = LCUtils.getCertTeamId(withKeyData: data, password: password) else {
                throw ArivaCoreError(message: self.tr("LiveContainer nie potrafi odczytać tego certyfikatu.", "LiveContainer cannot read this certificate."))
            }
            guard team == LCSharedUtils.teamIdentifier() else {
                throw ArivaCoreError(message: self.tr("Certyfikat należy do zespołu \(team), a ArivaStore jest podpisana innym. Zaloguj się tym Apple ID, którym ją zainstalowano.", "This certificate belongs to team \(team), while ArivaStore is signed by a different one. Sign in with the Apple ID used to install it."))
            }
            LCUtils.appGroupUserDefault.set(data, forKey: "LCCertificateData")
            LCUtils.appGroupUserDefault.set(password, forKey: "LCCertificatePassword")
            LCUtils.appGroupUserDefault.set(Date(), forKey: "LCCertificateUpdateDate")
            UserDefaults.standard.set(LCSharedUtils.appGroupID(), forKey: "LCAppGroupID")
            self.message = self.tr("Podpis zaimportowany do LiveContainer.", "Signing certificate imported into LiveContainer.")
        }
    }

    // MARK: Urządzenie

    private func deviceRequest() throws -> [String: Any] {
        guard hasPairing else { throw ArivaCoreError(message: tr("Zaimportuj plik parowania w Ustawieniach.", "Import a pairing file in Settings first.")) }
        return [
            "pairing_path": ArivaPaths.pairing.path,
            "device_ip": deviceIP,
            "rp_port": rpPort,
            "fallback_ips": arivaWifiAddresses(),
        ]
    }

    private func optionalDeviceRequest() -> [String: Any] {
        var req: [String: Any] = [
            "device_ip": deviceIP,
            "rp_port": rpPort,
            "fallback_ips": arivaWifiAddresses(),
        ]
        if hasPairing {
            req["pairing_path"] = ArivaPaths.pairing.path
        }
        return req
    }

    func importPairing(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            try Data(contentsOf: url).write(to: ArivaPaths.pairing, options: [.atomic, .completeFileProtection])
            hasPairing = true
        } catch {
            message = error.localizedDescription
        }
    }

    func testDevice() {
        run(tr("Łączenie z urządzeniem…", "Connecting to device…")) {
            let info = try await ArivaCore.checkDevice(try self.deviceRequest())
            self.message = self.tr("Połączono: \(info.name)", "Connected: \(info.name)")
        }
    }

    // MARK: Źródła

    func addSource(_ text: String) {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme == "https" else {
            message = tr("Adres źródła musi zaczynać się od https://", "Source URL must start with https://")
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
            if Task.isCancelled { return }
            do {
                let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
                let (data, _) = try await URLSession.shared.data(for: request)
                if Task.isCancelled { return }
                catalogs[url] = try JSONDecoder().decode(ArivaSource.self, from: data)
            } catch is CancellationError {
                return
            } catch let urlError as URLError where urlError.code == .cancelled {
                return
            } catch {
                let nsError = error as NSError
                if Task.isCancelled || (nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled) {
                    return
                }
                let sourceName = url.host ?? url.absoluteString
                message = tr("Źródło \(sourceName): \(error.localizedDescription)",
                             "Source \(sourceName): \(error.localizedDescription)")
            }
        }
    }

    // MARK: Instalacja (LiveContainer lub iPhone)

    func install(_ app: ArivaStoreApp) {
        guard let url = app.latestURL, url.scheme == "https" else {
            message = tr("Ta aplikacja nie ma adresu pobierania https.", "This app does not have an https download URL.")
            return
        }
        run(tr("Pobieranie \(app.name)…", "Downloading \(app.name)…")) {
            let (temp, _) = try await URLSession.shared.download(from: url)
            let ipa = UUID().uuidString + ".ipa"
            try FileManager.default.moveItem(at: temp, to: ArivaPaths.ipas.appendingPathComponent(ipa))
            self.targetChoice = ArivaPendingTargetChoice(
                ipa: ipa,
                title: app.name,
                bundleID: app.bundleIdentifier
            )
        }
    }

    func installURL(_ text: String) {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme == "https" else {
            message = tr("Adres musi zaczynać się od https://", "URL must start with https://")
            return
        }
        let title = url.deletingPathExtension().lastPathComponent
        run(tr("Pobieranie \(title)…", "Downloading \(title)…")) {
            let (temp, response) = try await URLSession.shared.download(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw ArivaCoreError(message: self.tr("Serwer nie zwrócił pliku.", "The server did not return a file."))
            }
            let ipa = UUID().uuidString + ".ipa"
            try FileManager.default.moveItem(at: temp, to: ArivaPaths.ipas.appendingPathComponent(ipa))
            self.targetChoice = ArivaPendingTargetChoice(ipa: ipa, title: title, bundleID: nil)
        }
    }

    func installFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let ipa = UUID().uuidString + ".ipa"
        do {
            try FileManager.default.copyItem(at: url, to: ArivaPaths.ipas.appendingPathComponent(ipa))
            targetChoice = ArivaPendingTargetChoice(
                ipa: ipa,
                title: url.deletingPathExtension().lastPathComponent,
                bundleID: nil
            )
        } catch {
            message = error.localizedDescription
        }
    }

    func cancelTargetChoice(_ choice: ArivaPendingTargetChoice) {
        ArivaPaths.remove(ipa: choice.ipa)
        targetChoice = nil
    }

    func chooseIphoneInstall(_ choice: ArivaPendingTargetChoice) {
        targetChoice = nil
        pending = ArivaPendingInstall(ipa: choice.ipa, title: choice.title)
    }

    /// Przekazuje pobrany plik IPA do silnika LiveContainer, który sam go rozpakuje,
    /// podpisze i zainstaluje (zakładka „Aplikacje”).
    func installInLiveContainer(_ choice: ArivaPendingTargetChoice) {
        targetChoice = nil
        let source = ArivaPaths.ipas.appendingPathComponent(choice.ipa)
        // LiveContainer usuwa plik po instalacji, więc dajemy mu osobną kopię.
        let handoff = FileManager.default.temporaryDirectory
            .appendingPathComponent(choice.title.replacingOccurrences(of: "/", with: "-") + "-" + String(UUID().uuidString.prefix(8)) + ".ipa")
        do {
            try FileManager.default.copyItem(at: source, to: handoff)
            ArivaPaths.remove(ipa: choice.ipa)
            guard let handoffToLiveContainer else {
                throw ArivaCoreError(message: tr("Silnik LiveContainer nie jest gotowy.", "The LiveContainer engine is not ready."))
            }
            handoffToLiveContainer(handoff)
        } catch {
            message = error.localizedDescription
        }
    }

    func cancel(_ item: ArivaPendingInstall) {
        ArivaPaths.remove(ipa: item.ipa)
        pending = nil
    }

    func confirm(_ item: ArivaPendingInstall, options: ArivaInstallOptions) {
        pending = nil
        run(tr("Instalowanie \(item.title)…", "Installing \(item.title)…")) {
            try await self.sideload(ipa: item.ipa, title: item.title, options: options)
        }
    }

    private func options(for app: ArivaInstalledApp) -> ArivaInstallOptions {
        app.options ?? ArivaInstallOptions(increasedMemoryLimit: increasedMemoryLimit)
    }

    func refresh(_ app: ArivaInstalledApp) {
        let currentState = installState(for: app.bundleID)
        guard currentState == .unknown || currentState == .verified else {
            message = tr(
                "Nie odświeżono \(app.name) — aplikacja jest odinstalowana lub get-task-allow nie pasuje.",
                "Skipped \(app.name) — app is uninstalled or get-task-allow does not match."
            )
            return
        }
        run(tr("Odświeżanie \(app.name)…", "Refreshing \(app.name)…")) {
            let liveState = try await self.checkSingleAppOnDevice(bundleID: app.bundleID)
            if liveState != .verified && liveState != .unknown {
                throw ArivaCoreError(message: self.tr(
                    "\(app.name) jest odinstalowana lub brakuje get-task-allow — odświeżanie zablokowane.",
                    "\(app.name) is uninstalled or missing get-task-allow — refresh blocked."
                ))
            }
            try await self.sideload(ipa: app.ipa, title: app.name, options: self.options(for: app), refreshOnly: true)
        }
    }

    func refreshAll() {
        guard !installed.isEmpty else { return }
        run(tr("Odświeżanie…", "Refreshing…")) { _ = try await self.refreshAllNow() }
    }

    private func checkSingleAppOnDevice(bundleID: String) async throws -> ArivaDeviceInstallState {
        guard hasPairing else { return .unknown }
        let apps = try await ArivaCore.listApps(try deviceRequest())
        deviceApps = apps
        applyVerification(from: apps)
        return installState(for: bundleID)
    }

    private func applyVerification(from apps: [ArivaCore.DeviceApp]) {
        var map: [String: ArivaDeviceInstallState] = [:]
        let byID = Dictionary(apps.map { ($0.bundle_id, $0) }, uniquingKeysWith: { first, _ in first })
        for record in installed {
            if let live = byID[record.bundleID] {
                map[record.bundleID] = live.debuggable ? .verified : .mismatch
            } else {
                map[record.bundleID] = .notInstalled
            }
        }
        deviceAppVerification = map
        lastVerifiedAt = Date()
    }

    func verifyInstalledOnDevice() {
        guard hasPairing else {
            message = tr(
                "Zaimportuj plik parowania RPPairing w Ustawieniach.",
                "Import an RPPairing file in Settings first."
            )
            return
        }
        isVerifyingDeviceApps = true
        run(tr("Sprawdzanie get-task-allow…", "Checking get-task-allow…")) {
            defer { self.isVerifyingDeviceApps = false }
            let apps = try await ArivaCore.listApps(try self.deviceRequest())
            self.deviceApps = apps
            self.applyVerification(from: apps)
            let ok = self.installed.filter { self.installState(for: $0.bundleID) == .verified }.count
            let bad = self.installed.count - ok
            self.message = self.tr(
                "Sprawdzono na iPhonie (get-task-allow): \(ok) zgodnych, \(bad) odinstalowanych lub niezgodnych.",
                "iPhone check (get-task-allow): \(ok) verified, \(bad) uninstalled or mismatched."
            )
        }
    }

    /// Odświeża podpisy wszystkich aplikacji i czeka na wynik (używane też przez Skróty).
    /// Zwraca liczbę odświeżonych aplikacji. ArivaStore na końcu, bo jej odświeżenie może ją zrestartować.
    func refreshAllNow() async throws -> Int {
        let own = Bundle.main.bundleIdentifier
        if hasPairing {
            let liveApps = try await ArivaCore.listApps(try deviceRequest())
            deviceApps = liveApps
            applyVerification(from: liveApps)
        }
        let eligible = installed.filter { isRefreshAllowed(for: $0) }
        let skipped = installed.count - eligible.count
        let apps = eligible.filter { $0.bundleID != own } + eligible.filter { $0.bundleID == own }
        defer { busy = nil; progress = nil }
        for app in apps {
            try await sideload(ipa: app.ipa, title: app.name, options: options(for: app), refreshOnly: true)
        }
        if skipped > 0 {
            message = tr(
                "Odświeżono \(apps.count) zgodnych aplikacji. Pominięto \(skipped) (odinstalowana lub brak get-task-allow).",
                "Refreshed \(apps.count) verified app(s). Skipped \(skipped) (uninstalled or missing get-task-allow)."
            )
        }
        return apps.count
    }

    /// Podpisuje ArivaStore ponownie bieżącym certyfikatem i instaluje ją od nowa.
    /// Naprawia sytuację, gdy certyfikat zaimportowany do LC nie pasuje do profilu aplikacji.
    func reinstallSelf() {
        let name = "ArivaStore"
        let options = installed.first { $0.bundleID == Bundle.main.bundleIdentifier }?.options
            ?? ArivaInstallOptions(increasedMemoryLimit: increasedMemoryLimit)
        run(tr("Podpisywanie \(name) od nowa…", "Re-signing \(name)…")) {
            try await self.sideload(ipa: "self", title: name, options: options)
        }
    }

    /// Aplikacje z iPhone'a (do zakładki JIT).
    @Published var deviceApps: [ArivaCore.DeviceApp] = []

    func loadDeviceApps() {
        run(tr("Wczytywanie aplikacji z iPhone'a…", "Loading apps from iPhone…")) {
            self.deviceApps = try await ArivaCore.listApps(try self.deviceRequest())
        }
    }

    private func sideload(ipa: String, title: String, options: ArivaInstallOptions, refreshOnly: Bool = false) async throws {
        // "self": podpisujemy ponownie zainstalowaną ArivaStore (folder .app zamiast IPA).
        let file = ipa == "self" ? Bundle.main.bundleURL : ArivaPaths.ipas.appendingPathComponent(ipa)
        var keep = ipa == "self" || installed.contains { $0.ipa == ipa }
        defer { if !keep { ArivaPaths.remove(ipa: ipa) } }

        if teamID == nil {
            guard let password = ArivaKeychain.load(), !email.isEmpty else {
                throw ArivaCoreError(message: tr("Zaloguj się na Apple ID w Ustawieniach.", "Sign in with your Apple ID in Settings."))
            }
            busy = tr("Logowanie…", "Signing in…")
            try await signIn(password: password)
        }

        busy = refreshOnly ? tr("Odświeżanie \(title)…", "Refreshing \(title)…") : tr("Instalowanie \(title)…", "Installing \(title)…")
        progress = 0
        var request = try deviceRequest()
        request["ipa_path"] = file.path
        request["increased_memory_limit"] = options.increasedMemoryLimit
        if let cert = installed.first(where: { $0.ipa == ipa })?.cert { request["expected_cert"] = cert }
        let mods = ArivaPaths.mods(ipa)
        request["mods"] = [
            "name": options.name,
            "bundle_id": options.bundleID,
            "icon_files": options.hasIcon ? arivaIconSizes.map { mods.appendingPathComponent($0.name).path } : [],
            "dylibs": options.dylibs.map { mods.appendingPathComponent($0).path }
                + (options.arivaJIT == true && ipa != "self" ? [try arivaJITDylib()] : []),
            "remove_extensions": options.removeExtensions ?? false,
        ] as [String: Any]

        UserDefaults.standard.set(ipa, forKey: "pendingIPA")
        UserDefaults.standard.set(Date(), forKey: "pendingDate")
        defer { UserDefaults.standard.removeObject(forKey: "pendingIPA") }

        let report: (Double) -> Void = { fraction in
            Task { @MainActor in self.progress = min(fraction, 1) }
        }
        let choose: (ArivaCertificateRequest) -> Void = { choice in
            Task { @MainActor in self.certificateChoice = choice }
        }
        // Odświeżenie instaluje tylko nowy profil: aplikacja nie jest instalowana ponownie.
        let result = refreshOnly
            ? try await ArivaCore.refresh(request, progress: report, choose: choose)
            : try await ArivaCore.install(request, progress: report, choose: choose)

        let bundleID = result.bundle_id ?? ipa
        let record = ArivaInstalledApp(
            bundleID: bundleID,
            name: result.name ?? title,
            version: result.version,
            expires: result.expires.flatMap { ISO8601DateFormatter().date(from: $0) },
            ipa: ipa,
            options: options,
            urlScheme: result.url_scheme,
            cert: result.cert
        )
        keep = true
        try save(record)
        if options.increasedMemoryLimit && result.memory_limit != true {
            message = tr("Zainstalowano, ale Apple nie przyznało zwiększonego limitu pamięci.", "Installed, but Apple did not grant the increased memory limit entitlement.")
        }
    }

    private func arivaJITDylib() throws -> String {
        guard let url = Bundle.main.url(forResource: "ArivaJIT", withExtension: "dylib") else {
            throw ArivaCoreError(message: tr("W tym buildzie ArivaStore brakuje ArivaJIT.dylib.", "This ArivaStore build is missing ArivaJIT.dylib."))
        }
        return url.path
    }

    // MARK: ArivaJIT

    func autoJIT(for app: ArivaInstalledApp) -> Bool {
        app.options?.arivaJIT == true && UserDefaults.standard.object(forKey: "arivaPhoneJIT." + app.bundleID) as? Bool != false
    }

    /// Wyłączenie tylko ignoruje prośby. Włączenie dla aplikacji bez biblioteki instaluje ją ponownie.
    func setAutoJIT(_ on: Bool, for app: ArivaInstalledApp) {
        UserDefaults.standard.set(on, forKey: "arivaPhoneJIT." + app.bundleID)
        objectWillChange.send()
        guard on, app.options?.arivaJIT != true else { return }
        var options = options(for: app)
        options.arivaJIT = true
        run(tr("Instalowanie \(app.name)…", "Installing \(app.name)…")) {
            try await self.sideload(ipa: app.ipa, title: app.name, options: options)
        }
    }

    func jitRequested(bundleID: String) {
        guard let app = installed.first(where: { $0.bundleID == bundleID }), autoJIT(for: app) else { return }
        ArivaJITSessions.shared.start("JIT: \(app.name)", target: ["bundleID": app.bundleID],
                                      appName: app.name, appIcon: arivaRecordIcon(app))
    }

    private func save(_ record: ArivaInstalledApp) throws {
        let id = record.id
        let ipa = record.ipa
        if let old = installed.first(where: { $0.id == id }), old.ipa != ipa {
            ArivaPaths.remove(ipa: old.ipa)
        }
        installed.removeAll { $0.id == id }
        installed.append(record)
        try JSONEncoder().encode(installed).write(to: ArivaPaths.installed, options: .atomic)
        arivaScheduleExpiryReminder(for: record)
    }

    private func recoverSelfUpdate() {
        let defaults = UserDefaults.standard
        defer { defaults.removeObject(forKey: "pendingIPA") }
        guard let ipa = defaults.string(forKey: "pendingIPA"),
              let started = defaults.object(forKey: "pendingDate") as? Date,
              let bundleID = Bundle.main.bundleIdentifier,
              let profile = arivaOwnProfile(),
              let created = profile["CreationDate"] as? Date,
              created > started.addingTimeInterval(-300) else { return }
        try? save(ArivaInstalledApp(
            bundleID: bundleID,
            name: "ArivaStore",
            version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
            expires: profile["ExpirationDate"] as? Date,
            ipa: ipa))
    }

    func forget(_ app: ArivaInstalledApp) {
        ArivaPaths.remove(ipa: app.ipa)
        installed.removeAll { $0.id == app.id }
        try? JSONEncoder().encode(installed).write(to: ArivaPaths.installed, options: .atomic)
    }
}
