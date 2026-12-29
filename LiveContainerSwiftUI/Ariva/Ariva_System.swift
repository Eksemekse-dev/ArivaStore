import UIKit
import Foundation
import Security
import UserNotifications

enum ArivaKeychain {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "ArivaStore",
         kSecAttrAccount as String: "appleid-password"]
    }

    static func save(_ password: String) {
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = Data(password.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    static func load() -> String? {
        var item = query
        item[kSecReturnData as String] = true
        var result: AnyObject?
        guard SecItemCopyMatching(item as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete() { SecItemDelete(query as CFDictionary) }
}

/// Adresy IPv4 interfejsów Wi-Fi: zapasowe cele dla tunelu RPPairing.
func arivaWifiAddresses() -> [String] {
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0 else { return [] }
    defer { freeifaddrs(list) }

    var result: [String] = []
    var cursor = list
    while let entry = cursor?.pointee {
        cursor = entry.ifa_next
        guard let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
              String(cString: entry.ifa_name).hasPrefix("en") else { continue }
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count),
                       nil, 0, NI_NUMERICHOST) == 0 {
            result.append(String(cString: host))
        }
    }
    return result
}

/// Przypomnienie dzień przed wygaśnięciem podpisu.
func arivaScheduleExpiryReminder(for app: ArivaInstalledApp) {
    guard let expires = app.expires else { return }
    let delay = expires.timeIntervalSinceNow - 86_400
    guard delay > 0 else { return }
    let center = UNUserNotificationCenter.current()
    center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
        guard granted else { return }
        let content = UNMutableNotificationContent()
        content.title = arivaTr("Odśwież \(app.name)", "Refresh \(app.name)")
        content.body = arivaTr("Podpis wygasa jutro. Włącz LocalDevVPN i otwórz ArivaStore.", "Signature expires tomorrow. Turn on LocalDevVPN and open ArivaStore.")
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
        center.add(UNNotificationRequest(identifier: app.bundleID, content: content, trigger: trigger))
    }
}

/// Profil to plist XML opakowany w CMS; wycinamy sam plist.
func arivaOwnProfile() -> [String: Any]? {
    guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
          let data = try? Data(contentsOf: url),
          let start = data.range(of: Data("<?xml".utf8)),
          let end = data.range(of: Data("</plist>".utf8)),
          start.lowerBound < end.upperBound else { return nil }
    let xml = data.subdata(in: start.lowerBound..<end.upperBound)
    return (try? PropertyListSerialization.propertyList(from: xml, format: nil)) as? [String: Any]
}

func arivaNormalizedSerial(_ serial: String) -> String {
    String(serial.uppercased().drop { $0 == "0" })
}

/// Numery seryjne certyfikatów, którymi podpisana jest działająca ArivaStore.
func arivaOwnCertificateSerials() -> Set<String> {
    let certificates = arivaOwnProfile()?["DeveloperCertificates"] as? [Data] ?? []
    return Set(certificates.compactMap { data in
        guard let certificate = SecCertificateCreateWithData(nil, data as CFData),
              let serial = SecCertificateCopySerialNumberData(certificate, nil) as Data? else { return nil }
        return arivaNormalizedSerial(serial.map { String(format: "%02X", $0) }.joined())
    })
}

/// Krótki dziennik startów aplikacji (przetrwa restart), do diagnozy problemów z linkami.
@objc(ArivaLaunchLog) final class ArivaLaunchLog: NSObject {
    private static let key = "arivaLaunchLog"

    private static var startNoted = false
    static let started = Date()

    /// Przy starcie „na zimno” okno i scena nie są jeszcze gotowe, a uruchomiona wtedy aplikacja z JIT pada.
    @MainActor static func waitUntilReady() async {
        for _ in 0..<50 where UIApplication.shared.applicationState != .active {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        let remaining = 2 - Date().timeIntervalSince(started)
        if remaining > 0 {
            add("cold start: waiting \(String(format: "%.1f", remaining))s")
            try? await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
        }
    }

    @objc static func add(_ line: String) {
        if !startNoted {
            startNoted = true
            add("--- ArivaStore new process pid=\(getpid()) ---")
        }
        let time = Date().formatted(date: .omitted, time: .standard)
        let lines = (UserDefaults.standard.stringArray(forKey: key) ?? []) + ["\(time) \(line)"]
        UserDefaults.standard.set(Array(lines.suffix(80)), forKey: key)
    }

    static var text: String {
        (UserDefaults.standard.stringArray(forKey: key) ?? []).joined(separator: "\n")
    }
}
