import BackgroundTasks
import UIKit

/// Codzienne odświeżanie podpisów w tle (BGTaskScheduler). iOS sam wybiera moment po wskazanej porze,
/// więc nie jest to dokładnie 10:00; zwykle dzieje się to w nocy lub gdy telefon leży na ładowarce.
enum ArivaBackground {
    private static let processingID = "com.kdt.livecontainer.bgtask.arivarefresh"
    private static let appRefreshID = "com.kdt.livecontainer.bgtask.arivarefresh.app"
    static let enabledKey = "arivaBackgroundRefresh"
    static let statusKey = "arivaBackgroundStatus"

    static var enabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    /// Wywoływane przy starcie aplikacji (przed zakończeniem uruchamiania).
    static func register() {
        for id in [processingID, appRefreshID] {
            BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: nil) { task in
                handle(task)
            }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                               object: nil, queue: .main) { _ in schedule() }
        schedule()
    }

    /// Następna godzina 10:00 czasu lokalnego.
    private static func nextRun() -> Date {
        Calendar.current.nextDate(after: Date(), matching: DateComponents(hour: 10, minute: 0),
                                  matchingPolicy: .nextTime) ?? Date().addingTimeInterval(86_400)
    }

    static func schedule() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: processingID)
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: appRefreshID)
        guard enabled else { return }
        let date = nextRun()
        let processing = BGProcessingTaskRequest(identifier: processingID)
        processing.requiresNetworkConnectivity = true
        processing.requiresExternalPower = false
        processing.earliestBeginDate = date
        let refresh = BGAppRefreshTaskRequest(identifier: appRefreshID)
        refresh.earliestBeginDate = date
        try? BGTaskScheduler.shared.submit(processing)
        try? BGTaskScheduler.shared.submit(refresh)
    }

    private static func setStatus(_ text: String) {
        UserDefaults.standard.set("\(Date().formatted(date: .abbreviated, time: .shortened)): \(text)", forKey: statusKey)
    }

    private static func handle(_ task: BGTask) {
        schedule()
        var finished = false
        let finish: (Bool) -> Void = { success in
            guard !finished else { return }
            finished = true
            task.setTaskCompleted(success: success)
        }
        let work = Task { @MainActor in
            do {
                let count = try await ArivaModel().refreshAllNow()
                setStatus(arivaTr("odświeżono aplikacje: \(count)", "refreshed apps: \(count)"))
                finish(true)
            } catch {
                setStatus(arivaTr("błąd: \(error.localizedDescription)", "error: \(error.localizedDescription)"))
                finish(false)
            }
        }
        task.expirationHandler = {
            work.cancel()
            setStatus(arivaTr("przerwane przez system (za mało czasu)", "interrupted by system (out of time)"))
            finish(false)
        }
    }
}
