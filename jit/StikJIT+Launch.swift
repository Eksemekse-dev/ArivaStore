// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at
// https://mozilla.org/MPL/2.0/.
//
// Dodatek ArivaStore, kompilowany razem ze źródłami StikJIT. Tworzenie tunelu wzorowane na
// JITSession.swift (StikJIT), uruchamianie procesu na JITEnableContext.swift (StikDebug).

import Foundation
@_implementationOnly import idevice

public extension StikJIT {

    /// Uruchamia aplikację wstrzymaną i zwraca jej PID, gotowy dla `enableJIT`.
    /// Wymaga zamontowanego DDI (`prepareDevice`).
    static func launchSuspended(bundleID: String,
                                pairingFile: URL,
                                configuration: Configuration = .default) throws -> Int32 {
        let configuration = configuration.resolved()

        var pairing: OpaquePointer?
        try IdeviceFFI.check("failed to read pairing file") {
            pairingFile.path.withCString { rp_pairing_file_read($0, &pairing) }
        }
        guard let pairing else { throw StikJITError.pairingFile("unreadable at \(pairingFile.path)") }
        defer { rp_pairing_file_free(pairing) }

        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = configuration.rsdPort.bigEndian
        guard configuration.deviceAddress.withCString({ inet_pton(AF_INET, $0, &address.sin_addr) }) == 1 else {
            throw StikJITError.device(code: -1, subCode: 0, message: "Failed to parse device IP address")
        }

        var adapter: OpaquePointer?
        var handshake: OpaquePointer?
        defer {
            if let handshake { rsd_handshake_free(handshake) }
            if let adapter { adapter_free(adapter) }
        }
        try IdeviceFFI.check("failed to create RSD tunnel") {
            "ArivaStore".withCString { hostname in
                withUnsafePointer(to: &address) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                        tunnel_create_rppairing(
                            sa, socklen_t(MemoryLayout<sockaddr_in>.stride),
                            hostname, pairing, nil, nil,
                            &adapter, &handshake)
                    }
                }
            }
        }

        var server: OpaquePointer?
        defer { if let server { remote_server_free(server) } }
        try IdeviceFFI.check("failed to connect remote server") {
            remote_server_connect_rsd(adapter, handshake, &server)
        }

        var control: OpaquePointer?
        defer { if let control { process_control_free(control) } }
        try IdeviceFFI.check("failed to open process control") {
            process_control_new(server, &control)
        }

        var pid: UInt64 = 0
        try IdeviceFFI.check("failed to launch \(bundleID)") {
            bundleID.withCString {
                process_control_launch_app(control, $0, nil, 0, nil, 0, true, true, &pid)
            }
        }
        return Int32(pid)
    }
}
