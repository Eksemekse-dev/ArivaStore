import Foundation

/// Aplikacje „wbudowane” w ArivaStore: leżą w `ArivaStore.app/LCBaked/` i są podpisane razem z nią
/// przy instalacji. Od iOS 26 system ładuje tylko biblioteki, które były w pakiecie od instalacji,
/// więc LiveContainer uruchamia takie aplikacje bez podpisywania w czasie działania.
enum ArivaBaked {
    static var directory: URL { Bundle.main.bundleURL.appendingPathComponent("LCBaked") }
    static var backup: URL { LCPath.docPath.appendingPathComponent("BakedBackup") }

    /// Nazwy katalogów `.app` wbudowanych w ArivaStore.
    static var names: [String] {
        let items = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return items.filter { $0.hasSuffix(".app") }.sorted()
    }

    /// Zwykłe (niewbudowane) aplikacje zainstalowane w LiveContainerze.
    static var installable: [String] {
        let fm = FileManager.default
        let items = (try? fm.contentsOfDirectory(atPath: LCPath.bundlePath.path)) ?? []
        return items.filter { name in
            name.hasSuffix(".app") && (try? fm.destinationOfSymbolicLink(atPath: LCPath.bundlePath.appendingPathComponent(name).path)) == nil
        }.sorted()
    }

    /// Dowiązuje wbudowane aplikacje do folderu aplikacji LiveContainera, żeby widział je jak zwykłe.
    /// Ścieżka pakietu zmienia się po każdej instalacji, więc robimy to przy każdym starcie.
    static func linkAll() {
        let fm = FileManager.default
        let current = Set(names)
        // Usuwamy dowiązania do wbudowanych aplikacji, których już nie ma.
        for name in (try? fm.contentsOfDirectory(atPath: LCPath.bundlePath.path)) ?? [] {
            let link = LCPath.bundlePath.appendingPathComponent(name)
            if let target = try? fm.destinationOfSymbolicLink(atPath: link.path),
               target.contains("/LCBaked/"), !current.contains(name) {
                try? fm.removeItem(at: link)
            }
        }
        for name in current {
            let source = directory.appendingPathComponent(name)
            let link = LCPath.bundlePath.appendingPathComponent(name)
            if let target = try? fm.destinationOfSymbolicLink(atPath: link.path) {
                if target == source.path { continue }
                try? fm.removeItem(at: link)
            } else if fm.fileExists(atPath: link.path) {
                // Zwykła kopia ma te same dane (LCAppInfo.plist z identyfikatorem kontenera). Odkładamy ją na bok.
                try? fm.createDirectory(at: backup, withIntermediateDirectories: true)
                let saved = backup.appendingPathComponent(name)
                try? fm.removeItem(at: saved)
                try? fm.moveItem(at: link, to: saved)
            }
            try? fm.createSymbolicLink(at: link, withDestinationURL: source)
        }
    }

    /// Upewnia się, że plik wykonywalny aplikacji jest już przerobiony na bibliotekę (łatka LC),
    /// bo po wbudowaniu pakiet jest tylko do odczytu. Wynik podpisywania pomijamy: i tak podpisze ją ArivaStore.
    static func prepare(_ name: String) async {
        let path = LCPath.bundlePath.appendingPathComponent(name).path
        guard let info = LCAppInfo(bundlePath: path) else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            info.patchExecAndSignIfNeed(completionHandler: { _, _ in
                continuation.resume()
            }, progressHandler: { _ in }, forceSign: false)
        }
    }
}
