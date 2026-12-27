import AVFoundation
import Darwin
import SwiftUI

/// Skrypt JIT: wbudowany, zaimportowany plik albo skrypt przypisany do aplikacji w LiveContainer.
enum ArivaJITScript {
    case named(String)
    case base64(String)

    static let bundled = ["universal.js", "legacy.js"]

    static var folder: URL {
        let url = ArivaPaths.root.appendingPathComponent("scripts", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static var imported: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.lowercased().hasSuffix(".js") && !bundled.contains($0) }
            .sorted()
    }

    /// Skrypt wybrany w zakładce JIT.
    static var selected: ArivaJITScript {
        .named(UserDefaults.standard.string(forKey: "arivaJITScript") ?? "universal.js")
    }

    var fields: [String: Any] {
        switch self {
        case .base64(let data): return ["scriptBase64": data]
        case .named("universal.js"): return ["script": "universal"]
        case .named("legacy.js"): return ["script": "legacy"]
        case .named(let name): return ["scriptPath": Self.folder.appendingPathComponent(name).path]
        }
    }
}

/// Wbudowany debugger: StikJIT ładowany dopiero w razie potrzeby (wymaga iOS 17.4).
/// Debugger działa w procesie ArivaStore, a cel to inny proces (LiveProcess albo osobna aplikacja).
enum ArivaJITEngine {
    typealias Log = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Void
    typealias Run = @convention(c) (UnsafePointer<CChar>, Log, UnsafeMutableRawPointer?) -> UnsafeMutablePointer<CChar>?

    /// Przełącznik w zakładce „Aplikacje LC”.
    static var launchWithBuiltIn: Bool {
        guard #available(iOS 17.4, *) else { return false }
        let defaults = UserDefaults.standard
        return defaults.object(forKey: "arivaBuiltInJIT") as? Bool ?? true
    }

    static func load() throws -> Run {
        guard #available(iOS 17.4, *) else {
            throw ArivaCoreError(message: "Wbudowany debugger wymaga iOS 17.4 lub nowszego.")
        }
        let path = (Bundle.main.privateFrameworksPath ?? "") + "/StikJIT.framework/StikJIT"
        guard let handle = dlopen(path, RTLD_NOW) else {
            let detail = dlerror().map { String(cString: $0) } ?? "nieznany błąd"
            throw ArivaCoreError(message: "Nie można załadować debuggera: \(detail)")
        }
        guard let symbol = dlsym(handle, "ariva_jit_run") else {
            throw ArivaCoreError(message: "W debuggerze brakuje funkcji startowej.")
        }
        return unsafeBitCast(symbol, to: Run.self)
    }

    static func checkReady() throws {
        _ = try load()
        guard FileManager.default.fileExists(atPath: ArivaPaths.pairing.path) else {
            throw ArivaCoreError(message: "Brak pliku parowania. Zaimportuj go w zakładce JIT.")
        }
    }

    static func request(_ target: [String: Any]) throws -> String {
        let defaults = UserDefaults.standard
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        var request: [String: Any] = [
            "pairing": ArivaPaths.pairing.path,
            "deviceIP": defaults.string(forKey: "deviceIP") ?? "10.7.0.1",
            "port": defaults.object(forKey: "rpPort") as? Int ?? 49152,
            "ddiDir": library.appendingPathComponent("StikJIT").path,
        ]
        request.merge(target) { _, new in new }
        return String(decoding: try JSONSerialization.data(withJSONObject: request), as: UTF8.self)
    }
}

/// Cicha pętla audio: bez niej iOS usypia ArivaStore, gdy na wierzch wejdzie debugowana aplikacja.
private final class ArivaKeepAlive {
    private var engine: AVAudioEngine?

    func start() {
        guard engine == nil else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, options: .mixWithOthers)
        try? session.setActive(true)

        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100) else { return }
        buffer.frameLength = 44_100
        if let samples = buffer.floatChannelData {
            memset(samples[0], 0, Int(buffer.frameLength) * MemoryLayout<Float>.size)
        }
        engine.connect(player, to: engine.mainMixerNode, format: format)
        guard (try? engine.start()) != nil else { return }
        player.scheduleBuffer(buffer, at: nil, options: .loops, completionHandler: nil)
        player.play()
        self.engine = engine
    }

    func stop() {
        engine?.stop()
        engine = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// Zadanie w tle trzeba zakończyć także po wygaśnięciu limitu, inaczej iOS ubije aplikację.
@MainActor
private final class ArivaBackgroundTask {
    private var identifier = UIBackgroundTaskIdentifier.invalid

    init() {
        identifier = UIApplication.shared.beginBackgroundTask { [weak self] in
            Task { @MainActor in self?.end() }
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}

private final class ArivaJITLogBox {
    let append: (String) -> Void
    init(_ append: @escaping (String) -> Void) { self.append = append }
}

/// Sesje debuggera. Sesja ze skryptem trwa tak długo, jak skrypt trzyma debugger.
@MainActor
final class ArivaJITSessions: ObservableObject {
    static let shared = ArivaJITSessions()

    @Published private(set) var log: [String] = []
    @Published private(set) var active = 0

    private let keepAlive = ArivaKeepAlive()

    private func append(_ line: String) {
        log.append(line)
        if log.count > 300 { log.removeFirst(log.count - 300) }
    }

    /// `target`: `pid`, `bundleID` albo nic (samo przygotowanie urządzenia).
    func start(_ title: String, target: [String: Any], script: ArivaJITScript = .selected) {
        let run: ArivaJITEngine.Run
        let request: String
        do {
            try ArivaJITEngine.checkReady()
            run = try ArivaJITEngine.load()
            request = try ArivaJITEngine.request(target.merging(script.fields) { old, _ in old })
        } catch {
            append("\(title): \(error.localizedDescription)")
            return
        }

        append("— \(title) —")
        active += 1
        keepAlive.start()
        let background = ArivaBackgroundTask()

        let box = ArivaJITLogBox { line in
            Task { @MainActor in ArivaJITSessions.shared.append(line) }
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let context = Unmanaged.passRetained(box)
            let failure = request.withCString { pointer in
                run(pointer, { context, line in
                    guard let context, let line else { return }
                    Unmanaged<ArivaJITLogBox>.fromOpaque(context).takeUnretainedValue().append(String(cString: line))
                }, context.toOpaque())
            }
            context.release()
            let message = failure.map { String(cString: $0) }
            free(failure)

            Task { @MainActor in
                let sessions = ArivaJITSessions.shared
                sessions.append(message.map { "Błąd: \($0)" } ?? "\(title): gotowe.")
                sessions.active -= 1
                if sessions.active == 0 { sessions.keepAlive.stop() }
                background.end()
            }
        }
    }
}
