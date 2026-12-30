import AVFoundation
import Darwin
import SwiftUI
import UIKit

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
        return UserDefaults.standard.bool(forKey: "arivaBuiltInJIT")
    }

    static func load() throws -> Run {
        guard #available(iOS 17.4, *) else {
            throw ArivaCoreError(message: arivaTr(
                "Wbudowany debugger wymaga iOS 17.4 lub nowszego.",
                "The built-in debugger requires iOS 17.4 or newer."
            ))
        }
        let path = (Bundle.main.privateFrameworksPath ?? "") + "/StikJIT.framework/StikJIT"
        guard let handle = dlopen(path, RTLD_NOW) else {
            let detail = dlerror().map { String(cString: $0) } ?? arivaTr("nieznany błąd", "unknown error")
            throw ArivaCoreError(message: arivaTr(
                "Nie można załadować debuggera: \(detail)",
                "Failed to load debugger: \(detail)"
            ))
        }
        guard let symbol = dlsym(handle, "ariva_jit_run") else {
            throw ArivaCoreError(message: arivaTr(
                "W debuggerze brakuje funkcji startowej.",
                "Debugger entry symbol is missing."
            ))
        }
        return unsafeBitCast(symbol, to: Run.self)
    }

    static func checkReady() throws {
        _ = try load()
        guard FileManager.default.fileExists(atPath: ArivaPaths.pairing.path) else {
            throw ArivaCoreError(message: arivaTr(
                "Brak pliku parowania. Zaimportuj go w zakładce Ustawienia.",
                "Missing pairing file. Import it in Settings first."
            ))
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
final class ArivaKeepAlive {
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

enum ArivaJITOverlayPhase: Equatable {
    case hidden
    case activating
    case active
    case failed(String)
}

/// Dedykowane okno nakładki, dzięki któremu animacja aktywacji JIT jest widoczna również nad trybem pełnoekranowym LiveProcess.
@MainActor
private final class ArivaJITOverlayPresenter {
    static let shared = ArivaJITOverlayPresenter()
    private var window: UIWindow?

    func show() {
        if let existing = window {
            existing.isHidden = false
            UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
                existing.alpha = 1
            }
            return
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else {
            return
        }
        let host = UIHostingController(rootView: ArivaJITOverlayView(sessions: ArivaJITSessions.shared))
        host.view.backgroundColor = .clear
        let overlayWindow = UIWindow(windowScene: scene)
        overlayWindow.windowLevel = .alert - 1
        overlayWindow.backgroundColor = .clear
        overlayWindow.rootViewController = host
        overlayWindow.alpha = 0
        overlayWindow.isHidden = false
        window = overlayWindow
        UIView.animate(withDuration: 0.24, delay: 0, options: [.curveEaseOut]) {
            overlayWindow.alpha = 1
        }
    }

    func hide() {
        guard let overlayWindow = window else { return }
        window = nil
        UIView.animate(withDuration: 0.30, delay: 0, options: [.curveEaseIn], animations: {
            overlayWindow.alpha = 0
        }, completion: { _ in
            overlayWindow.isHidden = true
            overlayWindow.rootViewController = nil
        })
    }
}

private struct ArivaJITOverlayView: View {
    @ObservedObject var sessions: ArivaJITSessions
    @State private var pulse = false

    private var accent: Color {
        let hex = UserDefaults.standard.string(forKey: "arivaAccentHex") ?? "#0A84FF"
        return Color(arivaHex: hex)
    }

    private var isActive: Bool {
        if case .active = sessions.overlayPhase { return true }
        return false
    }

    private var failedMessage: String? {
        if case .failed(let message) = sessions.overlayPhase { return message }
        return nil
    }

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .ignoresSafeArea()
            Color.black.opacity(0.42)
                .ignoresSafeArea()
            RadialGradient(
                colors: [
                    (isActive ? Color.green : (failedMessage != nil ? Color.red : accent)).opacity(0.28),
                    .clear
                ],
                center: .center,
                startRadius: 20,
                endRadius: 280
            )
            .ignoresSafeArea()

            card
                .padding(.horizontal, 28)
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.15).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }

    private var card: some View {
        let tint: Color = isActive ? .green : (failedMessage != nil ? .red : accent)
        let shape = RoundedRectangle(cornerRadius: 34, style: .continuous)
        return VStack(spacing: 18) {
            ZStack {
                Circle()
                    .stroke(tint.opacity(0.28), lineWidth: 2)
                    .frame(width: 108, height: 108)
                    .scaleEffect(isActive || failedMessage != nil ? 1.0 : (pulse ? 1.18 : 0.94))
                    .opacity(isActive || failedMessage != nil ? 0.2 : (pulse ? 0.15 : 0.75))

                Circle()
                    .fill(tint.opacity(0.18))
                    .frame(width: 86, height: 86)

                if let icon = sessions.overlayAppIcon {
                    Image(uiImage: icon)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 68, height: 68)
                        .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 17, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.24), lineWidth: 1)
                        }
                        .shadow(color: tint.opacity(0.35), radius: 14, y: 6)
                } else {
                    Image(systemName: isActive ? "checkmark" : (failedMessage != nil ? "exclamationmark.triangle.fill" : "bolt.fill"))
                        .font(.system(size: 32, weight: .bold))
                        .foregroundColor(.white)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if sessions.overlayAppIcon != nil {
                    ZStack {
                        Circle()
                            .fill(tint)
                            .frame(width: 30, height: 30)
                        Image(systemName: isActive ? "checkmark" : (failedMessage != nil ? "xmark" : "bolt.fill"))
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.white)
                    }
                    .overlay { Circle().strokeBorder(Color.white.opacity(0.85), lineWidth: 2) }
                    .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
                    .offset(x: -6, y: -6)
                }
            }

            VStack(spacing: 6) {
                Text(titleText)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)

                if !sessions.overlayAppName.isEmpty {
                    Text(sessions.overlayAppName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.white.opacity(0.88))
                        .lineLimit(1)
                }

                Text(subtitleText)
                    .font(.system(size: 13))
                    .foregroundColor(.white.opacity(0.72))
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .padding(.top, 2)
            }

            if failedMessage == nil && !isActive {
                ProgressView()
                    .progressViewStyle(.circular)
                    .tint(.white)
                    .scaleEffect(1.05)
                    .padding(.top, 2)
            }

            if failedMessage != nil {
                VStack(spacing: 10) {
                    Button {
                        UIPasteboard.general.string = ArivaLaunchLog.text
                    } label: {
                        Label(arivaTr("Kopiuj pełny log", "Copy full log"), systemImage: "doc.on.doc")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.white.opacity(0.95))
                            .frame(maxWidth: .infinity, minHeight: 42)
                            .background(Color.white.opacity(0.16), in: Capsule())
                            .overlay { Capsule().strokeBorder(Color.white.opacity(0.24), lineWidth: 1) }
                    }
                    Button {
                        sessions.dismissOverlay()
                    } label: {
                        Text(arivaTr("Zamknij", "Close"))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(tint.opacity(0.9), in: Capsule())
                    }
                }
                .padding(.top, 4)
            } else if !isActive {
                Button {
                    sessions.dismissOverlay()
                } label: {
                    Text(arivaTr("Przejdź do aplikacji", "Continue to app"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white.opacity(0.9))
                        .padding(.horizontal, 20)
                        .frame(minHeight: 40)
                        .background(Color.white.opacity(0.14), in: Capsule())
                        .overlay { Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 1) }
                }
                .padding(.top, 4)
            }
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 28)
        .frame(maxWidth: 340)
        .background {
            ZStack {
                shape.fill(.ultraThinMaterial)
                shape.fill(Color(red: 0.08, green: 0.10, blue: 0.16).opacity(0.72))
            }
            .shadow(color: .black.opacity(0.45), radius: 28, y: 14)
        }
        .overlay {
            shape.strokeBorder(Color.white.opacity(0.20), lineWidth: 1)
        }
    }

    private var titleText: String {
        if isActive {
            return arivaTr("JIT aktywowany!", "JIT activated!")
        }
        if failedMessage != nil {
            return arivaTr("Nie udało się aktywować JIT", "Failed to activate JIT")
        }
        return arivaTr("Aktywuję JIT…", "Activating JIT…")
    }

    private var subtitleText: String {
        if isActive {
            return arivaTr("Przechodzenie do aplikacji…", "Opening app…")
        }
        if let failedMessage {
            return failedMessage
        }
        return sessions.overlayStatus
    }
}

