import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Obsługa pliku tunelu WireGuard (.conf): wbudowanego w IPA lub zaimportowanego przez użytkownika.
enum ArivaWireGuard {
    static let bundledFileName = "ArivaStore.conf"
    static let appStoreURL = URL(string: "https://apps.apple.com/app/wireguard/id1441195209")!
    static let appURL = URL(string: "wireguard://")!

    static var customURL: URL {
        ArivaPaths.root.appendingPathComponent(bundledFileName)
    }

    static var bundledURL: URL? {
        if let direct = Bundle.main.url(forResource: "ArivaStore", withExtension: "conf") {
            return direct
        }
        let entries = try? FileManager.default.contentsOfDirectory(
            at: Bundle.main.bundleURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        return entries?.first(where: { $0.pathExtension.lowercased() == "conf" })
    }

    static var hasCustomConfig: Bool {
        FileManager.default.fileExists(atPath: customURL.path)
    }

    static var isBundled: Bool {
        bundledURL != nil
    }

    static var activeConfigURL: URL? {
        if hasCustomConfig { return customURL }
        return bundledURL
    }

    static func isValidConfig(_ data: Data) -> Bool {
        guard !data.isEmpty, data.count <= 256_000,
              let text = String(data: data, encoding: .utf8) else {
            return false
        }
        let lower = text.lowercased()
        return lower.contains("[interface]") && lower.contains("[peer]")
    }

    static func importConfig(from url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        guard isValidConfig(data) else {
            throw NSError(
                domain: "ArivaWireGuard",
                code: 1,
                userInfo: [
                    NSLocalizedDescriptionKey: arivaTr(
                        "To nie wygląda na poprawny plik tunelu WireGuard (brak sekcji [Interface] lub [Peer]).",
                        "This does not look like a valid WireGuard tunnel file (missing [Interface] or [Peer])."
                    )
                ]
            )
        }
        try data.write(to: customURL, options: [.atomic, .completeFileProtection])
    }

    static func clearCustomConfig() {
        try? FileManager.default.removeItem(at: customURL)
    }

    static func exportURL(from source: URL) throws -> URL {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("ArivaStore-WireGuard", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = source.pathExtension.lowercased() == "conf" ? source.lastPathComponent : bundledFileName
        let destination = dir.appendingPathComponent(name)
        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        try fm.copyItem(at: source, to: destination)
        return destination
    }

    @MainActor
    static func presentShare(for source: URL) throws {
        let sharedFile = try exportURL(from: source)
        guard let presenter = topViewController() else {
            throw NSError(
                domain: "ArivaWireGuard",
                code: 2,
                userInfo: [
                    NSLocalizedDescriptionKey: arivaTr(
                        "Nie udało się otworzyć arkusza udostępniania.",
                        "Could not open the share sheet."
                    )
                ]
            )
        }
        let activity = UIActivityViewController(activityItems: [sharedFile], applicationActivities: nil)
        if let popover = activity.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(
                x: presenter.view.bounds.midX,
                y: presenter.view.bounds.midY,
                width: 1,
                height: 1
            )
            popover.permittedArrowDirections = []
        }
        presenter.present(activity, animated: true)
    }

    @MainActor
    static func openWireGuardApp() {
        if UIApplication.shared.canOpenURL(appURL) {
            UIApplication.shared.open(appURL)
        } else {
            UIApplication.shared.open(appStoreURL)
        }
    }

    @MainActor
    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        let root = scene?.windows.first(where: { $0.isKeyWindow })?.rootViewController
            ?? scene?.windows.first?.rootViewController
        var current = root
        while let currentVC = current {
            if let presented = currentVC.presentedViewController {
                current = presented
            } else if let nav = currentVC as? UINavigationController, let visible = nav.visibleViewController {
                current = visible
            } else if let tab = currentVC as? UITabBarController, let selected = tab.selectedViewController {
                current = selected
            } else {
                return currentVC
            }
        }
        return nil
    }
}

/// Panel WireGuard: udostępnienie pliku .conf do aplikacji WireGuard, import własnego pliku i szybkie otwarcie aplikacji.
@available(iOS 16.0, *)
struct ArivaWireGuardPanel: View {
    @EnvironmentObject var model: ArivaModel
    @State private var importing = false
    @State private var statusText: String?
    @State private var isError = false
    @State private var revision = 0

