import Foundation
import StikJIT

/// Silnik StikDebug (biblioteka StikJIT) w osobnym procesie ArivaStore:
/// proces, który sam sobie podpina debugger, zakleszcza się.
@objc(JITRequestHandler)
final class JITRequestHandler: NSObject, NSExtensionRequestHandling {
    private static let queue = DispatchQueue(label: "dev.eksemekse.arivastore.jit", qos: .userInitiated)

    func beginRequest(with context: NSExtensionContext) {
        let info = (context.inputItems.first as? NSExtensionItem)?.userInfo ?? [:]
        Self.queue.async {
            var log: [String] = []
            var reply: [String: Any]
            do {
                try Self.perform(info) { log.append($0) }
                reply = ["ok": true]
            } catch {
                reply = ["ok": false, "error": error.localizedDescription]
            }
            reply["log"] = log.suffix(40).joined(separator: "\n")
            let item = NSExtensionItem()
            item.userInfo = reply
            context.completeRequest(returningItems: [item], completionHandler: nil)
        }
    }

    private static func perform(_ info: [AnyHashable: Any], log: @escaping (String) -> Void) throws {
        guard let operation = info["operation"] as? String,
              let pairingData = info["pairing"] as? Data else {
            throw failure("Niepełne żądanie JIT.")
        }

        let fm = FileManager.default
        let pairing = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".plist")
        try pairingData.write(to: pairing, options: .atomic)
        defer { try? fm.removeItem(at: pairing) }

        let library = fm.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        let paths = DDIPaths.default(in: library.appendingPathComponent("StikJIT"))
        let configuration = StikJIT.Configuration(
            deviceAddress: info["deviceIP"] as? String ?? "10.7.0.1",
            rsdPort: UInt16(clamping: info["port"] as? Int ?? 49152))

        // Montuje DDI, jeśli trzeba (pierwszy raz po restarcie telefonu).
        switch StikJIT.prepareDevice(pairingFile: pairing, paths: paths, configuration: configuration) {
        case .ready:
            log("Urządzenie gotowe.")
        case .unreachable(let reason):
            throw failure("Brak połączenia z urządzeniem (czy LocalDevVPN jest włączony?): \(reason)")
        case .preparationFailed(let reason):
            throw failure("Przygotowanie urządzenia nieudane: \(reason)")
        }

        let pid: Int32
        switch operation {
        case "prepare":
            return
        case "process":
            guard let value = info["pid"] as? Int else { throw failure("Brak PID.") }
            pid = Int32(value)
        case "app":
            guard let bundleID = info["bundleID"] as? String else { throw failure("Brak bundle ID.") }
            pid = try StikJIT.launchSuspended(bundleID: bundleID, pairingFile: pairing, configuration: configuration)
            log("Uruchomiono \(bundleID), PID \(pid).")
        default:
            throw failure("Nieznana operacja JIT.")
        }

        // Skrypt wykonuje się tylko na urządzeniach z TXM.
        let script: StikJIT.Script
        if let custom = info["customScript"] as? String {
            script = .customBase64(custom)
        } else if info["script"] as? String == "legacy.js" {
            script = .legacy
        } else {
            script = .universal
        }
        try StikJIT.enableJIT(targetPID: pid,
                              pairingFile: pairing,
                              ddiPaths: paths,
                              configuration: configuration,
                              script: script,
                              progress: log)
    }

    private static func failure(_ message: String) -> NSError {
        NSError(domain: "ArivaJIT", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
