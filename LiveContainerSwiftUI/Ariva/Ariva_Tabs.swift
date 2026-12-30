import SwiftUI
import UniformTypeIdentifiers

// MARK: - Aktywator JIT

private struct ArivaScriptDraft: Identifiable {
    let id = UUID()
    var name: String
    var code: String
    let readOnly: Bool
    let isNew: Bool
}

private struct ArivaJITTarget: Identifiable {
    let id: String
    let name: String
    let detail: String
    let icon: UIImage?
    let app: LCAppModel?
    let bundleID: String?
    let allowed: Bool
}

@available(iOS 16.0, *)
struct ArivaJITView: View {
    @EnvironmentObject var model: ArivaModel
    @EnvironmentObject var sharedModel: SharedModel
    @ObservedObject private var sessions = ArivaJITSessions.shared
    @AppStorage("arivaJITScript") private var script = "universal.js"
    @AppStorage("arivaJITBundleID") private var bundleID = ""
    @AppStorage("arivaJITTarget") private var targetID = ""
    @State private var imported = ArivaJITScript.imported
    @State private var importing = false
    @State private var draft: ArivaScriptDraft?
    @State private var launchError: String?

    private var targets: [ArivaJITTarget] {
        var list: [ArivaJITTarget] = []
        for app in sharedModel.apps where !app.uiIsHidden && !app.uiIsLocked {
            let path: String = app.appInfo.relativeBundlePath ?? ""
            let version: String = app.appInfo.version() ?? "?"
            let detail: String = model.tr("Uruchamianie z Arivy", "Runs inside Ariva") + " · v" + version
            list.append(ArivaJITTarget(id: "lc:" + path, name: app.appInfo.displayName() ?? "?", detail: detail,
                                       icon: app.appInfo.arivaPlainIcon(), app: app, bundleID: nil, allowed: true))
        }
        let own = Bundle.main.bundleIdentifier
        let found = Set(model.deviceApps.map(\.bundle_id))
        for record in model.installed where record.bundleID != own && !found.contains(record.bundleID) {
            list.append(device(record.bundleID, record.name, record.version, model.isRefreshAllowed(for: record)))
        }
        for app in model.deviceApps where app.bundle_id != own {
            list.append(device(app.bundle_id, app.name, app.version, app.debuggable))
        }
        return list
    }

    private func device(_ id: String, _ name: String, _ version: String?, _ allowed: Bool) -> ArivaJITTarget {
        var detail = model.tr("Ekran główny iOS", "iOS Home Screen")
        if let version { detail += " · v" + version }
        if !allowed { detail += " · no get-task-allow" }
        let icon = model.installed.first { $0.bundleID == id }.flatMap { arivaRecordIcon($0) }
        return ArivaJITTarget(id: id, name: name, detail: detail, icon: icon, app: nil, bundleID: id, allowed: allowed)
    }

    private var target: ArivaJITTarget? {
        let list = targets.filter(\.allowed)
        return list.first { $0.id == targetID } ?? list.first
    }

