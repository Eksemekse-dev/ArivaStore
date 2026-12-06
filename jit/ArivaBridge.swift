// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at
// https://mozilla.org/MPL/2.0/.
//
// Wejście C dla ArivaStore, kompilowane razem ze źródłami StikJIT. Aplikacja ładuje framework
// przez dlopen, bo sama obsługuje starsze systemy niż StikJIT.

import Foundation

public typealias ArivaJITLog = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Void

private struct ArivaJITRequest: Decodable {
    let pairing: String
    let deviceIP: String
    let port: Int
    let ddiDir: String
    /// PID działającego procesu albo bundle ID aplikacji do uruchomienia. Brak obu = samo przygotowanie.
    let pid: Int?
    let bundleID: String?
    let script: String?
    let scriptPath: String?
    let scriptBase64: String?
}

private func perform(_ request: ArivaJITRequest, log: @escaping (String) -> Void) throws {
    let pairing = URL(fileURLWithPath: request.pairing)
    let paths = DDIPaths.default(in: URL(fileURLWithPath: request.ddiDir, isDirectory: true))
    let configuration = StikJIT.Configuration(
        deviceAddress: request.deviceIP,
        rsdPort: UInt16(clamping: request.port))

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
    if let value = request.pid {
        pid = Int32(value)
    } else if let bundleID = request.bundleID {
        pid = try StikJIT.launchSuspended(bundleID: bundleID, pairingFile: pairing, configuration: configuration)
        log("Uruchomiono \(bundleID), PID \(pid).")
    } else {
        return
    }

    // Skrypt wykonuje się tylko na urządzeniach z TXM.
    let script: StikJIT.Script
    if let encoded = request.scriptBase64, !encoded.isEmpty {
        script = .customBase64(encoded)
    } else if let path = request.scriptPath {
        script = .custom(URL(fileURLWithPath: path))
    } else if request.script == "legacy" {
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

private func failure(_ message: String) -> NSError {
    NSError(domain: "ArivaJIT", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
}

/// Blokuje wątek do końca sesji. Zwraca nil po sukcesie albo opis błędu (zwolnij przez `free`).
@_cdecl("ariva_jit_run")
public func arivaJITRun(_ json: UnsafePointer<CChar>,
                        _ log: ArivaJITLog,
                        _ context: UnsafeMutableRawPointer?) -> UnsafeMutablePointer<CChar>? {
    do {
        let request = try JSONDecoder().decode(ArivaJITRequest.self, from: Data(String(cString: json).utf8))
        try perform(request) { line in line.withCString { log(context, $0) } }
        return nil
    } catch {
        return strdup(error.localizedDescription)
    }
}
