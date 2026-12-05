import Darwin
import Foundation
import MachO
import SwiftUI
import UIKit

struct GuestLaunchRequest: Equatable {
    let appName: String
    let jit: Bool?
    let scriptName: String?

    static func parse(from args: [String]) -> GuestLaunchRequest? {
        for (idx, raw) in args.enumerated() {
            if raw.hasPrefix("start=") {
                let value = String(raw.dropFirst("start=".count)).trimmingCharacters(in: CharacterSet(charactersIn: "\"\' "))
                if !value.isEmpty { return GuestLaunchRequest(appName: value, jit: nil, scriptName: nil) }
            } else if raw.hasPrefix("start\"") {
                let value = String(raw.dropFirst("start".count)).trimmingCharacters(in: CharacterSet(charactersIn: "\"\'{} "))
                if !value.isEmpty { return GuestLaunchRequest(appName: value, jit: nil, scriptName: nil) }
            } else if raw == "--start", idx + 1 < args.count {
                let value = args[idx + 1].trimmingCharacters(in: CharacterSet(charactersIn: "\"\' "))
                if !value.isEmpty { return GuestLaunchRequest(appName: value, jit: nil, scriptName: nil) }
            } else if let url = URL(string: raw), let parsed = parse(from: url) {
                return parsed
            }
        }
        return nil
    }

    static func parse(from url: URL) -> GuestLaunchRequest? {
        guard url.scheme?.lowercased() == "arivastore" else { return nil }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let host = url.host?.lowercased() ?? ""
        let pathTarget = url.pathComponents.dropFirst().first
        let queryApp = components?.queryItems?.first(where: { $0.name == "app" || $0.name == "start" })?.value
        let target: String?
        if host == "start" {
            target = queryApp ?? pathTarget
        } else {
            target = queryApp
        }
        guard let clean = target?.trimmingCharacters(in: CharacterSet(charactersIn: "\"\' ")), !clean.isEmpty else {
            return nil
        }
        let jitParam = components?.queryItems?.first(where: { $0.name == "jit" })?.value
        let jitBool: Bool? = jitParam.map { $0 == "1" || $0.lowercased() == "true" }
        let script = components?.queryItems?.first(where: { $0.name == "script" })?.value
        return GuestLaunchRequest(appName: clean, jit: jitBool, scriptName: script)
    }
}

/// Lekki moduł rozruchowy uruchamiany przy starcie z argumentem `start="[appname]"`.
/// Nie ładuje interfejsu sklepu ArivaStore ani jego procesów.
struct GuestBootstrapView: View {
    let request: GuestLaunchRequest
    @State private var statusText: String?

    var body: some View {
        Group {
            if let statusText {
                VStack(spacing: 12) {
                    ProgressView()
                    Text(statusText)
                        .font(.footnote.monospaced())
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(.systemBackground))
            } else {
                Color(.systemBackground)
                    .ignoresSafeArea()
            }
        }
        .task { await bootGuest() }
    }

    @MainActor
    private func bootGuest() async {
        statusText = "Uruchamianie \(request.appName)..."

        guard let data = try? Data(contentsOf: Paths.installed),
              let apps = try? JSONDecoder().decode([InstalledApp].self, from: data),
              let app = apps.first(where: {
                  $0.target == .ariva &&
                  ($0.name.caseInsensitiveCompare(request.appName) == .orderedSame ||
                   $0.bundleID.caseInsensitiveCompare(request.appName) == .orderedSame)
              }) else {
            statusText = "Nie znaleziono aplikacji \(request.appName) w Ariva. Zamknij i otwórz ArivaStore ponownie."
            return
        }

        let shouldJIT = request.jit ?? app.autoJITOnLaunch
        let scriptName = request.scriptName ?? app.jitScriptName
        if shouldJIT {
            statusText = "Aktywacja JIT (\(scriptName))..."
            let scripts = JITEngine.loadScripts()
            if let script = scripts.first(where: { $0.name == scriptName }) ?? scripts.first {
                var devReq: [String: Any] = [
                    "device_ip": UserDefaults.standard.string(forKey: "deviceIP") ?? "10.7.0.1",
                    "rp_port": UserDefaults.standard.integer(forKey: "rpPort") == 0
                        ? 49152
                        : UserDefaults.standard.integer(forKey: "rpPort"),
                    "fallback_ips": wifiAddresses(),
                ]
                if FileManager.default.fileExists(atPath: Paths.pairing.path) {
                    devReq["pairing_path"] = Paths.pairing.path
                }
                try? await JITEngine.run(
                    script: script,
                    app: app,
                    deviceRequest: devReq,
                    onLaunch: true
                ) { _ in }
            }
        }

        guard let appURL = resolveAppURL(for: app) else {
            statusText = "Brak rozpakowanego pakietu .app dla \(app.name)."
            return
        }

        // Ładowanie podpisanego pliku wykonywalnego .app i oddanie GUI docelowej aplikacji.
        do {
            try GuestBinaryLoader.launch(appURL: appURL, executableName: app.executableName)
            statusText = nil
        } catch {
            statusText = error.localizedDescription
        }
    }

