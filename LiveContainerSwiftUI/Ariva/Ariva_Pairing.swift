import Darwin
import Network
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

/// Adresy IPv4 interfejsów VPN (utun).
func arivaVPNAddresses() -> [String] {
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0 else { return [] }
    defer { freeifaddrs(list) }
    var result: [String] = []
    var cursor = list
    while let entry = cursor?.pointee {
        cursor = entry.ifa_next
        guard let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
              String(cString: entry.ifa_name).hasPrefix("utun") else { continue }
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count),
                       nil, 0, NI_NUMERICHOST) == 0 {
            result.append(String(cString: host))
        }
    }
    return result
}

/// Czy przez tunel odpowiada sam iPhone (port lockdownd). Działa niezależnie od adresów LocalDevVPN.
private func arivaDeviceReachable(_ deviceIP: String) async -> Bool {
    await withCheckedContinuation { continuation in
        let queue = DispatchQueue(label: "ariva.vpn.probe")
        let connection = NWConnection(host: NWEndpoint.Host(deviceIP), port: 62078, using: .tcp)
        var finished = false
        func finish(_ value: Bool) {
            guard !finished else { return }
            finished = true
            connection.cancel()
            continuation.resume(returning: value)
        }
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready: finish(true)
            case .failed: finish(false)
            default: break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 1) { finish(false) }
    }
}

/// LocalDevVPN jest włączony, gdy tunel ma adres z sieci urządzenia albo 10.x, lub iPhone przez niego odpowiada.
func arivaVPNActive(deviceIP: String) async -> Bool {
    let ip = String(deviceIP.split(separator: "/").first ?? "").trimmingCharacters(in: .whitespaces)
    let prefix = ip.split(separator: ".").prefix(3).joined(separator: ".") + "."
    if arivaVPNAddresses().contains(where: { $0.hasPrefix(prefix) || $0.hasPrefix("10.") }) { return true }
    return await arivaDeviceReachable(ip)
}

/// Ogłasza „komputer do sparowania” przez Bonjour i przekazuje połączenia do rdzenia na 127.0.0.1.
private final class ArivaPairRelay {
    private let queue = DispatchQueue(label: "ariva.pair.relay")
    private var listener: NWListener?
    private var connections: [NWConnection] = []

    func publish(service: String, txt: [String: String], port: UInt16, fail: @escaping (String) -> Void) {
        do {
            var record = NWTXTRecord()
            for (key, value) in txt { record[key] = value }
            let listener = try NWListener(using: .tcp)
            listener.service = NWListener.Service(name: service, type: "_remotepairing-pairable-host._tcp",
                                                  domain: nil, txtRecord: record)
            listener.stateUpdateHandler = { state in
                if case .failed(let error) = state { fail(error.localizedDescription) }
            }
            listener.newConnectionHandler = { [weak self] inbound in
                guard let self, let target = NWEndpoint.Port(rawValue: port) else { return }
                let outbound = NWConnection(host: "127.0.0.1", port: target, using: .tcp)
                self.connections += [inbound, outbound]
                inbound.start(queue: self.queue)
                outbound.start(queue: self.queue)
                self.pump(from: inbound, to: outbound)
                self.pump(from: outbound, to: inbound)
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            fail(error.localizedDescription)
        }
    }

    private func pump(from: NWConnection, to: NWConnection) {
        from.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, done, error in
            guard error == nil else { to.cancel(); return }
            to.send(content: data, contentContext: done ? .finalMessage : .defaultMessage,
                    isComplete: done, completion: .contentProcessed { failure in
                if failure == nil && !done { self?.pump(from: from, to: to) }
            })
        }
    }

    /// Po udanym parowaniu chwilę czekamy, żeby ostatnia wiadomość dotarła do telefonu.
    func stop(after delay: TimeInterval) {
        listener?.cancel()
        listener = nil
        let open = connections
        connections = []
        queue.asyncAfter(deadline: .now() + delay) { open.forEach { $0.cancel() } }
    }
}

@MainActor
final class ArivaPairing: ObservableObject {
    static let shared = ArivaPairing()

    enum Phase: Equatable {
        case idle, waiting, pin(String), done
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle

    private let relay = ArivaPairRelay()
    private let keepAlive = ArivaKeepAlive()
    private var background = UIBackgroundTaskIdentifier.invalid

    static var supported: Bool {
        ProcessInfo.processInfo.isOperatingSystemAtLeast(
            OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 0))
    }

    var isBusy: Bool {
        switch phase {
        case .waiting, .pin: return true
        default: return false
        }
    }

    func start(model: ArivaModel) {
        guard !isBusy else { return }
        phase = .waiting
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        // Użytkownik przechodzi do Ustawień, więc ArivaStore musi działać w tle.
        keepAlive.start()
        background = UIApplication.shared.beginBackgroundTask { [weak self] in
            Task { @MainActor in self?.endBackground() }
        }
        Task {
            do {
                try await ArivaCore.pairHost(["out_path": ArivaPaths.pairing.path, "name": "ArivaStore"]) { text in
                    Task { @MainActor in self.handle(text, model: model) }
                }
                model.hasPairing = true
                phase = .done
                finish(after: 8)
            } catch {
                if isBusy { phase = .failed(error.localizedDescription) }
                finish(after: 0)
            }
        }
    }

