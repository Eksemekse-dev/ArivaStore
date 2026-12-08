import SwiftUI
import os

/// Pomiary pamięci procesu i test „ile RAM-u dostaje aplikacja przed zabiciem”.
enum ArivaMemory {
    private static let resultFile = ArivaPaths.root.appendingPathComponent("ramtest.txt")

    static var deviceMB: Int { Int(ProcessInfo.processInfo.physicalMemory / 1_048_576) }

    /// Pamięć zaliczana do limitu procesu (to samo, co liczy iOS przy zabijaniu aplikacji).
    static var footprintMB: Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : 0
    }

    /// Ile jeszcze może zająć ten proces, zanim iOS go zabije.
    static var availableMB: Int { Int(os_proc_available_memory() / 1_048_576) }

    /// Przybliżony limit procesu (zużycie plus to, co zostało).
    static var limitMB: Int { footprintMB + availableMB }

    /// Alokuje pamięć kawałkami, aż system zabije aplikację. Postęp trafia do pliku, bo po zabiciu
    /// procesu nic innego nie zostaje; wynik pokazuje się po ponownym otwarciu aplikacji.
    static func startTest() {
        try? FileManager.default.createDirectory(at: ArivaPaths.root, withIntermediateDirectories: true)
        let path = resultFile.path
        DispatchQueue.global(qos: .userInitiated).async {
            let fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
            guard fd >= 0 else { return }
            let chunk = 25 * 1_048_576
            var total = 0
            func record(_ text: String) {
                let data = Array(text.utf8)
                _ = pwrite(fd, data, data.count, 0)
            }
            record("crash 0")
            while true {
                guard let pointer = malloc(chunk) else {
                    record("failed \(total)")
                    break
                }
                // Losowe dane, żeby kompresja pamięci ich nie zmniejszyła.
                arc4random_buf(pointer, chunk)
                total += chunk / 1_048_576
                record("crash \(total)")
            }
            close(fd)
        }
    }

    /// Eksperyment: czy strony zmapowane z pliku (a nie zwykła pamięć) liczą się do limitu procesu.
    /// Mierzy zużycie po zapisie do mapowania, po msync oraz po odczycie czystego mapowania tylko do odczytu.
    static func fileBackedTest(megabytes: Int) -> String {
        let length = megabytes * 1_048_576
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ariva-mmap-test.bin")
        defer { try? FileManager.default.removeItem(at: url) }
        let fd = open(url.path, O_RDWR | O_CREAT | O_TRUNC, 0o644)
        guard fd >= 0 else { return "File test: cannot create file (errno \(errno))." }
        defer { close(fd) }
        guard ftruncate(fd, off_t(length)) == 0 else { return "File test: ftruncate failed (errno \(errno))." }
        let start = footprintMB
        guard let map = mmap(nil, length, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0), map != MAP_FAILED else {
            return "File test: mmap failed (errno \(errno))."
        }
        let mapped = footprintMB
        // Zapis losowych danych strona po stronie (brudne strony pliku).
        arc4random_buf(map, length)
        let dirty = footprintMB
        msync(map, length, MS_SYNC)
        let synced = footprintMB
        madvise(map, length, MADV_DONTNEED)
        let released = footprintMB
        munmap(map, length)

        // Czyste mapowanie tylko do odczytu: dotknięcie każdej strony.
        var readOnly = -1
        if let ro = mmap(nil, length, PROT_READ, MAP_SHARED, fd, 0), ro != MAP_FAILED {
            var sum: UInt8 = 0
            var offset = 0
            while offset < length {
                sum &+= ro.load(fromByteOffset: offset, as: UInt8.self)
                offset += 4096
            }
            readOnly = footprintMB + Int(sum & 0)
            munmap(ro, length)
        }
        return """
        File-backed test (\(megabytes) MB):
        Footprint before: \(start) MB; after mmap: \(mapped) MB.
        After writing: \(dirty) MB (\(dirty - start >= megabytes * 8 / 10 ? "counted" : "NOT counted")).
        After msync: \(synced) MB; after madvise DONTNEED: \(released) MB.
        Read-only touch: \(readOnly) MB (\(readOnly >= 0 && readOnly - start >= megabytes * 8 / 10 ? "counted" : "NOT counted")).
        Left to limit now: \(availableMB) MB.
        """
    }

    /// Wynik poprzedniego testu, jeśli był; kasuje plik.
    static func takeTestResult() -> String? {
        guard let text = try? String(contentsOf: resultFile, encoding: .utf8) else { return nil }
        try? FileManager.default.removeItem(at: resultFile)
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ")
        guard parts.count == 2 else { return nil }
        if parts[0] == "failed" {
            return "Test RAM: system odmówił pamięci po \(parts[1]) MB."
        }
        return "Test RAM (zabita przez brak pamięci): aplikacja zdążyła zająć \(parts[1]) MB."
    }
}

@available(iOS 16.0, *)
struct ArivaMemorySection: View {
    @State private var tick = 0
    @State private var confirm = false
    @State private var shareResult: String?
    @State private var sharing = false
    @State private var fileResult: String?
    @State private var fileTesting = false

    var body: some View {
        let _ = tick
        Section {
            LabeledContent("RAM telefonu", value: "\(ArivaMemory.deviceMB) MB")
            LabeledContent("Zużycie tego procesu", value: "\(ArivaMemory.footprintMB) MB")
            LabeledContent("Do limitu zostało", value: "\(ArivaMemory.availableMB) MB")
            LabeledContent("Limit tego procesu (około)", value: "\(ArivaMemory.limitMB) MB")
            Button("Odśwież pomiar") { tick += 1 }
            Button(sharing ? "Udostępnianie…" : "Udostępnij 1 GB aplikacji w oknie (eksperyment)") {
                sharing = true
                LCLivePlugIn.shareMemoryMB(1024) { text in
                    DispatchQueue.main.async { shareResult = text; sharing = false }
                }
            }
            .disabled(sharing)
            if let shareResult { Text(shareResult).font(.footnote) }
            Button(fileTesting ? "Testowanie…" : "Test pamięci z pliku (eksperyment)") {
                fileTesting = true
                DispatchQueue.global(qos: .userInitiated).async {
                    let text = ArivaMemory.fileBackedTest(megabytes: 1024)
                    DispatchQueue.main.async { fileResult = text; fileTesting = false }
                }
            }
            .disabled(fileTesting)
            if let fileResult { Text(fileResult).font(.footnote) }
            Button("Test RAM (zabije aplikację)", role: .destructive) { confirm = true }
        } header: {
            Text("Pamięć")
        } footer: {
            Text("Limit dotyczy jednego procesu; w trybie klasycznym aplikacje z LC działają w tym samym procesie co ArivaStore. Test zajmuje pamięć, aż iOS zabije aplikację, a wynik pokaże się po ponownym otwarciu.")
        }
        .alert("Uruchomić test RAM?", isPresented: $confirm) {
            Button("Anuluj", role: .cancel) {}
            Button("Uruchom", role: .destructive) { ArivaMemory.startTest() }
        } message: {
            Text("ArivaStore zostanie zabita przez system. Otwórz ją ponownie, żeby zobaczyć wynik.")
        }
    }
}
