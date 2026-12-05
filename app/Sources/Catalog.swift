import Foundation

/// Format źródeł zgodny z powszechnie używanym JSON-em źródeł AltStore,
/// dzięki czemu istniejące źródła działają bez zmian.
struct Source: Decodable {
    let name: String
    let apps: [StoreApp]
}

struct StoreApp: Decodable, Identifiable {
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

struct InstalledApp: Codable, Identifiable {
    var id: String { bundleID }
    let bundleID: String
    var name: String
    var version: String?
    var expires: Date?
    /// Nazwa zachowanego pliku IPA, potrzebnego do odświeżenia.
    var ipa: String
}

enum Paths {
    static let root: URL = {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static var ipas: URL { directory("ipa") }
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
