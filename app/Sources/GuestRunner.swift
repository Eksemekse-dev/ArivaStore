import Darwin
import Foundation
import MachO
import ObjectiveC.runtime
import SwiftUI
import UIKit

/// Zapisuje cel zimnego startu na dysku przed natywnym przeładowaniem ArivaStore,
/// aby `main.swift` uruchomił wybraną aplikację zamiast GUI ArivaStore.
enum PendingColdBoot {
    private static let key = "ArivaPendingColdBoot"

    static func save(appName: String, jit: Bool, scriptName: String, ttlSeconds: TimeInterval = 45) {
        let payload: [String: Any] = [
            "appName": appName,
            "jit": jit,
            "scriptName": scriptName,
            "expiresAt": Date().timeIntervalSince1970 + ttlSeconds
        ]
        UserDefaults.standard.set(payload, forKey: key)
        UserDefaults.standard.synchronize()
    }

    static func consumeValid() -> GuestLaunchRequest? {
        guard let payload = UserDefaults.standard.dictionary(forKey: key) else { return nil }
        UserDefaults.standard.removeObject(forKey: key)
        UserDefaults.standard.synchronize()

        guard let appName = payload["appName"] as? String, !appName.isEmpty,
              let expiresAt = payload["expiresAt"] as? TimeInterval,
              Date().timeIntervalSince1970 <= expiresAt else {
            return nil
        }

        let jit = payload["jit"] as? Bool
        let scriptName = payload["scriptName"] as? String
        return GuestLaunchRequest(appName: appName, jit: jit, scriptName: scriptName)
    }
}

struct GuestLaunchRequest: Equatable {
    let appName: String
    let jit: Bool?
    let scriptName: String?

