import Darwin
import Foundation

/// Wbudowany silnik StikDebug (StikJIT) działający w rozszerzeniu ArivaJIT.
enum JITHelper {
    enum Operation {
        /// Tylko sprawdza połączenie i montuje DDI.
        case prepare
        /// Włącza JIT w działającym procesie.
        case process(pid_t)
        /// Uruchamia zainstalowaną aplikację z JIT.
        case app(bundleID: String)
    }

    private static var extensionID: String? {
        Bundle.main.builtInPlugInsURL
            .flatMap { Bundle(url: $0.appendingPathComponent("ArivaJIT.appex")) }?
            .bundleIdentifier
    }

    private static func request(_ operation: Operation, script: JITScript) throws -> (String, [String: Any]) {
        guard #available(iOS 17.4, *) else {
            throw CoreError(message: "Wbudowany silnik JIT wymaga iOS 17.4 lub nowszego.")
        }
        guard let extensionID else {
            throw CoreError(message: "W tej instalacji brakuje rozszerzenia ArivaJIT. Zainstaluj ponownie, nie usuwając rozszerzeń.")
        }
        guard let pairing = try? Data(contentsOf: Paths.pairing) else {
            throw CoreError(message: "Zaimportuj plik parowania (RPPairing) w Ustawieniach.")
        }
        let defaults = UserDefaults.standard
        let address = (defaults.string(forKey: "deviceIP") ?? "10.7.0.1")
            .split(separator: "/").first.map(String.init) ?? "10.7.0.1"
        let port = defaults.integer(forKey: "rpPort")

        var info: [String: Any] = [
            "pairing": pairing,
            "deviceIP": address.trimmingCharacters(in: .whitespaces),
            "port": port == 0 ? 49152 : port,
        ]
        switch operation {
        case .prepare:
            info["operation"] = "prepare"
        case .process(let pid):
            guard ArivaJITStatus.hasGetTaskAllow() else {
                throw CoreError(message: "ArivaStore nie ma uprawnienia get-task-allow. Zainstaluj ją ponownie, podpisując certyfikatem deweloperskim (Apple ID).")
            }
            info["operation"] = "process"
            info["pid"] = Int(pid)
        case .app(let bundleID):
            info["operation"] = "app"
            info["bundleID"] = bundleID
        }
        if script.isBundled {
            info["script"] = script.name
        } else {
            info["customScript"] = Data(script.code.utf8).base64EncodedString()
        }
        return (extensionID, info)
    }

    private static func start(_ operation: Operation, script: JITScript,
                              completion: @escaping (Result<String, Error>) -> Void) {
        do {
            let (id, info) = try request(operation, script: script)
            ArivaExtensionRunner.runExtension(withIdentifier: id, userInfo: info) { result, message in
                let log = result?["log"] as? String ?? ""
                if result?["ok"] as? Bool == true {
                    completion(.success(log))
                } else {
                    let reason = result?["error"] as? String ?? message ?? "Nieznany błąd JIT."
                    completion(.failure(CoreError(message: reason)))
                }
            }
        } catch {
            completion(.failure(error))
        }
    }

    /// Zwraca dziennik silnika.
    static func run(_ operation: Operation, script: JITScript = JITScripts.automatic) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            start(operation, script: script) { continuation.resume(with: $0) }
        }
    }

    /// Dla `main.swift`, przed `UIApplicationMain`. Zwraca opis błędu albo nil, gdy JIT działa.
    static func enableOwnProcessBlocking(script: JITScript, timeout: TimeInterval) -> String? {
        if ArivaJITStatus.isDebugged() { return nil }
        let lock = NSLock()
        var failure: String?
        start(.process(getpid()), script: script) { result in
            if case .failure(let error) = result {
                lock.lock()
                failure = error.localizedDescription
                lock.unlock()
            }
        }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if ArivaJITStatus.isDebugged() { return nil }
            lock.lock()
            let reason = failure
            lock.unlock()
            if let reason { return reason }
            // Obsługa pętli zdarzeń: odpowiedzi systemu mogą trafiać na wątek główny.
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
            usleep(50_000)
        }
        return "Przekroczono czas oczekiwania na JIT."
    }
}

/// Uruchamianie i instalacja przez osobno zainstalowaną aplikację LiveContainer.
enum LiveContainer {
    static let notInstalled = "Nie udało się otworzyć LiveContainer. Czy jest zainstalowany?"

    /// LiveContainer nazywa folder aplikacji "<bundle ID>.app".
    static func launchURL(bundleID: String, jit: Bool) -> URL? {
        var items = [URLQueryItem(name: "bundle-name", value: "\(bundleID).app")]
        if jit { items.append(URLQueryItem(name: "jit", value: "true")) }
        return url(host: "livecontainer-launch", items: items)
    }

    static func installURL(source: URL) -> URL? {
        url(host: "install", items: [URLQueryItem(name: "url", value: source.absoluteString)])
    }

    private static func url(host: String, items: [URLQueryItem]) -> URL? {
        var components = URLComponents()
        components.scheme = "livecontainer"
        components.host = host
        components.queryItems = items
        return components.url
    }
}

/// Skrypty silnika StikDebug (potrzebne tylko na urządzeniach z TXM, iOS 26+).
enum JITScripts {
    static let automatic = JITScript(
        id: "auto", name: "auto",
        description: "Domyślnie universal.js, używany tylko tam, gdzie jest potrzebny.",
        isBundled: true, code: "")

    private static let builtIn = [
        automatic,
        JITScript(id: "universal.js", name: "universal.js",
                  description: "Skrypt uniwersalny ze StikJIT. Dla aplikacji obsługujących protokół JIT z iOS 26.",
                  isBundled: true, code: ""),
        JITScript(id: "legacy.js", name: "legacy.js",
                  description: "Starszy skrypt ze StikJIT, dla aplikacji, które go wymagają.",
                  isBundled: true, code: ""),
    ]

    static func load() -> [JITScript] {
        var result = builtIn
        let files = (try? FileManager.default.contentsOfDirectory(at: Paths.scripts, includingPropertiesForKeys: nil)) ?? []
        for url in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let name = url.lastPathComponent
            guard url.pathExtension.lowercased() == "js",
                  !result.contains(where: { $0.name == name }),
                  let code = try? String(contentsOf: url, encoding: .utf8),
                  !isOldArivaScript(code) else { continue }
            result.append(JITScript(
                id: name, name: name,
                description: "Własny skrypt w formacie StikDebug.",
                isBundled: false, code: code))
        }
        return result
    }

    /// Skrypty dla usuniętego silnika Ariva nie działają w StikDebug.
    static func isOldArivaScript(_ code: String) -> Bool {
        code.contains("arivaDebug")
    }

    static func named(_ name: String) -> JITScript {
        load().first(where: { $0.name == name }) ?? automatic
    }
}
