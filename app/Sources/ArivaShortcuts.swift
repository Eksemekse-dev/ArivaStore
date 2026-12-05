import AppIntents
import Foundation

struct LaunchGuestAppIntent: AppIntent {
    static var title: LocalizedStringResource = "Uruchom aplikację w Ariva"
    static var description = IntentDescription("Uruchamia wybraną aplikację w lekkim trybie ArivaStore bez interfejsu sklepu.")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "Nazwa aplikacji")
    var appName: String

    @Parameter(title: "Aktywuj JIT", default: true)
    var enableJIT: Bool

    @Parameter(title: "Skrypt JIT", default: "universal.js")
    var scriptName: String

    @MainActor
    func perform() async throws -> some IntentResult {
        LaunchCoordinator.shared.guestRequest = GuestLaunchRequest(
            appName: appName,
            jit: enableJIT,
            scriptName: scriptName
        )
        return .result()
    }
}

struct ArivaShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: LaunchGuestAppIntent(),
            phrases: [
                "Uruchom aplikację w \(.applicationName)",
                "Otwórz w \(.applicationName)",
            ],
            shortTitle: "Uruchom w Ariva",
            systemImageName: "bolt.circle.fill"
        )
    }
}