/// Sesje debuggera. Sesja ze skryptem trwa tak długo, jak skrypt trzyma debugger.
@MainActor
final class ArivaJITSessions: ObservableObject {
    static let shared = ArivaJITSessions()
    @Published private(set) var log: [String] = []
    @Published private(set) var active = 0
    @Published private(set) var overlayPhase: ArivaJITOverlayPhase = .hidden
    @Published private(set) var overlayAppName = ""
    @Published private(set) var overlayAppIcon: UIImage?
    @Published private(set) var overlayStatus = ""

    private let keepAlive = ArivaKeepAlive()
    private var overlayGeneration = 0

    private func append(_ line: String) {
        log.append(line)
        if log.count > 300 { log.removeFirst(log.count - 300) }
        ArivaLaunchLog.add("[JIT] \(line)")
        handleOverlayLog(line)
    }

    private func beginOverlay(name: String, icon: UIImage?) {
        overlayGeneration += 1
        let gen = overlayGeneration
        overlayAppName = name
        overlayAppIcon = icon
        overlayStatus = arivaTr("Łączenie z debugerem…", "Connecting to debugger…")
        overlayPhase = .activating
        ArivaJITOverlayPresenter.shared.show()

        // Safety fallback so a quiet custom script never keeps the overlay over the app indefinitely.
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard let self, self.overlayGeneration == gen, case .activating = self.overlayPhase else { return }
            self.dismissOverlay()
        }
    }

    private func markOverlayActive(delayNanoseconds: UInt64 = 850_000_000) {
        guard case .activating = overlayPhase else { return }
        overlayGeneration += 1
        let gen = overlayGeneration
        withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
            overlayPhase = .active
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNanoseconds)
            guard let self, self.overlayGeneration == gen else { return }
            self.dismissOverlay()
        }
    }

    private func failOverlay(_ message: String) {
        overlayGeneration += 1
        withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
            overlayPhase = .failed(message)
        }
        ArivaJITOverlayPresenter.shared.show()
    }

    func dismissOverlay() {
        overlayGeneration += 1
        overlayPhase = .hidden
        ArivaJITOverlayPresenter.shared.hide()
    }

    private func handleOverlayLog(_ line: String) {
        guard case .activating = overlayPhase else { return }
        let lower = line.lowercased()
        let isError = lower.contains("error") || lower.contains("failed") || lower.contains("błąd")
        if !isError {
            if lower.contains("ddi") || lower.contains("mount") {
                overlayStatus = arivaTr("Przygotowywanie obrazu DDI…", "Preparing DDI image…")
            } else if lower.contains("connect") || lower.contains("tunnel") || lower.contains("pairing") {
                overlayStatus = arivaTr("Łączenie z urządzeniem…", "Connecting to device…")
            } else if lower.contains("script") || lower.contains("running") || lower.contains("evaluating") {
                overlayStatus = arivaTr("Uruchamianie skryptu JIT…", "Running JIT script…")
            }
            let completionMarkers = [
                "jit enabled",
                "jit active",
                "jit is active",
                "enabled jit",
                "successfully",
                "complete",
                "finished",
                "detach",
                "resumed",
                "ready",
            ]
            if completionMarkers.contains(where: { lower.contains($0) }) {
                markOverlayActive()
            } else if lower.contains("attached") {
                overlayStatus = arivaTr("Połączono z procesem, włączam JIT…", "Attached to process, enabling JIT…")
                markOverlayActive(delayNanoseconds: 1_100_000_000)
            }
        }
    }

    /// `target`: `pid`, `bundleID` albo nic (samo przygotowanie urządzenia).
    func start(
        _ title: String,
        target: [String: Any],
        script: ArivaJITScript = .selected,
        appName: String? = nil,
        appIcon: UIImage? = nil,
        showOverlay: Bool = true
    ) {
        let shouldShowOverlay = showOverlay && !target.isEmpty
        let displayName = appName ?? title.replacingOccurrences(of: "JIT: ", with: "")
        let run: ArivaJITEngine.Run
        let request: String
        do {
            try ArivaJITEngine.checkReady()
            run = try ArivaJITEngine.load()
            request = try ArivaJITEngine.request(target.merging(script.fields) { old, _ in old })
        } catch {
            append("\(title): \(error.localizedDescription)")
            if shouldShowOverlay {
                overlayAppName = displayName
                overlayAppIcon = appIcon
                failOverlay(error.localizedDescription)
            }
            return
        }
        append("— \(title) —")
        if shouldShowOverlay {
            beginOverlay(name: displayName, icon: appIcon)
        }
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
                sessions.append(message.map { arivaTr("Błąd: \($0)", "Error: \($0)") } ?? arivaTr("\(title): gotowe.", "\(title): done."))
                if shouldShowOverlay {
                    if let message {
                        sessions.failOverlay(message)
                    } else {
                        sessions.markOverlayActive()
                    }
                }
                sessions.active -= 1
                if sessions.active == 0 { sessions.keepAlive.stop() }
                background.end()
            }
        }
    }
}
