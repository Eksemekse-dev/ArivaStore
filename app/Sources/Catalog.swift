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

enum InstallTarget: String, Codable, CaseIterable {
    case ariva
    case iphone
    case liveContainer

    var title: String {
        switch self {
        case .ariva: return "Kontener Ariva"
        case .iphone: return "iPhone (Sideload)"
        case .liveContainer: return "LiveContainer"
        }
    }
}

/// Zmiany nakładane przy każdym podpisaniu na iPhonie, także przy odświeżaniu.
struct InstallOptions: Codable {
    var name = ""
    var bundleID = ""
    var hasIcon = false
    var dylibs: [String] = []
    var increasedMemoryLimit = true
}

/// Wybór miejsca instalacji (w Ariva czy normalnie na iPhonie).
struct PendingTargetChoice: Identifiable {
    var id: String { ipa }
    let ipa: String
    let title: String
    let bundleID: String?
    /// Adres pobierania ze źródła; brak dla plików z telefonu.
    var sourceURL: URL? = nil
}

/// IPA czekające na wybór opcji instalacji na iPhonie.
struct PendingInstall: Identifiable {
    var id: String { ipa }
    let ipa: String
    let title: String
}

struct JITScript: Identifiable, Hashable {
    let id: String
    let name: String
    let description: String
    let isBundled: Bool
    let code: String
}

struct InstalledApp: Codable, Identifiable {
    var id: String { "\(target.rawValue):\(bundleID)" }
    let bundleID: String
    var name: String
    var version: String?
    var expires: Date?
    /// Nazwa zachowanego pliku IPA, potrzebnego do odświeżenia lub kontenera.
    var ipa: String
    var options: InstallOptions?
    var target: InstallTarget = .iphone
    var autoJITOnLaunch: Bool = false
    var jitScriptName: String = "auto"
    var containerDir: String?
    var executableName: String?
    var appPath: String?
    var urlScheme: String?
    var signedWithCert: Bool = false
    var sourceURL: URL?

    enum CodingKeys: String, CodingKey {
        case bundleID, name, version, expires, ipa, options
        case target, autoJITOnLaunch, jitScriptName, containerDir, executableName, appPath, urlScheme, signedWithCert, sourceURL
    }

    init(
        bundleID: String,
        name: String,
        version: String? = nil,
        expires: Date? = nil,
        ipa: String,
        options: InstallOptions? = nil,
        target: InstallTarget = .iphone,
        autoJITOnLaunch: Bool = false,
        jitScriptName: String = "auto",
        containerDir: String? = nil,
        executableName: String? = nil,
        appPath: String? = nil,
        urlScheme: String? = nil,
        signedWithCert: Bool = false,
        sourceURL: URL? = nil
    ) {
        self.bundleID = bundleID
        self.name = name
        self.version = version
        self.expires = expires
        self.ipa = ipa
        self.options = options
        self.target = target
        self.autoJITOnLaunch = autoJITOnLaunch
        self.jitScriptName = jitScriptName
        self.containerDir = containerDir
        self.executableName = executableName
        self.appPath = appPath
        self.urlScheme = urlScheme
        self.signedWithCert = signedWithCert
        self.sourceURL = sourceURL
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bundleID = try c.decode(String.self, forKey: .bundleID)
        name = try c.decode(String.self, forKey: .name)
        version = try c.decodeIfPresent(String.self, forKey: .version)
        expires = try c.decodeIfPresent(Date.self, forKey: .expires)
        ipa = try c.decode(String.self, forKey: .ipa)
        options = try c.decodeIfPresent(InstallOptions.self, forKey: .options)
        target = try c.decodeIfPresent(InstallTarget.self, forKey: .target) ?? .iphone
        autoJITOnLaunch = try c.decodeIfPresent(Bool.self, forKey: .autoJITOnLaunch) ?? false
        jitScriptName = try c.decodeIfPresent(String.self, forKey: .jitScriptName) ?? "auto"
        containerDir = try c.decodeIfPresent(String.self, forKey: .containerDir)
        executableName = try c.decodeIfPresent(String.self, forKey: .executableName)
        appPath = try c.decodeIfPresent(String.self, forKey: .appPath)
        urlScheme = try c.decodeIfPresent(String.self, forKey: .urlScheme)
        signedWithCert = try c.decodeIfPresent(Bool.self, forKey: .signedWithCert) ?? false
        sourceURL = try c.decodeIfPresent(URL.self, forKey: .sourceURL)
    }
}

enum Paths {
    static let root: URL = {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static var ipas: URL { directory("ipa") }
    static var arivaApps: URL { directory("ariva-apps") }
    static var scripts: URL { directory("jit-scripts") }
    static var shortcuts: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = docs.appendingPathComponent("Shortcuts", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Ikona i dyliby należące do konkretnego pliku IPA.
    static func mods(_ ipa: String) -> URL { directory("mods-" + ipa) }

    static func remove(ipa: String, containerDir: String? = nil) {
        try? FileManager.default.removeItem(at: ipas.appendingPathComponent(ipa))
        try? FileManager.default.removeItem(at: root.appendingPathComponent("mods-" + ipa))
        if let containerDir {
            try? FileManager.default.removeItem(at: arivaApps.appendingPathComponent(containerDir))
        }
    }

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