    static func parse(from args: [String]) -> GuestLaunchRequest? {
        for (idx, raw) in args.enumerated() {
            if raw.hasPrefix("start=") {
                let value = String(raw.dropFirst("start=".count)).trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                if !value.isEmpty { return GuestLaunchRequest(appName: value, jit: nil, scriptName: nil) }
            } else if raw.hasPrefix("start\"") {
                let value = String(raw.dropFirst("start".count)).trimmingCharacters(in: CharacterSet(charactersIn: "\"'{} "))
                if !value.isEmpty { return GuestLaunchRequest(appName: value, jit: nil, scriptName: nil) }
            } else if raw == "--start", idx + 1 < args.count {
                let value = args[idx + 1].trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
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
        guard let clean = target?.trimmingCharacters(in: CharacterSet(charactersIn: "\"' ")), !clean.isEmpty else {
            return nil
        }
        let jitParam = components?.queryItems?.first(where: { $0.name == "jit" })?.value
        let jitBool: Bool? = jitParam.map { $0 == "1" || $0.lowercased() == "true" }
        let script = components?.queryItems?.first(where: { $0.name == "script" })?.value
        return GuestLaunchRequest(appName: clean, jit: jitBool, scriptName: script)
    }
}

private final class GuestBundleProxy {
    static var targetBundle: Bundle?
    private static var installed = false

    static func install(bundle: Bundle) {
        targetBundle = bundle
        guard !installed else { return }
        installed = true
        guard let orig = class_getClassMethod(Bundle.self, #selector(getter: Bundle.main)),
              let repl = class_getClassMethod(Bundle.self, #selector(Bundle.ariva_guestMainBundle)) else {
            return
        }
        method_exchangeImplementations(orig, repl)
    }
}

private extension Bundle {
    @objc class func ariva_guestMainBundle() -> Bundle {
        GuestBundleProxy.targetBundle ?? ariva_guestMainBundle()
    }
}

enum GuestBinaryLoader {
    typealias EntryPointFn = @convention(c) (Int32, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> Int32

    static func resolveAppURL(for app: InstalledApp) -> URL? {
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

    static func executableURL(for app: InstalledApp) -> URL? {
        guard let appURL = resolveAppURL(for: app),
              let bundle = Bundle(url: appURL),
              let exeName = app.executableName ?? (bundle.infoDictionary?["CFBundleExecutable"] as? String) else {
            return nil
        }
        return appURL.appendingPathComponent(exeName)
    }

    /// Sprawdza nagłówek Mach-O pliku wykonywalnego, aby upewnić się, że został skonwertowany z MH_EXECUTE na MH_DYLIB.
    static func isMachODylib(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let header = handle.readData(ofLength: 64)
        guard header.count >= 16 else { return false }

        let magicLE = header.subdata(in: 0..<4).withUnsafeBytes { $0.load(as: UInt32.self) }
        if magicLE == 0xfeed_facf {
            let filetype = header.subdata(in: 12..<16).withUnsafeBytes { $0.load(as: UInt32.self) }
            return filetype == 6 // MH_DYLIB
        }

        let magicBE = UInt32(bigEndian: magicLE)
        if magicBE == 0xcafe_babe {
            let nfat = Int(UInt32(bigEndian: header.subdata(in: 4..<8).withUnsafeBytes { $0.load(as: UInt32.self) }))
            guard nfat > 0, nfat < 16 else { return false }
            let fatTable = (try? handle.readData(ofLength: nfat * 20)) ?? Data()
            _ = fatTable
            try? handle.seek(toOffset: 8)
            let entries = handle.readData(ofLength: nfat * 20)
            for i in 0..<nfat {
                let off = i * 20
                guard entries.count >= off + 12 else { continue }
                let sliceOff = UInt64(UInt32(bigEndian: entries.subdata(in: (off + 8)..<(off + 12)).withUnsafeBytes { $0.load(as: UInt32.self) }))
                try? handle.seek(toOffset: sliceOff)
                let sliceHdr = handle.readData(ofLength: 16)
                guard sliceHdr.count >= 16 else { continue }
                let m = sliceHdr.subdata(in: 0..<4).withUnsafeBytes { $0.load(as: UInt32.self) }
                let cpu = sliceHdr.subdata(in: 4..<8).withUnsafeBytes { $0.load(as: UInt32.self) }
                let ft = sliceHdr.subdata(in: 12..<16).withUnsafeBytes { $0.load(as: UInt32.self) }
                if m == 0xfeed_facf && cpu == 0x0100_000c {
                    return ft == 6
                }
            }
        }
        return false
    }

    /// Wywoływane z `main.swift` PRZED `UIApplicationMain`, aby docelowa aplikacja (np. YouTube)
    /// przejęła cały proces i uruchomiła własne `UIApplicationMain` bez GUI ArivaStore.
    static func bootBeforeUIApplicationMain(request: GuestLaunchRequest) -> String? {
        guard let data = try? Data(contentsOf: Paths.installed),
              let apps = try? JSONDecoder().decode([InstalledApp].self, from: data),
              let app = apps.first(where: {
                  $0.target == .ariva &&
                  ($0.name.caseInsensitiveCompare(request.appName) == .orderedSame ||
                   $0.bundleID.caseInsensitiveCompare(request.appName) == .orderedSame)
              }) else {
            return "Nie znaleziono aplikacji \(request.appName) w Ariva."
        }

        let shouldJIT = request.jit ?? app.autoJITOnLaunch
        let scriptName = request.scriptName ?? app.jitScriptName
        if shouldJIT {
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
                let sem = DispatchSemaphore(value: 0)
                DispatchQueue.global(qos: .userInitiated).async {
                    try? JITEngine.runSync(
                        script: script,
                        app: app,
                        deviceRequest: devReq,
                        onLaunch: true
                    ) { _ in }
                    sem.signal()
                }
                _ = sem.wait(timeout: .now() + 8)
            }
        }

        guard let appURL = resolveAppURL(for: app),
              let bundle = Bundle(url: appURL) else {
            return "Brak rozpakowanego pakietu .app dla \(app.name)."
        }

        let info = bundle.infoDictionary ?? [:]
        guard let exeName = app.executableName ?? (info["CFBundleExecutable"] as? String) else {
            return "Brak CFBundleExecutable w Info.plist aplikacji \(app.name)."
        }

        let exeURL = appURL.appendingPathComponent(exeName)
        guard isMachODylib(at: exeURL) else {
            return "Plik \(app.name).app wymaga ponownego podpisania w ArivaStore (nie został jeszcze przekonwertowany na dylib)."
        }

        let exePath = exeURL.resolvingSymlinksInPath().path
        var sigError: NSString?
        if !ArivaSecuritySigner.verifyExecutableSignature(atPath: exePath, errorMessage: &sigError) {
            let detail = sigError as String? ?? "nieznany błąd podpisu"
            return "Podpis pliku .app nie przeszedł walidacji jądra (\(detail)). Otwórz Ustawienia, zaloguj się na to samo Apple ID co ArivaStore i spróbuj ponownie."
        }

        // Izolujemy HOME/TMPDIR do kontenera wybranej aplikacji, aby nie nadpisywała danych ArivaStore.
        if let containerDir = app.containerDir {
            let dataHome = Paths.arivaApps.appendingPathComponent(containerDir).appendingPathComponent("Data", isDirectory: true)
            let fm = FileManager.default
            for sub in ["Documents", "Library/Caches", "Library/Preferences", "tmp"] {
                try? fm.createDirectory(at: dataHome.appendingPathComponent(sub, isDirectory: true), withIntermediateDirectories: true)
            }
            let homePath = dataHome.resolvingSymlinksInPath().path
            let tmpPath = dataHome.appendingPathComponent("tmp", isDirectory: true).resolvingSymlinksInPath().path + "/"
            setenv("HOME", homePath, 1)
            setenv("CFFIXED_USER_HOME", homePath, 1)
            setenv("TMPDIR", tmpPath, 1)
        }

        // Podmieniamy Bundle.main na docelowy pakiet .app zanim uruchomimy kod aplikacji.
        GuestBundleProxy.install(bundle: bundle)

        guard let handle = dlopen(exePath, RTLD_NOW | RTLD_GLOBAL) else {
            let reason = dlerror().map { String(cString: $0) } ?? "nieznany błąd dlopen"
            return "Błąd ładowania .app (wymagany podpis certyfikatem): \(reason)"
        }

        if let sym = dlsym(handle, "main") {
            let entry = unsafeBitCast(sym, to: EntryPointFn.self)
            let arg0 = strdup(exePath)
            var argv: [UnsafeMutablePointer<CChar>?] = [arg0, nil]
            _ = argv.withUnsafeMutableBufferPointer { buf in
                entry(1, buf.baseAddress)
            }
            free(arg0)
            return nil
        }

        if let offsetNum = info["ArivaEntryOffset"] as? NSNumber {
            let targetOffset = offsetNum.uint64Value
            for i in 0..<_dyld_image_count() {
                if let namePtr = _dyld_get_image_name(i) {
                    let loadedPath = URL(fileURLWithPath: String(cString: namePtr)).resolvingSymlinksInPath().path
                    if (loadedPath == exePath || loadedPath.hasSuffix("/" + exeName)),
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
                            return nil
                        }
                    }
                }
            }
        }

        return "Nie znaleziono punktu startowego (LC_MAIN / ArivaEntryOffset) dla \(app.name)."
    }

    @MainActor
    static func launchInsideExistingScene(appURL: URL, executableName: String?) throws {
        guard let bundle = Bundle(url: appURL) else {
            throw CoreError(message: "Nie można otworzyć pakietu .app")
        }
        let info = bundle.infoDictionary ?? [:]
        guard let exeName = executableName ?? (info["CFBundleExecutable"] as? String) else {
            throw CoreError(message: "Brak CFBundleExecutable w Info.plist aplikacji.")
        }
        let exeURL = appURL.appendingPathComponent(exeName)
        guard isMachODylib(at: exeURL) else {
            throw CoreError(message: "Plik .app nie został jeszcze przekonwertowany i podpisany. Otwórz go z poziomu Moje aplikacje w ArivaStore.")
        }
        GuestBundleProxy.install(bundle: bundle)
        let exePath = exeURL.resolvingSymlinksInPath().path
        guard dlopen(exePath, RTLD_NOW | RTLD_GLOBAL) != nil else {
            let reason = dlerror().map { String(cString: $0) } ?? "nieznany błąd dlopen"
            throw CoreError(message: "Błąd ładowania .app (wymagany podpis certyfikatem): \(reason)")
        }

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

/// Awaryjny widok lekki, jeśli aplikacja została wywołana przez URL scheme bez uprzedniego `PendingColdBoot`.
struct GuestBootstrapView: View {
    let request: GuestLaunchRequest
    @State private var statusText: String?

    var body: some View {
        Group {
            if let statusText {
                VStack(spacing: 12) {
                    Text(statusText)
                        .font(.footnote.monospaced())
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(.systemBackground))
            } else {
                Color(.systemBackground).ignoresSafeArea()
            }
        }
        .task { await bootFallback() }
    }

    @MainActor
    private func bootFallback() async {
        statusText = "Uruchamianie \(request.appName)..."
        guard let data = try? Data(contentsOf: Paths.installed),
              let apps = try? JSONDecoder().decode([InstalledApp].self, from: data),
              let app = apps.first(where: {
                  $0.target == .ariva &&
                  ($0.name.caseInsensitiveCompare(request.appName) == .orderedSame ||
                   $0.bundleID.caseInsensitiveCompare(request.appName) == .orderedSame)
              }),
              let appURL = GuestBinaryLoader.resolveAppURL(for: app) else {
            statusText = "Nie znaleziono aplikacji \(request.appName) w Ariva."
            return
        }

        do {
            try GuestBinaryLoader.launchInsideExistingScene(appURL: appURL, executableName: app.executableName)
            statusText = nil
        } catch {
            statusText = error.localizedDescription
        }
    }
}
