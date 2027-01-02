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
        content.body = arivaTr("Podpis wygasa jutro. Włącz WireGuard / LocalDevVPN i otwórz ArivaStore.", "Signature expires tomorrow. Turn on WireGuard / LocalDevVPN and open ArivaStore.")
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

/// Pełny dziennik startów i błędów systemowych (przetrwa restart), do kopiowania i diagnozy.
@objc(ArivaLaunchLog) final class ArivaLaunchLog: NSObject {
    private static let key = "arivaLaunchLog"
    private static let maxLines = 400
    private static let lock = NSLock()
    private static var startNoted = false

    private static let timestampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    private static func deviceModel() -> String {
        var info = utsname()
        uname(&info)
        return withUnsafePointer(to: &info.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
        }
    }

    private static func appendLocked(_ line: String) {
        let time = timestampFormatter.string(from: Date())
        let entry = "\(time) \(line)"
        var lines = UserDefaults.standard.stringArray(forKey: key) ?? []
        lines.append(entry)
        if lines.count > maxLines {
            lines.removeFirst(lines.count - maxLines)
        }
        UserDefaults.standard.set(lines, forKey: key)
    }

    @objc static func add(_ line: String) {
        lock.lock()
        defer { lock.unlock() }
        if !startNoted {
            startNoted = true
            let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
            let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
            let ios = UIDevice.current.systemVersion
            appendLocked("--- ArivaStore pid=\(getpid()) v\(ver)(\(build)) iOS \(ios) \(deviceModel()) ---")
        }
        appendLocked(line)
    }

    @objc static func formatError(_ error: NSError?) -> String {
        guard let error else { return "nil" }
        var parts = ["domain=\(error.domain)", "code=\(error.code)", "desc=\(error.localizedDescription)"]
        if let reason = error.localizedFailureReason, !reason.isEmpty {
            parts.append("reason=\(reason)")
        }
        if let recovery = error.localizedRecoverySuggestion, !recovery.isEmpty {
            parts.append("recovery=\(recovery)")
        }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError {
            var uParts = ["domain=\(underlying.domain)", "code=\(underlying.code)", "desc=\(underlying.localizedDescription)"]
            if let uReason = underlying.localizedFailureReason, !uReason.isEmpty {
                uParts.append("reason=\(uReason)")
            }
            parts.append("underlying={\(uParts.joined(separator: ", "))}")
        }
        let skipped: Set<String> = [
            NSLocalizedDescriptionKey,
            NSLocalizedFailureReasonErrorKey,
            NSLocalizedRecoverySuggestionErrorKey,
            NSUnderlyingErrorKey,
        ]
        let extra = error.userInfo
            .filter { !skipped.contains($0.key) }
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
        if !extra.isEmpty {
            parts.append("userInfo={\(extra.joined(separator: ", "))}")
        }
        return parts.joined(separator: " | ")
    }

    @objc static func addError(_ context: String, error: NSError?) {
        add("ERROR \(context): \(formatError(error))")
    }

    @objc static func clear() {
        lock.lock()
        defer { lock.unlock() }
        UserDefaults.standard.removeObject(forKey: key)
        startNoted = false
    }

    @objc static var lineCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return (UserDefaults.standard.stringArray(forKey: key) ?? []).count
    }

    @objc static var text: String {
        lock.lock()
        defer { lock.unlock() }
        return (UserDefaults.standard.stringArray(forKey: key) ?? []).joined(separator: "\n")
    }

    @objc static func appStateName(_ state: UIApplication.State) -> String {
        switch state {
        case .active: return "active"
        case .inactive: return "inactive"
        case .background: return "background"
        @unknown default: return "unknown(\(state.rawValue))"
        }
    }
}
