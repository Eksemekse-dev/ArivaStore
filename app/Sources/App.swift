import SwiftUI

@main
struct ArivaStoreApp: App {
    @StateObject private var model = Model()
    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(model)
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
        .background {
            Color.clear.sheet(item: $model.activeArivaApp) { app in
                ArivaRunnerView(app: app)
            }
        }
        .task { await model.reload() }
    }
}
