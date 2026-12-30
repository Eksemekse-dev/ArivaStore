import Foundation

struct ArivaCoreError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

struct ArivaTrustedNumber: Decodable, Identifiable {
    let id: Int
    let numberWithDialCode: String
}

struct ArivaTwoFactorParams: Decodable {
    let lastError: String?
    let unknown: Bool
    let sms: Bool
    let numbers: [ArivaTrustedNumber]
}

enum ArivaTwoFactorReply {
    case code(String), sms(Int), devices, resend, abort
    var json: String {
        let value: Any
        switch self {
        case .code(let code): value = ["SubmitCode": code]
        case .sms(let id): value = ["SendSms": id]
        case .devices: value = "SendToDevices"
        case .resend: value = "ResendCode"
        case .abort: value = "Abort"
        }
        let data = try? JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed)
        return data.map { String(decoding: $0, as: UTF8.self) } ?? "\"Abort\""
    }
}

/// Trzyma wątek Rusta do czasu, aż użytkownik odpowie w interfejsie.
final class ArivaTwoFactorRequest: Identifiable, @unchecked Sendable {
    let id = UUID()
    let params: ArivaTwoFactorParams
    private let semaphore = DispatchSemaphore(value: 0)
    private var reply: ArivaTwoFactorReply?
    init(params: ArivaTwoFactorParams) { self.params = params }
    func answer(_ value: ArivaTwoFactorReply) {
        guard reply == nil else { return }
        reply = value
        semaphore.signal()
    }
    func wait() -> ArivaTwoFactorReply {
        semaphore.wait()
        return reply ?? .abort
    }
}

struct ArivaCertificate: Decodable, Identifiable {
    var id: String { serial }
    let serial: String
    let name: String?
    let machine: String?
}

/// Jak `ArivaTwoFactorRequest`: wątek Rusta czeka na wybór użytkownika.
final class ArivaCertificateRequest: Identifiable, @unchecked Sendable {
    let id = UUID()
    let certificates: [ArivaCertificate]
    private let semaphore = DispatchSemaphore(value: 0)
    private var answered = false
    private var serial: String?
    init(certificates: [ArivaCertificate]) { self.certificates = certificates }
    func answer(_ value: String?) {
        guard !answered else { return }
        answered = true
        serial = value
        semaphore.signal()
    }
    func wait() -> String? {
        semaphore.wait()
        return serial
    }
}

private final class ArivaLoginContext {
    let ask: (ArivaTwoFactorRequest) -> Void
    init(ask: @escaping (ArivaTwoFactorRequest) -> Void) { self.ask = ask }
}

private final class ArivaInstallContext {
    let report: (Double) -> Void
    let choose: (ArivaCertificateRequest) -> Void
    init(report: @escaping (Double) -> Void, choose: @escaping (ArivaCertificateRequest) -> Void) {
        self.report = report
        self.choose = choose
    }
}

private final class ArivaPairContext {
    let event: (String) -> Void
    init(_ event: @escaping (String) -> Void) { self.event = event }
}

enum ArivaCore {
    private struct Envelope<T: Decodable>: Decodable {
        let ok: T?
        let error: String?
    }

    struct Team: Decodable { let team_id: String }
    struct DeviceInfo: Decodable { let name: String; let udid: String }

    struct Installed: Decodable {
        let bundle_id: String?
        let name: String?
        let version: String?
        let expires: String?
        let memory_limit: Bool?
        let url_scheme: String?
        let cert: String?
        let reinstalled: Bool?
    }

    struct UnpackedApp: Decodable {
        let bundle_id: String?
        let name: String?
        let version: String?
        let executable: String?
        let app_path: String?
        let url_scheme: String?
    }

    struct Certificate: Decodable {
        let team_id: String
        let p12_hex: String
        let password: String
    }

    private static func decode<T: Decodable>(_ pointer: UnsafeMutablePointer<CChar>?) throws -> T {
        guard let pointer else { throw ArivaCoreError(message: arivaTr("Brak odpowiedzi rdzenia", "No response from core")) }
        defer { ariva_free(pointer) }
        let envelope = try JSONDecoder().decode(Envelope<T>.self, from: Data(String(cString: pointer).utf8))
        if let ok = envelope.ok { return ok }
        throw ArivaCoreError(message: envelope.error ?? arivaTr("Nieznany błąd", "Unknown error"))
    }

