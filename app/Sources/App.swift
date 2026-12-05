import SwiftUI
import UIKit

@MainActor
final class LaunchCoordinator: ObservableObject {
    static let shared = LaunchCoordinator()
    @Published var guestRequest: GuestLaunchRequest?
    var bootError: String?

    private init() {
        guestRequest = GuestLaunchRequest.parse(from: CommandLine.arguments)
    }
}

final class ArivaAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        willFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        if let url = launchOptions?[.url] as? URL,
           let req = GuestLaunchRequest.parse(from: url) {
            MainActor.assumeIsolated {
                LaunchCoordinator.shared.guestRequest = req
            }
        }
        return true
    }

    func application(
        _ app: UIApplication,
        open url: URL,
        options: [UIApplication.OpenURLOptionsKey: Any] = [:]
    ) -> Bool {
        if let req = GuestLaunchRequest.parse(from: url) {
            Task { @MainActor in
                LaunchCoordinator.shared.guestRequest = req
            }
            return true
        }
        return false
    }
}

struct ArivaStoreApp: App {
    @UIApplicationDelegateAdaptor(ArivaAppDelegate.self) private var delegate
    @StateObject private var launchCoordinator = LaunchCoordinator.shared

    var body: some Scene {
        WindowGroup {
            Group {
                if let guest = launchCoordinator.guestRequest {
                    GuestBootstrapView(request: guest)
                } else {
                    StoreShellView()
                }
            }
            .onOpenURL { url in
                if let req = GuestLaunchRequest.parse(from: url) {
                    launchCoordinator.guestRequest = req
                }
            }
        }
    }
}

struct StoreShellView: View {
    @StateObject private var model = Model()
    var body: some View {
        RootView()
            .environmentObject(model)
            .onAppear {
                if let err = LaunchCoordinator.shared.bootError {
                    LaunchCoordinator.shared.bootError = nil
                    model.message = err
                }
            }
    }
}

struct RootView: View {
    @EnvironmentObject var model: Model
    var body: some View {
        TabView {
            StoreView().tabItem { Label("Sklep", systemImage: "bag") }
            InstalledView().tabItem { Label("Moje aplikacje", systemImage: "square.grid.2x2") }
            JITActivatorView().tabItem { Label("Aktywator JIT", systemImage: "bolt.fill") }
            SettingsView().tabItem { Label("Ustawienia", systemImage: "gearshape") }
        }
        .safeAreaInset(edge: .top) {
            if let busy = model.busy {
                VStack(alignment: .leading, spacing: 6) {
                    Text(busy).font(.subheadline.weight(.medium))
                    if let progress = model.progress {
                        ProgressView(value: progress)
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                }
                .padding()
                .background(.thinMaterial)
            }
        }
        .alert("ArivaStore", isPresented: Binding(
            get: { model.message != nil },
            set: { if !$0 { model.message = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.message ?? "")
        }
        .sheet(item: $model.twoFactor) { request in
            TwoFactorView(request: request)
        }
        .background {
            Color.clear.sheet(item: $model.certificateChoice) { request in
                CertificateView(request: request)
            }
        }
        .background {
            Color.clear.sheet(item: $model.targetChoice) { choice in
                TargetChoiceView(
                    choice: choice,
                    defaultAutoJIT: model.autoJITDefault,
                    defaultScript: model.defaultJITScript
                )
            }
        }
        .background {
            Color.clear.sheet(item: $model.pending) { item in
                OptionsView(item: item, memoryLimit: model.increasedMemoryLimit)
            }
        }
        .task { await model.reload() }
    }
}