    private func resolveAppURL(for app: InstalledApp) -> URL? {
        if let path = app.appPath {
            let url = URL(fileURLWithPath: path)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        if let dir = app.containerDir {
            let payload = Paths.arivaApps.appendingPathComponent(dir).appendingPathComponent("Payload")
            let contents = (try? FileManager.default.contentsOfDirectory(at: payload, includingPropertiesForKeys: nil)) ?? []
            return contents.first(where: { $0.pathExtension == "app" })
        }
        return nil
    }
}

enum GuestBinaryLoader {
    typealias EntryPointFn = @convention(c) (Int32, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> Int32

    @MainActor
    static func launch(appURL: URL, executableName: String?) throws {
        guard let bundle = Bundle(url: appURL) else {
            throw CoreError(message: "Nie można otworzyć pakietu .app")
        }

        let info = bundle.infoDictionary ?? [:]
        let exeName = executableName ?? (info["CFBundleExecutable"] as? String)
        guard let exeName else {
            throw CoreError(message: "Brak CFBundleExecutable w Info.plist aplikacji.")
        }

        let exePath = appURL.appendingPathComponent(exeName).path
        guard let handle = dlopen(exePath, RTLD_NOW | RTLD_GLOBAL) else {
            let reason = dlerror().map { String(cString: $0) } ?? "nieznany błąd dlopen"
            throw CoreError(message: "Błąd ładowania .app (wymagany podpis certyfikatem): \(reason)")
        }

        // 1. Jeśli aplikacja udostępnia symbol główny lub ArivaEntryOffset, uruchamiamy jej kod.
        if let sym = dlsym(handle, "main") {
            let entry = unsafeBitCast(sym, to: EntryPointFn.self)
            let arg0 = strdup(exePath)
            var argv: [UnsafeMutablePointer<CChar>?] = [arg0, nil]
            _ = argv.withUnsafeMutableBufferPointer { buf in
                entry(1, buf.baseAddress)
            }
            free(arg0)
            return
        }

        if let offsetNum = info["ArivaEntryOffset"] as? NSNumber {
            let targetOffset = offsetNum.uint64Value
            for i in 0..<_dyld_image_count() {
                if let namePtr = _dyld_get_image_name(i),
                   String(cString: namePtr) == exePath,
                   let header = _dyld_get_image_header(i) {
                    let base = UInt64(UInt(bitPattern: header))
                    if let fnPtr = UnsafeRawPointer(bitPattern: UInt(truncatingIfNeeded: base &+ targetOffset)) {
                        let entry = unsafeBitCast(fnPtr, to: EntryPointFn.self)
                        let arg0 = strdup(exePath)
                        var argv: [UnsafeMutablePointer<CChar>?] = [arg0, nil]
                        _ = argv.withUnsafeMutableBufferPointer { buf in
                            entry(1, buf.baseAddress)
                        }
                        free(arg0)
                        return
                    }
                }
            }
        }

        // 2. Podmiana głównego kontrolera okna bezpośrednio na interfejs docelowego .app
        if let storyboardName = info["UIMainStoryboardFile"] as? String {
            let sb = UIStoryboard(name: storyboardName, bundle: bundle)
            if let rootVC = sb.instantiateInitialViewController() {
                presentAsRootWindow(rootVC)
                return
            }
        }

        if let principalName = info["NSPrincipalClass"] as? String ?? info["CFBundlePrincipalClass"] as? String,
           let principalClass = NSClassFromString(principalName) as? UIViewController.Type {
            presentAsRootWindow(principalClass.init())
            return
        }
    }

    @MainActor
    private static func presentAsRootWindow(_ controller: UIViewController) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = scenes.first?.windows.first(where: { $0.isKeyWindow }) ?? scenes.first?.windows.first else {
            return
        }
        window.rootViewController = controller
        window.makeKeyAndVisible()
    }
}
