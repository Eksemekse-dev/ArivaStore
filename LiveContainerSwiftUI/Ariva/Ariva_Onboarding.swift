import SwiftUI

/// Konfiguracja wstępna: pełny ekran przy pierwszym uruchomieniu.
@available(iOS 16.0, *)
struct ArivaOnboardingView: View {
    @EnvironmentObject var model: ArivaModel
    @AppStorage("arivaOnboardingDone") private var done = false
    @State private var password = ""
    @State private var vpnActive = false
    @State private var confirmWithoutVPN = false

    private let vpnStore = URL(string: "https://apps.apple.com/app/id6755608044")!

    var body: some View {
        ZStack {
            ArivaCanvas()
            ScrollView {
                VStack(spacing: 18) {
                    header
                    account
                    vpn
                    pairing
                    options
                    Button(model.tr("Zakończ konfigurację", "Finish setup")) {
                        Task {
                            await refreshVPN()
                            if vpnActive { finish() } else { confirmWithoutVPN = true }
                        }
                    }
                    .buttonStyle(ArivaPillStyle(filled: true, wide: true))
                    Button(model.tr("Pomiń na razie", "Skip for now")) { finish() }
                        .font(.system(size: 14)).foregroundColor(.arivaMuted)
                }
                .padding(16)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .task {
            // Sprawdzamy w pętli: użytkownik włącza VPN w innej aplikacji i wraca.
            while !Task.isCancelled {
                await refreshVPN()
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
        }
        .alert(model.tr("VPN jest wyłączony", "VPN is off"), isPresented: $confirmWithoutVPN) {
            Button(model.tr("Wróć", "Go back"), role: .cancel) {}
            Button(model.tr("Zakończ mimo to", "Finish anyway")) { finish() }
        } message: {
            Text(model.tr("Bez tunelu WireGuard / LocalDevVPN instalacja i JIT nie będą działać.",
                          "Without a WireGuard / LocalDevVPN tunnel, installing and JIT will not work."))
        }
    }

    @MainActor private func refreshVPN() async {
        vpnActive = await arivaVPNActive(deviceIP: model.deviceIP)
    }

    private func finish() {
        ArivaPairing.shared.cancel()
        done = true
    }

    private var logo: UIImage? {
        let icons = Bundle.main.infoDictionary?["CFBundleIcons"] as? [String: Any]
        let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
        let name = (primary?["CFBundleIconFiles"] as? [String])?.last
        return name.flatMap { UIImage(named: $0) }
            ?? UIImage(named: "AppIcon60x60")
            ?? UIImage(named: "DefaultIcon")
    }

    private var header: some View {
        VStack(spacing: 10) {
            if let logo {
                Image(uiImage: logo)
                    .resizable()
                    .frame(width: 96, height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .shadow(color: model.accentColor.opacity(0.25), radius: 14, y: 6)
            }
            Text("ArivaStore").font(.system(size: 34, weight: .bold)).foregroundColor(.arivaInk)
            Text(model.tr("Konfiguracja wstępna", "Initial setup")).font(.system(size: 16)).foregroundColor(.arivaMuted)
            ArivaSegments(options: [(value: "en", title: "English", icon: nil), (value: "pl", title: "Polski", icon: nil)],
                          selection: Binding(get: { model.language }, set: { model.language = $0 }))
        }
        .padding(.top, 20)
    }

    private var account: some View {
        VStack(alignment: .leading, spacing: 14) {
            ArivaCardTitle(title: model.tr("1. Konto Apple ID", "1. Apple ID account"),
                           subtitle: model.tr("Do podpisywania aplikacji. Najbezpieczniej użyć osobnego Apple ID.",
                                              "Used to sign apps. A separate Apple ID is safest."))
            if let team = model.teamID {
                Label(model.tr("Zalogowano, zespół ", "Signed in, team ") + team, systemImage: "checkmark.circle.fill")
                    .font(.system(size: 14)).foregroundColor(.green)
            } else {
                TextField(model.tr("Apple ID (e-mail)", "Apple ID (email)"), text: model.$email)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .arivaField()
                SecureField(model.tr("Hasło", "Password"), text: $password).arivaField()
                Button(model.tr("Zaloguj", "Sign in")) { model.login(password: password); password = "" }
                    .buttonStyle(ArivaPillStyle(filled: true, wide: true))
                    .disabled(model.email.isEmpty || password.isEmpty || model.busy != nil)
            }
        }
        .arivaCard()
    }

    private var vpn: some View {
        VStack(alignment: .leading, spacing: 14) {
            ArivaCardTitle(title: model.tr("2. VPN (WireGuard / LocalDevVPN)", "2. VPN (WireGuard / LocalDevVPN)"))
            Label(vpnActive ? model.tr("VPN jest włączony", "VPN is on")
                            : model.tr("Nie wykryto VPN. Połącz przez WireGuard lub włącz LocalDevVPN.",
                                       "VPN not detected. Connect via WireGuard or turn on LocalDevVPN."),
                  systemImage: vpnActive ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 14)).foregroundColor(vpnActive ? .green : .orange)
            if !vpnActive {
                let found = arivaVPNAddresses()
                Text(model.tr("Adresy VPN: ", "VPN addresses: ") + (found.isEmpty ? model.tr("brak", "none") : found.joined(separator: ", ")))
                    .font(.system(size: 12, design: .monospaced)).foregroundColor(.arivaMuted)
            }
            ArivaWireGuardPanel()
            Divider()
            Link(destination: vpnStore) {
                Label(model.tr("Pobierz LocalDevVPN (alternatywa)", "Get LocalDevVPN (alternative)"), systemImage: "arrow.up.right.square")
            }
            .buttonStyle(ArivaPillStyle(wide: true))
        }
        .arivaCard()
    }

    private var pairing: some View {
        VStack(alignment: .leading, spacing: 14) {
            ArivaCardTitle(title: model.tr("3. Parowanie z iPhonem", "3. Pair with iPhone"))
            ArivaPairingPanel()
        }
        .arivaCard()
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 14) {
            ArivaCardTitle(title: model.tr("4. Ustawienia", "4. Settings"))
            Toggle(model.tr("Zwiększony limit pamięci", "Increased memory limit"), isOn: model.$increasedMemoryLimit)
            if #available(iOS 26.0, *) {
                Toggle(model.tr("Prawdziwe Liquid Glass", "Real Liquid Glass"), isOn: model.$liquidGlass)
            }
        }
        .font(.system(size: 15, weight: .medium))
        .arivaCard()
    }
}
