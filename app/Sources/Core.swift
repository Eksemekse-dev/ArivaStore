import Foundation

struct CoreError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

struct TrustedNumber: Decodable, Identifiable {
    let id: Int
    let numberWithDialCode: String
}

struct TwoFactorParams: Decodable {
    let lastError: String?
    let unknown: Bool
    let sms: Bool
    let numbers: [TrustedNumber]
}

enum TwoFactorReply {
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
final class TwoFactorRequest: Identifiable, @unchecked Sendable {
    let id = UUID()
    let params: TwoFactorParams
    private let semaphore = DispatchSemaphore(value: 0)
    private var reply: TwoFactorReply?
    init(params: TwoFactorParams) { self.params = params }
    func answer(_ value: TwoFactorReply) {
        guard reply == nil else { return }
        reply = value
        semaphore.signal()
    }
    func wait() -> TwoFactorReply {
        semaphore.wait()
        return reply ?? .abort
    }
}

struct Certificate: Decodable, Identifiable {
    var id: String { serial }
    let serial: String
    let name: String?
    let machine: String?
}

/// Jak `TwoFactorRequest`: wątek Rusta czeka na wybór użytkownika.
final class CertificateRequest: Identifiable, @unchecked Sendable {
    let id = UUID()
    let certificates: [Certificate]
    private let semaphore = DispatchSemaphore(value: 0)
    private var answered = false
    private var serial: String?
    init(certificates: [Certificate]) { self.certificates = certificates }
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

private final class LoginContext {
    let ask: (TwoFactorRequest) -> Void
    init(ask: @escaping (TwoFactorRequest) -> Void) { self.ask = ask }
}

private final class InstallContext {
    let report: (Double) -> Void
    let choose: (CertificateRequest) -> Void
    init(report: @escaping (Double) -> Void, choose: @escaping (CertificateRequest) -> Void) {
        self.report = report
        self.choose = choose
    }
}

enum Core {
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
    }

    struct UnpackedApp: Decodable {
        let bundle_id: String?
        let name: String?
        let version: String?
        let executable: String?
        let app_path: String?
        let url_scheme: String?
    }

    struct SignGuestResult: Decodable {
        let signed: Bool
        let app_path: String?
        let team_id: String?
        let serial: String?
        let p12_hex: String?
        let password: String?
    }

    struct JITActivationResult: Decodable {
        let bundle_id: String?
        let mode: String?
        let transport: String?
        let service: String?
        let cs_debugged: Bool?
    }

    private static func decode<T: Decodable>(_ pointer: UnsafeMutablePointer<CChar>?) throws -> T {
        guard let pointer else { throw CoreError(message: "Brak odpowiedzi rdzenia") }
        defer { ariva_free(pointer) }
        let envelope = try JSONDecoder().decode(Envelope<T>.self, from: Data(String(cString: pointer).utf8))
        if let ok = envelope.ok { return ok }
        throw CoreError(message: envelope.error ?? "Nieznany błąd")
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

    static func login(_ request: [String: Any], twoFactor: @escaping (TwoFactorRequest) -> Void) async throws -> Team {
        let body = try json(request)
        return try await background {
            let context = Unmanaged.passRetained(LoginContext(ask: twoFactor))
            defer { context.release() }
            return try decode(ariva_login(body, { ctx, params in
                guard let ctx, let params,
                      let decoded = try? JSONDecoder().decode(TwoFactorParams.self, from: Data(String(cString: params).utf8))
                else { return nil }
                let request = TwoFactorRequest(params: decoded)
                Unmanaged<LoginContext>.fromOpaque(ctx).takeUnretainedValue().ask(request)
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

    static func signGuestApp(_ request: [String: Any]) async throws -> SignGuestResult {
        let body = try json(request)
        return try await background { try decode(ariva_sign_guest_app(body)) }
    }

    static func unpackIPA(_ request: [String: Any]) async throws -> UnpackedApp {
        let body = try json(request)
        return try await background { try decode(ariva_unpack_ipa(body)) }
    }

    static func activateJIT(_ request: [String: Any]) async throws -> JITActivationResult {
        let body = try json(request)
        return try await background { try decode(ariva_activate_jit(body)) }
    }

    static func activateJITSync(_ request: [String: Any]) throws -> JITActivationResult {
        let body = try json(request)
        return try decode(ariva_activate_jit(body))
    }

    static func install(_ request: [String: Any],
                        progress: @escaping (Double) -> Void,
                        choose: @escaping (CertificateRequest) -> Void) async throws -> Installed {
        let body = try json(request)
        return try await background {
            let context = Unmanaged.passRetained(InstallContext(report: progress, choose: choose))
            defer { context.release() }
            return try decode(ariva_install(body, { ctx, fraction in
                guard let ctx else { return }
                Unmanaged<InstallContext>.fromOpaque(ctx).takeUnretainedValue().report(fraction)
            }, { ctx, params in
                guard let ctx, let params,
                      let list = try? JSONDecoder().decode([Certificate].self, from: Data(String(cString: params).utf8))
                else { return nil }
                let request = CertificateRequest(certificates: list)
                Unmanaged<InstallContext>.fromOpaque(ctx).takeUnretainedValue().choose(request)
                return request.wait().map { strdup("\"\($0)\"") } ?? nil
            }, context.toOpaque()))
        }
    }
}
