import AppIntents

/// Akcja dla aplikacji Skróty: odświeża podpisy wszystkich aplikacji zainstalowanych przez ArivaStore.
/// Działa w tle, więc nadaje się do automatyzacji (np. codziennie o 10:00). Wymaga włączonego LocalDevVPN.
@available(iOS 16.0, *)
struct ArivaRefreshAllIntent: AppIntent {
    static var title: LocalizedStringResource = "Odśwież wszystkie apki"
    static var description = IntentDescription("Odświeża podpisy aplikacji zainstalowanych przez ArivaStore, w tle.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let count = try await ArivaModel().refreshAllNow()
        return .result(dialog: "Odświeżono aplikacje: \(count).")
    }
}

@available(iOS 16.0, *)
struct ArivaShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ArivaRefreshAllIntent(),
            phrases: ["Odśwież apki w \(.applicationName)", "Refresh all apps in \(.applicationName)"],
            shortTitle: "Odśwież wszystkie apki",
            systemImageName: "arrow.clockwise")
    }
}
