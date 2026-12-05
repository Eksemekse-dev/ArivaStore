import Darwin
import Foundation
import UIKit

/// ArivaStore nie włącza JIT samodzielnie: proces nie może podpiąć debuggera do samego siebie
/// (zatrzymałby własny tunel), więc robi to osobna aplikacja StikDebug.
enum StikDebug {
    static let notInstalled = "Nie udało się otworzyć StikDebug. Zainstaluj go, zaimportuj w nim plik parowania i włącz LocalDevVPN."

    /// `bundle-id` bez `pid`: StikDebug sam uruchamia aplikację pod debuggerem.
    static func enableJITURL(bundleID: String, script: JITScript) throws -> URL {
        var components = URLComponents()
        components.scheme = "stikdebug"
        components.host = "enable-jit"
        var items = [URLQueryItem(name: "bundle-id", value: bundleID)]
        if script.id != JITScripts.automatic.id {
            if script.isBundled {
                items.append(URLQueryItem(name: "script-name", value: script.name))
            } else {
                // base64url, żeby znaki "+" i "/" nie zostały zmienione po drodze.
                let encoded = Data(script.code.utf8).base64EncodedString()
                    .replacingOccurrences(of: "+", with: "-")
                    .replacingOccurrences(of: "/", with: "_")
                items.append(URLQueryItem(name: "script-data", value: encoded))
            }
        }
        components.queryItems = items
        guard let url = components.url else {
            throw CoreError(message: "Nie można zbudować adresu StikDebug.")
        }
        return url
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

/// Skrypty wykonywane przez StikDebug (potrzebne tylko na urządzeniach z TXM, iOS 26+).
enum JITScripts {
    static let automatic = JITScript(
        id: "auto", name: "auto",
        description: "Nie wysyła skryptu. StikDebug sam decyduje, co zrobić.",
        isBundled: true, code: "")

    private static let builtIn = [
        automatic,
        JITScript(id: "universal.js", name: "universal.js",
                  description: "Skrypt uniwersalny ze StikDebug. Dla aplikacji obsługujących protokół JIT z iOS 26.",
                  isBundled: true, code: ""),
        JITScript(id: "legacy.js", name: "legacy.js",
                  description: "Starszy skrypt ze StikDebug, dla aplikacji, które go wymagają.",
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

enum JITStatus {
    /// Czeka, aż w procesie pojawi się flaga CS_DEBUGGED.
    static func waitUntilEnabled(timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if ArivaJITStatus.isDebugged() { return true }
            usleep(100_000)
        } while Date() < deadline
        return false
    }
}