    var body: some View {
        ArivaScreen {
            ArivaTitle(title: model.tr("Aktywator JIT", "JIT Activator"),
                       subtitle: model.tr("Wybierz aplikację i skrypt universal.js lub własny plik .js, a Ariva aktywuje JIT i uruchomi aplikację.",
                                          "Pick an app and universal.js or your own .js file, and Ariva enables JIT and launches the app."))
            HStack(spacing: 10) {
                Button { importing = true } label: {
                    Label(model.tr("Wczytaj .js", "Load .js"), systemImage: "square.and.arrow.up")
                }
                Button {
                    draft = ArivaScriptDraft(name: model.tr("moj-skrypt.js", "my-script.js"), code: "", readOnly: false, isNew: true)
                } label: {
                    Label(model.tr("Nowy skrypt", "New script"), systemImage: "doc.badge.plus")
                }
                Spacer(minLength: 0)
            }
            .buttonStyle(ArivaPillStyle())

            targetCard
            scriptCard
            activationCard
        }
        .onAppear { imported = ArivaJITScript.imported }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .javaScript]) { result in
            if case .success(let url) = result { importScript(url) }
        }
        .sheet(item: $draft) { item in
            ArivaScriptEditor(draft: item) { name, code in save(name: name, code: code, isNew: item.isNew) }
                .environmentObject(model)
        }
        .alert("ArivaStore", isPresented: Binding(get: { launchError != nil }, set: { if !$0 { launchError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(launchError ?? "")
        }
    }

    private var targetCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            ArivaCardTitle(title: model.tr("01. Aplikacja docelowa", "01. Target app"))
            let list = targets
            if list.isEmpty {
                Text(model.tr("Brak aplikacji. Zainstaluj coś albo wykryj aplikacje z iPhone'a.",
                              "No apps yet. Install one or detect the apps on your iPhone."))
                    .font(.system(size: 13)).foregroundColor(.arivaMuted)
            } else {
                VStack(spacing: 0) {
                    ForEach(list) { item in
                        targetRow(item)
                        if item.id != list.last?.id { Divider() }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.arivaLine) }
            }
            Button {
                model.loadDeviceApps()
            } label: {
                Label(model.tr("Wykryj aplikacje z iPhone'a", "Detect iPhone apps"), systemImage: "arrow.clockwise")
            }
            .buttonStyle(ArivaPillStyle(wide: true))
            .disabled(!model.hasPairing || model.busy != nil)
            HStack(spacing: 8) {
                TextField(model.tr("albo bundle ID", "or bundle ID"), text: $bundleID)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .arivaField()
                Button("JIT") {
                    let value = bundleID.trimmingCharacters(in: .whitespaces)
                    sessions.start("JIT: \(value)", target: ["bundleID": value], script: .named(script), appName: value, showOverlay: true)
                }
                .buttonStyle(ArivaPillStyle())
                .disabled(!model.hasPairing || bundleID.trimmingCharacters(in: .whitespaces).isEmpty || sessions.active > 0)
            }
        }
        .arivaCard()
    }

    private func targetRow(_ item: ArivaJITTarget) -> some View {
        let selected = target?.id == item.id
        return Button {
            targetID = item.id
        } label: {
            HStack(spacing: 12) {
                ArivaIcon(image: item.icon, name: item.name, size: 46)
                    .grayscale(item.allowed ? 0 : 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).font(.system(size: 15, weight: .semibold)).foregroundColor(.arivaInk)
                    Text(item.detail).font(.system(size: 12)).foregroundColor(item.allowed ? .arivaMuted : .red)
                }
                Spacer()
                if selected {
                    Image(systemName: "checkmark.circle.fill").font(.title3).foregroundColor(model.accentColor)
                }
            }
            .padding(12)
            .background(selected ? model.accentColor.opacity(0.12) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!item.allowed)
    }

    private var scriptCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                ArivaCardTitle(title: model.tr("02. Skrypt .js", "02. .js script"))
                Spacer()
                Button {
                    openScript()
                } label: {
                    Label(model.tr("Podgląd / edytuj", "View / edit"), systemImage: "chevron.left.forwardslash.chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                }
            }
            ForEach(ArivaJITScript.bundled + imported, id: \.self) { name in scriptRow(name) }
        }
        .arivaCard()
    }

    private func scriptRow(_ name: String) -> some View {
        let selected = script == name
        let bundled = ArivaJITScript.bundled.contains(name)
        let about: String
        switch name {
        case "universal.js": about = model.tr("Skrypt uniwersalny ze StikJIT. Dobry wybór dla większości aplikacji.",
                                              "The universal StikJIT script. A good choice for most apps.")
        case "legacy.js": about = model.tr("Starszy wariant dla aplikacji, które nie działają z universal.js.",
                                           "Older variant for apps that fail with universal.js.")
        default: about = model.tr("Twój plik .js.", "Your .js file.")
        }
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return Button {
            script = name
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(name).font(.system(size: 15, weight: .bold, design: .monospaced)).foregroundColor(.arivaInk)
                    Text("· " + (bundled ? model.tr("Wbudowany", "Built in") : model.tr("Własny", "Custom")))
                        .font(.system(size: 13)).foregroundColor(.arivaMuted)
                }
                Text(about).font(.system(size: 13)).foregroundColor(.arivaMuted).multilineTextAlignment(.leading)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? model.accentColor.opacity(0.12) : Color.clear, in: shape)
            .overlay { shape.strokeBorder(selected ? model.accentColor : Color.arivaLine, lineWidth: selected ? 1.5 : 1) }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
    }

    private var activationCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            ArivaCardTitle(title: model.tr("03. Aktywacja", "03. Activation"),
                           subtitle: (target?.name ?? "—") + " · " + script)
            Text(sessions.active > 0 ? model.tr("Sesja debuggera trwa", "Debugger session running")
                 : model.hasPairing ? model.tr("Gotowy do uruchomienia", "Ready to launch")
                 : model.tr("Brak pliku parowania (Ustawienia)", "No pairing file (see Settings)"))
                .font(.system(size: 14, weight: .medium)).foregroundColor(.arivaInk)
            if sessions.active > 0 { ProgressView().progressViewStyle(.linear) }
            Button {
                activate()
            } label: {
                Label(model.tr("Aktywuj i otwórz", "Activate and open"), systemImage: "play.fill")
            }
            .buttonStyle(ArivaPillStyle(filled: true, wide: true))
            .disabled(target == nil || !model.hasPairing)
            Button(model.tr("Przygotuj urządzenie", "Prepare device")) {
                sessions.start(model.tr("Przygotowanie urządzenia", "Preparing device"), target: [:], showOverlay: false)
            }
            .buttonStyle(ArivaPillStyle(wide: true))
            .disabled(!model.hasPairing || sessions.active > 0)
            console
        }
        .arivaCard()
    }

    private var console: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(model.tr("Dziennik sesji", "Session log"))
                Spacer()
                Text("\(model.deviceIP):\(String(model.rpPort))").font(.system(size: 12, design: .monospaced))
            }
            .font(.system(size: 12))
            .foregroundColor(.white.opacity(0.7))
            .padding(14)
            Divider().overlay(Color.white.opacity(0.15))
            Text(sessions.log.isEmpty
                 ? model.tr("Naciśnij przycisk powyżej, aby uruchomić \(script).", "Press the button above to run \(script).")
                 : sessions.log.suffix(60).joined(separator: "\n"))
                .font(.system(size: 12, design: .monospaced))
                .foregroundColor(.white.opacity(sessions.log.isEmpty ? 0.45 : 0.85))
                .textSelection(.enabled)
                .padding(14)
                .frame(maxWidth: .infinity, minHeight: 180, alignment: .topLeading)
        }
        .background(Color(red: 0.09, green: 0.11, blue: 0.17), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func activate() {
        guard let target else { return }
        let chosen = ArivaJITScript.named(script)
        if let app = target.app {
            Task {
                do { try await app.runApp(multitask: false, arivaScript: chosen, chromelessFullscreen: true) } catch { launchError = error.localizedDescription }
            }
        } else if let id = target.bundleID {
            sessions.start("JIT: \(target.name)", target: ["bundleID": id], script: chosen, appName: target.name, appIcon: target.icon, showOverlay: true)
        }
    }

    private func openScript() {
        let bundled = ArivaJITScript.bundled.contains(script)
        let url = bundled
            ? URL(fileURLWithPath: (Bundle.main.privateFrameworksPath ?? "") + "/StikJIT.framework/" + script)
            : ArivaJITScript.folder.appendingPathComponent(script)
        do {
            draft = ArivaScriptDraft(name: script, code: try String(contentsOf: url, encoding: .utf8),
                                     readOnly: bundled, isNew: false)
        } catch {
            launchError = error.localizedDescription
        }
    }

    private func save(name: String, code: String, isNew: Bool) {
        var file = name.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "/", with: "-")
        if !file.lowercased().hasSuffix(".js") { file += ".js" }
        guard !ArivaJITScript.bundled.contains(file), !(isNew && imported.contains(file)) else {
            launchError = model.tr("Skrypt o tej nazwie już istnieje.", "A script with this name already exists.")
            return
        }
        do {
            try Data(code.utf8).write(to: ArivaJITScript.folder.appendingPathComponent(file), options: .atomic)
            imported = ArivaJITScript.imported
            script = file
        } catch {
            launchError = error.localizedDescription
        }
    }

    private func importScript(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let name = url.lastPathComponent
        guard name.lowercased().hasSuffix(".js"), !ArivaJITScript.bundled.contains(name) else {
            launchError = model.tr("Wybierz plik .js o nazwie innej niż universal.js i legacy.js.",
                                   "Pick a .js file named differently from universal.js and legacy.js.")
            return
        }
        do {
            try Data(contentsOf: url).write(to: ArivaJITScript.folder.appendingPathComponent(name), options: .atomic)
            imported = ArivaJITScript.imported
            script = name
        } catch {
            launchError = error.localizedDescription
        }
    }
}

@available(iOS 16.0, *)
private struct ArivaScriptEditor: View {
    @EnvironmentObject var model: ArivaModel
    @Environment(\.dismiss) private var dismiss
    @State var draft: ArivaScriptDraft
    let save: (String, String) -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                if draft.isNew {
                    TextField("nazwa.js", text: $draft.name)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .arivaField()
                }
                if draft.readOnly {
                    ScrollView {
                        Text(draft.code).font(.system(size: 12, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    TextEditor(text: $draft.code)
                        .font(.system(size: 13, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
            .padding()
            .navigationTitle(draft.isNew ? model.tr("Nowy skrypt", "New script") : draft.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(model.tr("Zamknij", "Close")) { dismiss() }
                }
                if !draft.readOnly {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(model.tr("Zapisz", "Save")) { save(draft.name, draft.code); dismiss() }
                            .disabled(draft.code.isEmpty)
                    }
                }
            }
        }
    }
}
