import SwiftUI

/// Postęp i okna ArivaStore, wspólne dla wszystkich zakładek.
@available(iOS 16.0, *)
struct ArivaOverlays: ViewModifier {
    @EnvironmentObject var model: ArivaModel

    func body(content: Content) -> some View {
        content
        .overlay(alignment: .top) {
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
        // Osobne tła, żeby nie kolidować z oknami LiveContainera.
        .background {
            Color.clear.alert("ArivaStore", isPresented: Binding(
                get: { model.message != nil },
                set: { if !$0 { model.message = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.message ?? "")
            }
        }
        .modifier(ArivaSheetsA())
        .modifier(ArivaSheetsB())
        .onAppear {
            if let result = ArivaMemory.takeTestResult() { model.message = result }
        }
    }
}

@available(iOS 16.0, *)
struct ArivaP12ExportView: View {
    let export: ArivaP12Export
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ShareLink(item: export.url) {
                        Label("Zapisz / udostępnij ArivaStore.p12", systemImage: "square.and.arrow.up")
                    }
                } footer: {
                    Text("Plik jest ważny, dopóki certyfikat nie wygaśnie lub nie zostanie unieważniony. Nie udostępniaj go nikomu: pozwala podpisywać aplikacje Twoim kontem.")
                }
                Section {
                    Text(export.password).font(.body.monospaced()).textSelection(.enabled)
                    Button("Kopiuj hasło") { UIPasteboard.general.string = export.password }
                } header: {
                    Text("Hasło do pliku")
                }
            }
            .navigationTitle("Podpis .p12")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Gotowe") { dismiss() } }
            }
        }
    }
}

@available(iOS 16.0, *)
private struct ArivaSheetsA: ViewModifier {
    @EnvironmentObject var model: ArivaModel
    func body(content: Content) -> some View {
        content
        .background {
            Color.clear.sheet(item: $model.twoFactor) { request in
                ArivaTwoFactorView(request: request)
            }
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
    }
}

@available(iOS 16.0, *)
private struct ArivaSheetsB: ViewModifier {
    @EnvironmentObject var model: ArivaModel
    func body(content: Content) -> some View {
        content
        .background {
            Color.clear.sheet(item: $model.exportedP12) { export in
                ArivaP12ExportView(export: export)
            }
        }
        .background {
            Color.clear.sheet(item: $model.pending) { item in
                ArivaOptionsView(item: item, memoryLimit: model.increasedMemoryLimit)
            }
        }
    }
}
