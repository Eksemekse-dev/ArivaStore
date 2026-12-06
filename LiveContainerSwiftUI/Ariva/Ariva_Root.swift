import SwiftUI

/// Zakładka „Ariva” w aplikacji: sklep ze źródeł AltStore, sideload na iPhone'a i logowanie Apple ID.
/// Instalacja „w LiveContainer” przekazuje plik IPA silnikowi LiveContainer z zakładki „Aplikacje”.
@available(iOS 16.0, *)
struct ArivaTabView: View {
    @EnvironmentObject var sharedModel: SharedModel
    @StateObject private var model = ArivaModel()

    var body: some View {
        ArivaRootContent()
            .environmentObject(model)
            .onAppear {
                model.handoffToLiveContainer = { [weak sharedModel] url in
                    guard let sharedModel else { return }
                    sharedModel.selectedTab = .apps
                    sharedModel.deepLink = url
                }
            }
    }
}

@available(iOS 16.0, *)
private struct ArivaRootContent: View {
    @EnvironmentObject var model: ArivaModel
    @State private var section = 0

    var body: some View {
        Group {
            switch section {
            case 0: ArivaStoreView()
            case 1: ArivaInstalledView()
            default: ArivaSettingsView()
            }
        }
        .safeAreaInset(edge: .bottom) {
            Picker("Sekcja", selection: $section) {
                Text("Sklep").tag(0)
                Text("Na iPhonie").tag(1)
                Text("Ustawienia").tag(2)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 6)
            .background(.bar)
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
            ArivaTwoFactorView(request: request)
        }
        .background {
            Color.clear.sheet(item: $model.certificateChoice) { request in
                ArivaCertificateView(request: request)
            }
        }
        .background {
            Color.clear.sheet(item: $model.targetChoice) { choice in
                ArivaTargetChoiceView(choice: choice)
            }
        }
        .background {
            Color.clear.sheet(item: $model.pending) { item in
                ArivaOptionsView(item: item, memoryLimit: model.increasedMemoryLimit)
            }
        }
        .task { await model.reload() }
    }
}
