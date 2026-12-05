import Foundation
import Network

enum ArivaShortcutBuilder {
    static func safeFileStem(for appName: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = appName.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let stem = String(cleaned).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return stem.isEmpty ? "App" : stem
    }

    static func shortcutTitle(for appName: String, universal: Bool) -> String {
        universal ? "ArivaStart" : "Ariva - \(appName)"
    }

    /// Tworzy binarny plik `.shortcut` (bplist00) z gotowymi akcjami i adresem otwarcia aplikacji.
    static func buildBinaryShortcut(launchURLString: String, universal: Bool) throws -> Data {
        let urlActionUUID = UUID().uuidString.uppercased()

        let urlAction: [String: Any]
        if universal {
            urlAction = [
                "WFWorkflowActionIdentifier": "is.workflow.actions.url",
                "WFWorkflowActionParameters": [
                    "UUID": urlActionUUID,
                    "WFURLActionURL": [
                        "WFSerializationType": "WFTextTokenString",
                        "Value": [
                            "attachmentsByRange": [
                                "{0, 1}": [
                                    "Type": "ExtensionInput",
                                ]
                            ],
                            "string": "\u{FFFC}",
                        ],
                    ],
                ],
            ]
        } else {
            urlAction = [
                "WFWorkflowActionIdentifier": "is.workflow.actions.url",
                "WFWorkflowActionParameters": [
                    "UUID": urlActionUUID,
                    "WFURLActionURL": launchURLString,
                ],
            ]
        }

        let openURLAction: [String: Any] = [
            "WFWorkflowActionIdentifier": "is.workflow.actions.openurl",
            "WFWorkflowActionParameters": [
                "WFInput": [
                    "WFSerializationType": "WFTextTokenAttachment",
                    "Value": [
                        "OutputName": "URL",
                        "OutputUUID": urlActionUUID,
                        "Type": "ActionOutput",
                    ],
                ]
            ],
        ]

        let workflow: [String: Any] = [
            "WFWorkflowActions": [urlAction, openURLAction],
            "WFWorkflowClientVersion": "2600.0.4",
            "WFWorkflowHasOutputFallback": false,
            "WFWorkflowHasShortcutInputVariables": universal,
            "WFWorkflowIcon": [
                "WFWorkflowIconGlyphNumber": 59771,
                "WFWorkflowIconStartColor": 463140863,
            ],
            "WFWorkflowImportQuestions": [] as [Any],
            "WFWorkflowInputContentItemClasses": [
                "WFStringContentItem",
                "WFURLContentItem",
            ],
            "WFWorkflowMinimumClientVersion": 900,
            "WFWorkflowMinimumClientVersionString": "900",
            "WFWorkflowOutputContentItemClasses": [] as [Any],
            "WFWorkflowTypes": ["Watch", "NCWidget"],
        ]

        return try PropertyListSerialization.data(
            fromPropertyList: workflow,
            format: .binary,
            options: 0
        )
    }

    static func writeShortcutFiles(for app: InstalledApp, launchURLString: String) throws -> (perApp: URL, universal: URL) {
        let perAppData = try buildBinaryShortcut(launchURLString: launchURLString, universal: false)
        let universalData = try buildBinaryShortcut(launchURLString: launchURLString, universal: true)

        let perAppURL = Paths.shortcuts.appendingPathComponent("Ariva-\(safeFileStem(for: app.name)).shortcut")
        let universalURL = Paths.shortcuts.appendingPathComponent("ArivaStart.shortcut")

        try perAppData.write(to: perAppURL, options: .atomic)
        try universalData.write(to: universalURL, options: .atomic)
        return (perAppURL, universalURL)
    }
}

/// Lokalny serwer HTTP (127.0.0.1) serwujący wygenerowany plik `.shortcut` do `shortcuts://import-shortcut`
/// oraz stronę przekierowania `launch.html` dla bezpiecznego zimnego startu.
final class LocalShortcutServer {
    static let shared = LocalShortcutServer()

    private var listener: NWListener?
    private var routes: [String: (contentType: String, body: Data)] = [:]
    private let queue = DispatchQueue(label: "dev.eksemekse.arivastore.shortcutserver")
    private var stopWorkItem: DispatchWorkItem?

    private init() {}

    func serve(perAppData: Data, universalData: Data) async throws -> UInt16 {
        routes = [
            "/app.shortcut": ("application/x-apple-shortcut", perAppData),
            "/ArivaStart.shortcut": ("application/x-apple-shortcut", universalData),
        ]

        if let existing = listener, let port = existing.port?.rawValue {
            scheduleAutoStop()
            return port
        }

        stop()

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
                    cont.resume(throwing: CoreError(message: "Anulowano lokalny serwer skrótów."))
                default:
                    break
                }
            }

            newListener.newConnectionHandler = { [weak self] conn in
                self?.handle(connection: conn)
            }
            newListener.start(queue: queue)
        }

        scheduleAutoStop()
        return port
    }

    func stop() {
        stopWorkItem?.cancel()
        stopWorkItem = nil
        listener?.cancel()
        listener = nil
    }

    private func scheduleAutoStop() {
        stopWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.stop()
        }
        stopWorkItem = item
        queue.asyncAfter(deadline: .now() + 90, execute: item)
    }

    private func handle(connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, _, _ in
            guard let self else {
                connection.cancel()
                return
            }
            let reqText = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let firstLine = reqText.split(separator: "\r\n", maxSplits: 1).first ?? ""
            let parts = firstLine.split(separator: " ")
            let rawTarget = parts.count >= 2 ? String(parts[1]) : "/"
            let pathOnly = rawTarget.split(separator: "?", maxSplits: 1).first.map(String.init) ?? "/"

            let responseData: Data
            if let entry = self.routes[pathOnly] {
                let header =
                    "HTTP/1.1 200 OK\r\n" +
                    "Content-Type: \(entry.contentType)\r\n" +
                    "Content-Length: \(entry.body.count)\r\n" +
                    "Connection: close\r\n\r\n"
                var payload = Data(header.utf8)
                payload.append(entry.body)
                responseData = payload
            } else if pathOnly == "/launch.html" {
                let html = Self.localLaunchHTML()
                let body = Data(html.utf8)
                let header =
                    "HTTP/1.1 200 OK\r\n" +
                    "Content-Type: text/html; charset=utf-8\r\n" +
                    "Content-Length: \(body.count)\r\n" +
                    "Connection: close\r\n\r\n"
                var payload = Data(header.utf8)
                payload.append(body)
                responseData = payload
            } else {
                let body = Data("Not Found".utf8)
                let header =
                    "HTTP/1.1 404 Not Found\r\n" +
                    "Content-Length: \(body.count)\r\n" +
                    "Connection: close\r\n\r\n"
                var payload = Data(header.utf8)
                payload.append(body)
                responseData = payload
            }

            connection.send(content: responseData, completion: .contentProcessed { _ in
                connection.cancel()
            })
        }
    }

    private static func localLaunchHTML() -> String {
        """
        <!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Ariva Launcher</title></head>
        <body style="background:#090d16;color:#fff;font-family:-apple-system,sans-serif;padding:32px">
        <script>
        var p=new URLSearchParams(location.search);
        var a=p.get('app')||p.get('start')||'';
        var j=p.get('jit')||'1';
        var s=p.get('script')||'universal.js';
        if(a){var u='arivastore://start?app='+encodeURIComponent(a)+'&jit='+encodeURIComponent(j)+'&script='+encodeURIComponent(s);setTimeout(function(){location.href=u;},350);}
        </script>
        <p>Uruchamianie aplikacji w ArivaStore...</p></body></html>
        """
    }
}