    private var allowedTypes: [UTType] {
        var types: [UTType] = []
        if let conf = UTType(filenameExtension: "conf") {
            types.append(conf)
        }
        types.append(contentsOf: [.plainText, .data])
        return types
    }

    var body: some View {
        let _ = revision
        let hasCustom = ArivaWireGuard.hasCustomConfig
        let isBundled = ArivaWireGuard.isBundled
        let activeURL = ArivaWireGuard.activeConfigURL

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(model.tr("Tunel WireGuard", "WireGuard tunnel")).foregroundColor(.arivaMuted)
                Spacer()
                Text(configStatusLabel(hasCustom: hasCustom, isBundled: isBundled))
                    .font(.system(size: 14, design: .monospaced))
                    .foregroundColor(activeURL == nil ? .orange : .green)
            }

            Button {
                connect(activeURL: activeURL)
            } label: {
                Label(model.tr("Połącz przez WireGuard", "Connect with WireGuard"), systemImage: "network")
            }
            .buttonStyle(ArivaPillStyle(filled: true, wide: true))

            HStack(spacing: 10) {
                Button(model.tr("Importuj .conf", "Import .conf")) {
                    importing = true
                }
                .buttonStyle(ArivaPillStyle(wide: true))

                Button(model.tr("Otwórz WireGuard", "Open WireGuard")) {
                    ArivaWireGuard.openWireGuardApp()
                }
                .buttonStyle(ArivaPillStyle(wide: true))
            }

            HStack(spacing: 12) {
                Link(destination: ArivaWireGuard.appStoreURL) {
                    Label(model.tr("Pobierz WireGuard", "Get WireGuard"), systemImage: "arrow.up.right.square")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(model.accentColor)
                }
                Spacer()
                if hasCustom {
                    Button(isBundled ? model.tr("Przywróć z IPA", "Reset to bundled")
                                     : model.tr("Usuń plik", "Remove file")) {
                        ArivaWireGuard.clearCustomConfig()
                        isError = false
                        statusText = isBundled
                            ? model.tr("Przywrócono plik wbudowany w IPA.", "Restored the bundled tunnel file.")
                            : model.tr("Usunięto własny plik tunelu.", "Removed custom tunnel file.")
                        revision += 1
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.red)
                }
            }

            if let statusText {
                Text(statusText)
                    .font(.system(size: 12))
                    .foregroundColor(isError ? .red : .arivaMuted)
            } else {
                Text(model.tr(
                    "iOS nie pozwala włączyć tunelu w tle z innej aplikacji. Przycisk powyżej udostępnia plik .conf — wybierz WireGuard, aby go zaimportować, a następnie włącz tunel.",
                    "iOS does not allow turning on a tunnel silently from another app. The button above shares the .conf file — choose WireGuard to import it, then turn the tunnel on."
                ))
                .font(.system(size: 12))
                .foregroundColor(.arivaMuted)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: allowedTypes) { result in
            switch result {
            case .success(let url):
                do {
                    try ArivaWireGuard.importConfig(from: url)
                    isError = false
                    statusText = model.tr(
                        "Plik zapisany. Kliknij „Połącz przez WireGuard”, aby wysłać go do aplikacji WireGuard.",
                        "File saved. Tap Connect with WireGuard to send it to the WireGuard app."
                    )
                    revision += 1
                } catch {
                    isError = true
                    statusText = error.localizedDescription
                }
            case .failure(let error):
                isError = true
                statusText = error.localizedDescription
            }
        }
    }

    private func configStatusLabel(hasCustom: Bool, isBundled: Bool) -> String {
        if hasCustom { return model.tr("Własny (.conf)", "Custom (.conf)") }
        if isBundled { return model.tr("Wbudowany w IPA", "Bundled in IPA") }
        return model.tr("Brak pliku", "Missing")
    }

    private func connect(activeURL: URL?) {
        guard let activeURL else {
            isError = false
            statusText = model.tr(
                "Brak pliku .conf w paczce IPA. Zaimportuj swój plik tunelu z WireGuard.",
                "No .conf file is bundled in this IPA. Import your tunnel file from WireGuard."
            )
            importing = true
            return
        }
        do {
            try ArivaWireGuard.presentShare(for: activeURL)
            isError = false
            statusText = model.tr(
                "Wybierz WireGuard, aby zaimportować tunel, a potem włącz go w aplikacji WireGuard.",
                "Choose WireGuard to import the tunnel, then enable it in the WireGuard app."
            )
        } catch {
            isError = true
            statusText = error.localizedDescription
        }
    }
}
