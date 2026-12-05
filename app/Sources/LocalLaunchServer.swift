import Foundation
import Network

struct PendingColdBootPayload: Codable {
    let appName: String
    let jit: Bool
    let scriptName: String
    let expiresAt: Date
}

enum PendingColdBoot {
    private static let key = "ariva.pendingColdBoot.v1"

    static func save(appName: String, jit: Bool, scriptName: String, ttlSeconds: TimeInterval = 30) {
        let payload = PendingColdBootPayload(
            appName: appName,
            jit: jit,
            scriptName: scriptName,
            expiresAt: Date().addingTimeInterval(ttlSeconds)
        )
        if let data = try? JSONEncoder().encode(payload) {
            UserDefaults.standard.set(data, forKey: key)
            UserDefaults.standard.synchronize()
        }
    }

    static func consumeValid() -> GuestLaunchRequest? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        UserDefaults.standard.removeObject(forKey: key)
        UserDefaults.standard.synchronize()
        guard let payload = try? JSONDecoder().decode(PendingColdBootPayload.self, from: data),
              payload.expiresAt > Date() else {
            return nil
        }
        return GuestLaunchRequest(
            appName: payload.appName,
            jit: payload.jit,
            scriptName: payload.scriptName
        )
    }
}

/// Wbudowany lokalny serwer strony przekierowania `launch.html` (bez aplikacji Skróty i bez internetu).
final class LocalLaunchServer {
    static let shared = LocalLaunchServer()

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "dev.eksemekse.arivastore.launchserver")
    private var appName = ""
    private var schemeURL = "arivastore://start"
    private var onServed: (() -> Void)?

    private init() {}

    func start(appName: String, schemeURL: String, onServed: @escaping () -> Void) async throws -> URL {
        stop()
        self.appName = appName
        self.schemeURL = schemeURL
        self.onServed = onServed

        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)

        let newListener = try NWListener(using: params)
        self.listener = newListener

        let port: UInt16 = try await withCheckedThrowingContinuation { cont in
            var resumed = false
            newListener.stateUpdateHandler = { state in
                guard !resumed else { return }
                switch state {
                case .ready:
                    if let p = newListener.port?.rawValue {
                        resumed = true
                        cont.resume(returning: p)
                    }
                case .failed(let error):
                    resumed = true
                    cont.resume(throwing: error)
                case .cancelled:
                    resumed = true
                    cont.resume(throwing: CoreError(message: "Anulowano serwer uruchomienia."))
                default:
                    break
                }
            }
            newListener.newConnectionHandler = { [weak self] conn in
                self?.handle(connection: conn)
            }
            newListener.start(queue: queue)
        }

        var comps = URLComponents()
        comps.scheme = "http"
        comps.host = "127.0.0.1"
        comps.port = Int(port)
        comps.path = "/launch.html"
        comps.queryItems = [URLQueryItem(name: "app", value: appName)]
        guard let url = comps.url else {
            throw CoreError(message: "Nie można utworzyć adresu strony przekierowania.")
        }
        return url
    }

    func stop() {
        listener?.cancel()
        listener = nil
        onServed = nil
    }

    private func handle(connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] _, _, _, _ in
            guard let self else {
                connection.cancel()
                return
            }
            let safeName = self.escapeHTML(self.appName)
            let safeHref = self.escapeHTML(self.schemeURL)
            let jsScheme = self.escapeJSString(self.schemeURL)
            let html = """
            <!doctype html>
            <html lang="pl">
            <head>
              <meta charset="utf-8" />
              <meta name="viewport" content="width=device-width,initial-scale=1" />
              <title>Ariva Launcher</title>
            </head>
            <body style="margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;background:#090d16;color:#f8fafc;font-family:-apple-system,BlinkMacSystemFont,sans-serif;padding:24px;">
              <div style="width:100%;max-width:380px;background:#111827;border:1px solid #1f2937;border-radius:16px;padding:24px;text-align:center;">
                <h1 style="margin:0 0 8px;font-size:18px;">Uruchamianie: \(safeName)</h1>
                <p style="margin:0 0 18px;font-size:13px;color:#94a3b8;line-height:1.5;">
                  ArivaStore została zamknięta. Za chwilę otworzy się sama aplikacja \(safeName).
                </p>
                <a href="\(safeHref)" style="display:block;padding:12px 16px;border-radius:12px;background:#2563eb;color:#ffffff;font-weight:600;font-size:14px;text-decoration:none;">
                  Otwórz \(safeName) teraz
                </a>
              </div>
              <script>
                setTimeout(function () {
                  window.location.href = "\(jsScheme)";
                }, 700);
              </script>
            </body>
            </html>
            """
            let body = Data(html.utf8)
            let header =
                "HTTP/1.1 200 OK\r\n" +
                "Content-Type: text/html; charset=utf-8\r\n" +
                "Content-Length: \(body.count)\r\n" +
                "Cache-Control: no-store\r\n" +
                "Connection: close\r\n\r\n"
            var payload = Data(header.utf8)
            payload.append(body)

            let callback = self.onServed
            self.onServed = nil
            connection.send(content: payload, completion: .contentProcessed { _ in
                connection.cancel()
                callback?()
            })
        }
    }

    private func escapeHTML(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private func escapeJSString(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