    func cancel() {
        phase = .idle
        ArivaCore.cancelPairing()
    }

    private func handle(_ text: String, model: ArivaModel) {
        guard isBusy, let data = text.data(using: .utf8),
              let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return
        }
        if event["type"] as? String == "ready",
           let service = event["service"] as? String,
           let port = (event["port"] as? NSNumber)?.uint16Value,
           let txt = event["txt"] as? [String: String] {
            relay.publish(service: service, txt: txt, port: port) { message in
                Task { @MainActor in
                    guard self.isBusy else { return }
                    self.phase = .failed(message)
                    ArivaCore.cancelPairing()
                }
            }
        } else if let pin = event["pin"] as? String {
            phase = .pin(pin)
            let content = UNMutableNotificationContent()
            content.title = model.tr("Kod parowania ArivaStore", "ArivaStore pairing code")
            content.body = pin
            content.sound = .default
            UNUserNotificationCenter.current().add(
                UNNotificationRequest(identifier: "ariva.pairing.pin", content: content, trigger: nil))
        }
    }

    private func finish(after delay: TimeInterval) {
        relay.stop(after: delay)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, !self.isBusy else { return }
            self.keepAlive.stop()
            self.endBackground()
        }
    }

    private func endBackground() {
        guard background != .invalid else { return }
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
    }
}

/// Plik parowania: utworzenie na tym iPhonie, import, udostępnienie i test.
@available(iOS 16.0, *)
struct ArivaPairingPanel: View {
    @EnvironmentObject var model: ArivaModel
    @ObservedObject private var pairing = ArivaPairing.shared
    @State private var importing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(model.tr("Plik parowania", "Pairing file")).foregroundColor(.arivaMuted)
                Spacer()
                Text(model.hasPairing ? model.tr("Wczytany", "Loaded") : model.tr("Brak", "Missing"))
                    .font(.system(size: 14, design: .monospaced))
            }
            if ArivaPairing.supported {
                steps
            } else {
                Text(model.tr("Parowanie na samym iPhonie wymaga iOS 27. Na starszym iOS utwórz plik na komputerze (np. idevice_pair) i zaimportuj go.",
                              "Pairing on the iPhone itself needs iOS 27. On older iOS, create the file on a computer (e.g. idevice_pair) and import it."))
                    .font(.system(size: 13)).foregroundColor(.arivaMuted)
            }
            HStack(spacing: 10) {
                Button(model.tr("Importuj", "Import")) { importing = true }
                    .buttonStyle(ArivaPillStyle(wide: true))
                Button(model.tr("Sprawdź", "Test")) { model.testDevice() }
                    .buttonStyle(ArivaPillStyle(wide: true))
                    .disabled(!model.hasPairing || model.busy != nil)
            }
            if model.hasPairing {
                ShareLink(item: ArivaPaths.pairing) {
                    Label(model.tr("Wyciągnij plik parowania", "Export pairing file"), systemImage: "square.and.arrow.up")
                }
                .buttonStyle(ArivaPillStyle(wide: true))
                Text(model.tr("Ten plik daje dostęp do Twojego iPhone'a. Nie wysyłaj go nikomu.",
                              "This file grants access to your iPhone. Do not send it to anyone."))
                    .font(.system(size: 12)).foregroundColor(.arivaMuted)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            if case .success(let url) = result { model.importPairing(from: url) }
        }
    }

    @ViewBuilder
    private var steps: some View {
        if case .pin(let pin) = pairing.phase {
            Text(pin)
                .font(.system(size: 40, weight: .bold, design: .monospaced))
                .frame(maxWidth: .infinity)
                .textSelection(.enabled)
        }
        if pairing.isBusy {
            Text(model.tr("1. Otwórz Ustawienia → Prywatność i ochrona → Tryb programisty.\n2. W „Inne urządzenia” wybierz parowanie z ArivaStore.\n3. Wpisz kod telefonu, a potem 6 cyfr stąd (przyjdą też w powiadomieniu).",
                          "1. Open Settings → Privacy & Security → Developer Mode.\n2. Under Other Devices, tap Pair with ArivaStore.\n3. Enter your passcode, then the 6 digits from here (also sent as a notification)."))
                .font(.system(size: 13)).foregroundColor(.arivaInk)
            Button(model.tr("Anuluj parowanie", "Cancel pairing")) { pairing.cancel() }
                .buttonStyle(ArivaPillStyle(wide: true))
        } else {
            Button(model.tr("Sparuj z tym iPhonem", "Pair with this iPhone")) { pairing.start(model: model) }
                .buttonStyle(ArivaPillStyle(filled: true, wide: true))
        }
        if case .failed(let message) = pairing.phase {
            Text(message).font(.system(size: 12)).foregroundColor(.red)
        }
        if pairing.phase == .done {
            Text(model.tr("Sparowano. Plik został zapisany.", "Paired. The file has been saved."))
                .font(.system(size: 13)).foregroundColor(.green)
        }
    }
}
