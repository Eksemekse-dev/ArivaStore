import AppIntents

/// Akcja dla aplikacji Skróty: otwiera ArivaStore i odświeża podpisy wszystkich zainstalowanych aplikacji.
/// Działa jak „Launch App”, więc widać ją w Skrótach pod nazwą aplikacji i można ją użyć w automatyzacji.
struct ArivaRefreshAllIntent: AppIntent {
    static let persistentIdentifier: String = "ArivaRefreshAllIntent"
    static var title: LocalizedStringResource { "Odśwież wszystkie apki" }
    static var description: IntentDescription {
        "Otwiera ArivaStore i odświeża podpisy wszystkich aplikacji zainstalowanych przez ArivaStore. Wymaga włączonego LocalDevVPN."
    }

    func perform() async throws -> some IntentResult {
        try await LaunchAppIntent().openURL(launchOptions: ["url": URL(string: "livecontainer://ariva-refresh")!])
        return .result()
    }
}