    private static func json(_ object: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    /// Wywołania rdzenia blokują, więc idą na osobny wątek.
    private static func background<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try work() })
            }
        }
    }

    static func login(_ request: [String: Any], twoFactor: @escaping (ArivaTwoFactorRequest) -> Void) async throws -> Team {
        let body = try json(request)
        return try await background {
            let context = Unmanaged.passRetained(ArivaLoginContext(ask: twoFactor))
            defer { context.release() }
            return try decode(ariva_login(body, { ctx, params in
                guard let ctx, let params,
                      let decoded = try? JSONDecoder().decode(ArivaTwoFactorParams.self, from: Data(String(cString: params).utf8))
                else { return nil }
                let request = ArivaTwoFactorRequest(params: decoded)
                Unmanaged<ArivaLoginContext>.fromOpaque(ctx).takeUnretainedValue().ask(request)
                return strdup(request.wait().json)
            }, context.toOpaque()))
        }
    }

    static func logout() async {
        _ = try? await background { ariva_logout() }
    }

    static func checkDevice(_ request: [String: Any]) async throws -> DeviceInfo {
        let body = try json(request)
        return try await background { try decode(ariva_check_device(body)) }
    }

    static func exportCertificate(choose: @escaping (ArivaCertificateRequest) -> Void) async throws -> Certificate {
        try await background {
            let context = Unmanaged.passRetained(ArivaInstallContext(report: { _ in }, choose: choose))
            defer { context.release() }
            return try decode(ariva_export_certificate({ ctx, params in
                guard let ctx, let params,
                      let list = try? JSONDecoder().decode([ArivaCertificate].self, from: Data(String(cString: params).utf8))
                else { return nil }
                let request = ArivaCertificateRequest(certificates: list)
                Unmanaged<ArivaInstallContext>.fromOpaque(ctx).takeUnretainedValue().choose(request)
                return request.wait().map { strdup("\"\($0)\"") } ?? nil
            }, context.toOpaque()))
        }
    }

    static func unpackIPA(_ request: [String: Any]) async throws -> UnpackedApp {
        let body = try json(request)
        return try await background { try decode(ariva_unpack_ipa(body)) }
    }

    static func install(_ request: [String: Any],
                        progress: @escaping (Double) -> Void,
                        choose: @escaping (ArivaCertificateRequest) -> Void) async throws -> Installed {
        let body = try json(request)
        return try await background {
            let context = Unmanaged.passRetained(ArivaInstallContext(report: progress, choose: choose))
            defer { context.release() }
            return try decode(ariva_install(body, { ctx, fraction in
                guard let ctx else { return }
                Unmanaged<ArivaInstallContext>.fromOpaque(ctx).takeUnretainedValue().report(fraction)
            }, { ctx, params in
                guard let ctx, let params,
                      let list = try? JSONDecoder().decode([ArivaCertificate].self, from: Data(String(cString: params).utf8))
                else { return nil }
                let request = ArivaCertificateRequest(certificates: list)
                Unmanaged<ArivaInstallContext>.fromOpaque(ctx).takeUnretainedValue().choose(request)
                return request.wait().map { strdup("\"\($0)\"") } ?? nil
            }, context.toOpaque()))
        }
    }

    static func refresh(_ request: [String: Any],
                        progress: @escaping (Double) -> Void,
                        choose: @escaping (ArivaCertificateRequest) -> Void) async throws -> Installed {
        let body = try json(request)
        return try await background {
            let context = Unmanaged.passRetained(ArivaInstallContext(report: progress, choose: choose))
            defer { context.release() }
            return try decode(ariva_refresh(body, { ctx, fraction in
                guard let ctx else { return }
                Unmanaged<ArivaInstallContext>.fromOpaque(ctx).takeUnretainedValue().report(fraction)
            }, { ctx, params in
                guard let ctx, let params,
                      let list = try? JSONDecoder().decode([ArivaCertificate].self, from: Data(String(cString: params).utf8))
                else { return nil }
                let request = ArivaCertificateRequest(certificates: list)
                Unmanaged<ArivaInstallContext>.fromOpaque(ctx).takeUnretainedValue().choose(request)
                return request.wait().map { strdup("\"\($0)\"") } ?? nil
            }, context.toOpaque()))
        }
    }

    struct DeviceApp: Decodable, Identifiable, Hashable {
        var id: String { bundle_id }
        let bundle_id: String
        let name: String
        let version: String?
        let debuggable: Bool
    }

    /// Blokuje do końca parowania; `event` przychodzi z wątku w tle.
    static func pairHost(_ request: [String: Any], event: @escaping (String) -> Void) async throws {
        struct Empty: Decodable {}
        let body = try json(request)
        let _: Empty = try await background {
            let context = Unmanaged.passRetained(ArivaPairContext(event))
            defer { context.release() }
            return try decode(ariva_pair_host(body, { ctx, text in
                guard let ctx, let text else { return }
                Unmanaged<ArivaPairContext>.fromOpaque(ctx).takeUnretainedValue().event(String(cString: text))
            }, context.toOpaque()))
        }
    }

    static func cancelPairing() { ariva_pair_cancel() }

    @discardableResult
    static func extractIcon(ipa: URL, to file: URL) -> Bool {
        ariva_ipa_icon(ipa.path, file.path)
    }

    static func listApps(_ request: [String: Any]) async throws -> [DeviceApp] {
        let body = try json(request)
        return try await background { try decode(ariva_list_apps(body)) }
    }
}
