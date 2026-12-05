import Foundation
import JavaScriptCore

enum JITEngine {
    private static let fallbackUniversalJS = """
    function activate(ctx, arivaDebug) {
      arivaDebug.log("Start universal.js dla " + ctx.appName);
      arivaDebug.connectTunnel(ctx.deviceIP, ctx.rpPort);
      arivaDebug.attachDebugger(ctx.bundleID, ctx.target, ctx.onLaunch);
      arivaDebug.enableJITFlags(ctx.bundleID);
      arivaDebug.detachKeepJIT(ctx.bundleID);
      return { ok: true };
    }
    """

    private static let bundledDescriptions: [String: String] = [
        "universal.js": "Wbudowany skrypt uniwersalny dla aplikacji w Ariva i na iPhonie.",
        "stikdebug-compat.js": "Profil RPPairing kompatybilny z iOS 17.4–26.4+.",
        "emulation-boost.js": "Profil pod emulatory (DolphiniOS, UTM, PojavLauncher)."
    ]

    static func loadScripts() -> [JITScript] {
        var result: [JITScript] = []

        // 1. Wbudowane skrypty z paczki aplikacji (universal.js na pierwszym miejscu).
        let bundledOrder = ["universal", "stikdebug-compat", "emulation-boost"]
        for baseName in bundledOrder {
            let fileName = "\(baseName).js"
            let url = Bundle.main.url(forResource: baseName, withExtension: "js", subdirectory: "Scripts")
                ?? Bundle.main.url(forResource: baseName, withExtension: "js")
            if let url, let code = try? String(contentsOf: url, encoding: .utf8) {
                result.append(JITScript(
                    id: fileName,
                    name: fileName,
                    description: bundledDescriptions[fileName] ?? "Wbudowany skrypt ArivaStore.",
                    isBundled: true,
                    code: code
                ))
            } else if baseName == "universal" {
                result.append(JITScript(
                    id: fileName,
                    name: fileName,
                    description: bundledDescriptions[fileName] ?? "Wbudowany skrypt uniwersalny.",
                    isBundled: true,
                    code: fallbackUniversalJS
                ))
            }
        }

        // 2. Własne skrypty .js zaimportowane przez użytkownika.
        let files = (try? FileManager.default.contentsOfDirectory(at: Paths.scripts, includingPropertiesForKeys: nil)) ?? []
        for url in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard url.pathExtension.lowercased() == "js",
                  let code = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let name = url.lastPathComponent
            if result.contains(where: { $0.name == name }) { continue }
            result.append(JITScript(
                id: name,
                name: name,
                description: "Własny skrypt .js użytkownika.",
                isBundled: false,
                code: code
            ))
        }

        return result
    }

    static func run(
        script: JITScript,
        app: InstalledApp,
        deviceRequest: [String: Any]?,
        onLaunch: Bool,
        onLog: @escaping @Sendable (String) -> Void
    ) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try runSync(
                        script: script,
                        app: app,
                        deviceRequest: deviceRequest,
                        onLaunch: onLaunch,
                        onLog: onLog
                    )
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    static func runSync(
        script: JITScript,
        app: InstalledApp,
        deviceRequest: [String: Any]?,
        onLaunch: Bool,
        onLog: @escaping (String) -> Void
    ) throws {
                guard let jsContext = JSContext() else {
                    throw CoreError(message: "Nie można zainicjalizować silnika JavaScriptCore.")
                }

                var scriptError: String?
                jsContext.exceptionHandler = { _, exception in
                    scriptError = exception?.toString() ?? "Nieznany błąd JavaScript"
                }

                let logBlock: @convention(block) (String) -> Void = { message in
                    onLog(message)
                }

                let connectTunnelBlock: @convention(block) (String, Int) -> [String: Any] = { ip, port in
                    var req = deviceRequest ?? [:]
                    req["bundle_id"] = app.bundleID
                    req["mode"] = app.target == .ariva ? "in-app-debugger" : "remote-debugserver"
                    if app.target == .ariva || onLaunch {
                        req["pid"] = Int(ProcessInfo.processInfo.processIdentifier)
                    }
                    if req["device_ip"] == nil { req["device_ip"] = ip }
                    if req["rp_port"] == nil { req["rp_port"] = port }
                    do {
                        let res = try Core.activateJITSync(req)
                        return [
                            "transport": res.transport ?? "RSD",
                            "service": res.service ?? "debugproxy"
                        ]
                    } catch {
                        return ["error": error.localizedDescription]
                    }
                }

                let attachBlock: @convention(block) (String, String, Bool) -> [String: Any] = { bundleID, mode, waitLaunch in
                    onLog("Debugger Ariva: podpinanie do \(bundleID) [\(mode)]...")
                    return [
                        "pid": Int(ProcessInfo.processInfo.processIdentifier),
                        "bundleID": bundleID,
                        "waitForLaunch": waitLaunch
                    ]
                }

                let enableFlagsBlock: @convention(block) (String) -> String = { _ in
                    "CS_DEBUGGED, MAP_JIT_RX"
                }

                let detachBlock: @convention(block) (String) -> Void = { bundleID in
                    onLog("Debugger Ariva: odłączono bezpiecznie od \(bundleID) (JIT aktywny).")
                }

                let bridge = JSValue(newObjectIn: jsContext)!
                bridge.setObject(unsafeBitCast(logBlock, to: AnyObject.self), forKeyedSubscript: "log" as NSString)
                bridge.setObject(unsafeBitCast(connectTunnelBlock, to: AnyObject.self), forKeyedSubscript: "connectTunnel" as NSString)
                bridge.setObject(unsafeBitCast(attachBlock, to: AnyObject.self), forKeyedSubscript: "attachDebugger" as NSString)
                bridge.setObject(unsafeBitCast(enableFlagsBlock, to: AnyObject.self), forKeyedSubscript: "enableJITFlags" as NSString)
                bridge.setObject(unsafeBitCast(detachBlock, to: AnyObject.self), forKeyedSubscript: "detachKeepJIT" as NSString)

                let ctxObj: [String: Any] = [
                    "appName": app.name,
                    "bundleID": app.bundleID,
                    "version": app.version ?? "1.0",
                    "target": app.target.rawValue,
                    "deviceIP": (deviceRequest?["device_ip"] as? String) ?? "10.7.0.1",
                    "rpPort": (deviceRequest?["rp_port"] as? Int) ?? 49152,
                    "onLaunch": onLaunch
                ]

                jsContext.evaluateScript(script.code)
                if let scriptError {
                    throw CoreError(message: scriptError)
                }

                let entry = jsContext.objectForKeyedSubscript("activate")
                let fn = (entry != nil && !entry!.isUndefined) ? entry : jsContext.objectForKeyedSubscript("main")
                guard let fn, !fn.isUndefined else {
                    throw CoreError(message: "Skrypt \(script.name) musi definiować funkcję activate(ctx, arivaDebug).")
                }

                _ = fn.call(withArguments: [ctxObj, bridge])
                if let scriptError {
                    throw CoreError(message: scriptError)
                }
    }
}
