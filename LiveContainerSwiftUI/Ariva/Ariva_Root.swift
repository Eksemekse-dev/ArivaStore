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
        .background {
            Color.clear.sheet(item: $model.pending) { item in
                ArivaOptionsView(item: item, memoryLimit: model.increasedMemoryLimit)
            }
        }
    }
}
