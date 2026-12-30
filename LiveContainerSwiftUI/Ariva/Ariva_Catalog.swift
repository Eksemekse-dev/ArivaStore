import Foundation

/// Format źródeł zgodny z powszechnie używanym JSON-em źródeł AltStore,
/// dzięki czemu istniejące źródła działają bez zmian.
struct ArivaSource: Decodable {
    let name: String
    let apps: [ArivaStoreApp]
}

struct ArivaStoreApp: Decodable, Identifiable {
    struct Version: Decodable {
        let version: String?
        let downloadURL: URL?
    }
    let name: String
    let bundleIdentifier: String
    let developerName: String?
    let subtitle: String?
    let localizedDescription: String?
    let iconURL: URL?
    let version: String?
    let downloadURL: URL?
    let versions: [Version]?
    var id: String { bundleIdentifier }
    var latestVersion: String? { versions?.first?.version ?? version }
    var latestURL: URL? { versions?.first?.downloadURL ?? downloadURL }
}

/// Zmiany nakładane przy każdym podpisaniu na iPhonie, także przy odświeżaniu.
struct ArivaInstallOptions: Codable {
    var name = ""
    var bundleID = ""
    var hasIcon = false
    var dylibs: [String] = []
    var increasedMemoryLimit = true
    /// Opcjonalne, żeby zapisane wcześniej ustawienia nadal się wczytywały.
    var removeExtensions: Bool? = nil
    /// Wstrzykuje ArivaJIT.dylib: aplikacja przy starcie prosi ArivaStore o JIT.
    var arivaJIT: Bool? = nil
}

/// Wybór miejsca instalacji: silnik LiveContainer albo zwykły sideload na iPhone'a.
struct ArivaPendingTargetChoice: Identifiable {
    var id: String { ipa }
    let ipa: String
    let title: String
    let bundleID: String?
}

/// IPA czekające na wybór opcji instalacji na iPhonie.
struct ArivaPendingInstall: Identifiable {
    var id: String { ipa }
    let ipa: String
    let title: String
}

/// Aplikacja zainstalowana na ekranie głównym iPhone'a (z możliwością odświeżania podpisu).
/// Aplikacje w LiveContainer prowadzi sam silnik LiveContainer.
struct ArivaInstalledApp: Codable, Identifiable {
    var id: String { bundleID }
    let bundleID: String
    var name: String
    var version: String?
    var expires: Date?
    /// Nazwa zachowanego pliku IPA, potrzebnego do odświeżenia.
    var ipa: String
    var options: ArivaInstallOptions?
    var urlScheme: String?
    /// Numer seryjny certyfikatu użytego przy ostatnim podpisaniu.
    var cert: String?
}

extension ArivaInstalledApp {
    /// Wczytuje listę. Wpisy, których nie da się odczytać, są pomijane zamiast zerować całą listę.
    static func loadAll(from data: Data) -> [ArivaInstalledApp]? {
        struct Lossy: Decodable {
            let value: ArivaInstalledApp?
            init(from decoder: Decoder) throws {
                value = try? ArivaInstalledApp(from: decoder)
            }
        }
        guard let items = try? JSONDecoder().decode([Lossy].self, from: data) else { return nil }
        return items.compactMap { $0.value }
    }
}

enum ArivaPaths {
    static let root: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("Ariva", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static var ipas: URL { directory("ipa") }

    /// Ikona i dyliby należące do konkretnego pliku IPA.
    static func mods(_ ipa: String) -> URL { directory("mods-" + ipa) }

    static func remove(ipa: String) {
        try? FileManager.default.removeItem(at: ipas.appendingPathComponent(ipa))
        try? FileManager.default.removeItem(at: root.appendingPathComponent("mods-" + ipa))
        try? FileManager.default.removeItem(at: icons.appendingPathComponent(ipa + ".png"))
    }

    /// Ikony aplikacji zainstalowanych na iPhonie.
    static var icons: URL { directory("icons") }

    static var pairing: URL { root.appendingPathComponent("pairing.plist") }
    static var installed: URL { root.appendingPathComponent("installed.json") }

    /// Klucz certyfikatu i stan anisette: poza kopią zapasową.
    static var signing: URL {
        var url = directory("signing")
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        return url
    }

    private static func directory(_ name: String) -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

/// Wyeksportowany podpis (.p12) wraz z hasłem do pliku.
struct ArivaP12Export: Identifiable {
    let id = UUID()
    let url: URL
    let password: String
}
