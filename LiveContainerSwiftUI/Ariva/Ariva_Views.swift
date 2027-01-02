import SwiftUI
import UniformTypeIdentifiers

private let arivaIconCache = NSCache<NSString, UIImage>()

/// Ikona aplikacji zainstalowanej na iPhonie: własna, z pliku IPA albo ArivaStore.
func arivaRecordIcon(_ record: ArivaInstalledApp) -> UIImage? {
    if record.ipa == "self" || record.bundleID == Bundle.main.bundleIdentifier {
        return UIImage(named: "AppIcon60x60")
    }
    if let cached = arivaIconCache.object(forKey: record.ipa as NSString) { return cached }
    var file = ArivaPaths.icons.appendingPathComponent(record.ipa + ".png")
    if record.options?.hasIcon == true {
        file = ArivaPaths.mods(record.ipa).appendingPathComponent(arivaIconSizes[1].name)
    } else if !FileManager.default.fileExists(atPath: file.path) {
        ArivaCore.extractIcon(ipa: ArivaPaths.ipas.appendingPathComponent(record.ipa), to: file)
    }
    guard let image = UIImage(contentsOfFile: file.path) else { return nil }
    arivaIconCache.setObject(image, forKey: record.ipa as NSString)
    return image
}

/// Ikona aplikacji: obraz z silnika, adres ze źródła albo pierwsza litera nazwy.
struct ArivaIcon: View {
    var image: UIImage? = nil
    var url: URL? = nil
    let name: String
    let size: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: {
                    Color.secondary.opacity(0.25)
                        .overlay { Text(String(name.prefix(1))).font(.system(size: size * 0.42, weight: .bold)).foregroundColor(.white) }
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.23, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: size * 0.23, style: .continuous).strokeBorder(Color.arivaLine, lineWidth: 0.5) }
    }
}

// MARK: - Sklep

@available(iOS 16.0, *)
struct ArivaStoreView: View {
    @EnvironmentObject var model: ArivaModel
    @State private var adding = false
    @State private var importing = false
    @State private var address = ""
    @State private var query = ""
    @State private var filter = ""
    @State private var detail: ArivaStoreApp?

    private var visibleSources: [URL] {
        model.sources.filter { filter.isEmpty || $0.absoluteString == filter }
    }

    private func apps(_ url: URL) -> [ArivaStoreApp] {
        let all = model.catalogs[url]?.apps ?? []
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return all }
        return all.filter {
            $0.name.localizedCaseInsensitiveContains(q) || ($0.developerName ?? "").localizedCaseInsensitiveContains(q)
        }
    }

    private func name(_ url: URL) -> String {
        model.catalogs[url]?.name ?? url.host ?? url.absoluteString
    }

    private var sourceOptions: [(value: String, title: String, icon: String?)] {
        var options: [(value: String, title: String, icon: String?)] = []
        options.append((value: "", title: model.tr("Wszystkie", "All"), icon: nil))
        for url in model.sources {
            options.append((value: url.absoluteString, title: name(url), icon: nil))
        }
        return options
    }

    var body: some View {
        ArivaScreen {
            ArivaTitle(title: model.tr("Odkrywaj", "Discover"),
                       subtitle: model.tr("Jedno miejsce na źródła aplikacji, pliki .ipa i natychmiastowy start z JIT.",
                                          "One place for app sources, .ipa files and instant JIT launch."))
            HStack(spacing: 10) {
                Button { importing = true } label: {
                    Label(model.tr("Plik .ipa", ".ipa file"), systemImage: "square.and.arrow.up")
                }
                .buttonStyle(ArivaPillStyle())
                Button { Task { await model.reload() } } label: { Image(systemName: "arrow.triangle.2.circlepath") }
                    .buttonStyle(ArivaPillStyle())
                    .accessibilityLabel(model.tr("Odśwież źródła", "Reload sources"))
                Button { adding = true } label: { Label(model.tr("Dodaj źródło", "Add source"), systemImage: "plus") }
                    .buttonStyle(ArivaPillStyle(filled: true))
                Spacer(minLength: 0)
            }

            if let featured = model.sources.compactMap({ model.catalogs[$0]?.apps.first }).first, query.isEmpty {
                hero(featured)
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundColor(.arivaMuted)
                TextField(model.tr("Szukaj aplikacji lub dewelopera…", "Search apps or developers…"), text: $query)
                    .autocorrectionDisabled()
            }
            .padding(.horizontal, 18)
            .frame(minHeight: 50)
            .arivaGlass(25)

            if model.sources.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    ArivaSegments(options: sourceOptions, selection: $filter)
                }
            }

            if model.sources.isEmpty {
                Text(model.tr("Nie masz jeszcze żadnego źródła. Dodaj je przyciskiem powyżej albo zainstaluj własny plik .ipa.",
                              "You have no sources yet. Add one above or install your own .ipa file."))
                    .font(.system(size: 14)).foregroundColor(.arivaMuted)
                    .arivaCard()
            }
            ForEach(visibleSources, id: \.self) { url in sourceSection(url) }
        }
        .task { await model.reload() }
        .fileImporter(isPresented: $importing,
                      allowedContentTypes: [UTType(filenameExtension: "ipa") ?? .data]) { result in
            if case .success(let url) = result { model.installFile(url) }
        }
        .alert(model.tr("Nowe źródło", "New source"), isPresented: $adding) {
            TextField("https://…/apps.json", text: $address)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button(model.tr("Dodaj", "Add")) { model.addSource(address); address = "" }
            Button(model.tr("Anuluj", "Cancel"), role: .cancel) {}
        }
        .sheet(item: $detail) { app in
            ArivaStoreDetail(app: app).environmentObject(model).presentationDetents([.medium, .large])
        }
    }

    private func hero(_ app: ArivaStoreApp) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 14) {
                ArivaIcon(url: app.iconURL, name: app.name, size: 72)
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.tr("Polecane", "Featured") + (app.latestVersion.map { " · v\($0)" } ?? ""))
                        .font(.system(size: 12, weight: .medium)).opacity(0.8)
                    Text(app.name).font(.system(size: 26, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
                    Text(app.subtitle ?? app.localizedDescription ?? app.developerName ?? "")
                        .font(.system(size: 13)).opacity(0.85).lineLimit(3)
                }
            }
            HStack(spacing: 10) {
                Button(model.tr("Szczegóły", "Details")) { detail = app }
                    .padding(.horizontal, 18).frame(minHeight: 44)
                    .arivaSurface(Capsule(), liquid: model.liquidGlass, tint: nil) {
                        $0.background(Color.white.opacity(0.18), in: Capsule())
                    }
                Button { model.install(app) } label: {
                    Label(model.tr("Pobierz", "Get"), systemImage: "arrow.up.right")
                }
                .padding(.horizontal, 18).frame(minHeight: 44)
                .arivaSurface(Capsule(), liquid: model.liquidGlass, tint: model.accentColor) {
                    $0.background(model.accentColor, in: Capsule())
                }
                .disabled(model.busy != nil)
            }
            .font(.system(size: 15, weight: .semibold))
        }
        .foregroundColor(.white)
        .padding(22)
        .frame(maxWidth: .infinity, minHeight: 230, alignment: .bottomLeading)
        .background {
            ZStack {
                Color(red: 0.08, green: 0.1, blue: 0.17)
                LinearGradient(colors: [model.accentColor.opacity(0.55), .clear],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        }
    }

    private func sourceSection(_ url: URL) -> some View {
        let list = apps(url)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(name(url)).font(.system(size: 17, weight: .bold)).foregroundColor(.arivaInk)
                Spacer()
                Button(model.tr("Usuń źródło", "Remove source"), role: .destructive) {
                    filter = ""
                    model.removeSource(url)
                }
                .font(.system(size: 12, weight: .medium))
            }
            if !list.isEmpty {
                LazyVStack(spacing: 0) {
                    ForEach(list) { app in
                        HStack(spacing: 12) {
                            Button { detail = app } label: {
                                HStack(spacing: 12) {
                                    ArivaIcon(url: app.iconURL, name: app.name, size: 52)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(app.name).font(.system(size: 16, weight: .semibold)).foregroundColor(.arivaInk)
                                        Text(app.subtitle ?? app.developerName ?? "")
                                            .font(.system(size: 12)).foregroundColor(.arivaMuted).lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Button(model.tr("Pobierz", "Get")) { model.install(app) }
                                .buttonStyle(ArivaPillStyle())
                                .disabled(model.busy != nil)
                        }
                        .padding(14)
                        if app.id != list.last?.id { Divider() }
                    }
                }
                .arivaGlass(28)
            }
        }
    }
}

@available(iOS 16.0, *)
private struct ArivaStoreDetail: View {
    @EnvironmentObject var model: ArivaModel
    @Environment(\.dismiss) private var dismiss
    let app: ArivaStoreApp

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 16) {
                    ArivaIcon(url: app.iconURL, name: app.name, size: 76)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(app.name).font(.title2.bold())
                        Text(app.developerName ?? "").foregroundColor(.arivaMuted)
                        Text(app.bundleIdentifier).font(.caption.monospaced()).foregroundColor(.arivaMuted)
                    }
                }
                Button {
                    dismiss()
                    model.install(app)
                } label: {
                    Label(model.tr("Zainstaluj", "Install"), systemImage: "arrow.down.circle.fill")
                }
                .buttonStyle(ArivaPillStyle(filled: true, wide: true))
                .disabled(model.busy != nil)
                Text(app.localizedDescription ?? app.subtitle ?? "").font(.subheadline).foregroundColor(.arivaMuted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }
    }
}

// MARK: - Biblioteka

enum ArivaLibraryItem: Identifiable {
    case inside(LCAppModel)
    case phone(String)

    var id: String {
        switch self {
        case .inside(let app): return "lc:" + (app.appInfo.relativeBundlePath ?? "")
        case .phone(let bundleID): return bundleID
        }
    }
}

@available(iOS 16.0, *)
struct ArivaLibraryView: View {
    @EnvironmentObject var model: ArivaModel
    @EnvironmentObject var sharedModel: SharedModel
    @State private var filter = 0
    @State private var selected: ArivaLibraryItem?
    @State private var adding = false
    @State private var importing = false
    @State private var fromURL = false
    @State private var address = ""

    private var inside: [LCAppModel] {
        sharedModel.apps.filter { !$0.uiIsHidden && !$0.uiIsLocked }
    }

    private var filterOptions: [(value: Int, title: String, icon: String?)] {
        let insideCount: Int = inside.count
        let phoneCount: Int = model.installed.count
        let all: String = model.tr("Wszystkie", "All") + " (\(insideCount + phoneCount))"
        let ariva: String = model.tr("W Ariva", "In Ariva") + " (\(insideCount))"
        let phone: String = model.tr("Na iPhonie", "On iPhone") + " (\(phoneCount))"
        return [(value: 0, title: all, icon: nil), (value: 1, title: ariva, icon: nil), (value: 2, title: phone, icon: nil)]
    }

    private var items: [ArivaLibraryItem] {
        (filter == 2 ? [] : inside.map { .inside($0) })
            + (filter == 1 ? [] : model.installed.map { .phone($0.bundleID) })
    }

    var body: some View {
        ArivaScreen {
            ArivaTitle(title: model.tr("Biblioteka", "Library"),
                       subtitle: model.tr("Wszystkie Twoje aplikacje w jednym miejscu — uruchamiaj je bezpośrednio lub weryfikuj i odświeżaj podpis na iPhonie.",
                                          "All your apps in one place: launch them directly, or verify and refresh signatures on your iPhone."))
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Button { model.verifyInstalledOnDevice() } label: {
                        Label(model.tr("Sprawdź na iPhonie", "Check on iPhone"), systemImage: "checkmark.shield")
                    }
                    .disabled(!model.hasPairing || model.busy != nil)
                    Button { model.refreshAll() } label: {
                        Label(model.tr("Odśwież zgodne", "Refresh valid"), systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(model.installed.isEmpty || model.busy != nil)
                }
                .buttonStyle(ArivaPillStyle())
                Button { adding = true } label: { Label(model.tr("Dodaj .ipa", "Add .ipa"), systemImage: "square.and.arrow.up") }
                    .buttonStyle(ArivaPillStyle(filled: true))
                    .disabled(model.busy != nil)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            ArivaSegments(options: filterOptions, selection: $filter)
            .frame(maxWidth: .infinity, alignment: .leading)

            let list = items
            if list.isEmpty {
                Text(model.tr("Nic tu jeszcze nie ma. Zainstaluj aplikację ze Sklepu albo dodaj plik .ipa.",
                              "Nothing here yet. Install from the Store or add an .ipa file."))
                    .font(.system(size: 14)).foregroundColor(.arivaMuted)
                    .arivaCard()
            } else {
                VStack(spacing: 0) {
                    ForEach(list) { item in
                        row(item)
                        if item.id != list.last?.id { Divider() }
                    }
                }
                .arivaGlass(30)
            }

            Button {
                sharedModel.selectedTab = .apps
            } label: {
                Label(model.tr("Zaawansowane opcje aplikacji", "Advanced app options"), systemImage: "slider.horizontal.3")
                    .font(.system(size: 13, weight: .medium))
            }
        }
        .confirmationDialog(model.tr("Dodaj .ipa", "Add .ipa"), isPresented: $adding) {
            Button(model.tr("Z pliku", "From a file")) { importing = true }
            Button(model.tr("Z adresu URL", "From a URL")) { fromURL = true }
        }
        .fileImporter(isPresented: $importing,
                      allowedContentTypes: [UTType(filenameExtension: "ipa") ?? .data]) { result in
            if case .success(let url) = result { model.installFile(url) }
        }
        .alert(model.tr("Pobierz z adresu", "Download from URL"), isPresented: $fromURL) {
            TextField("https://…/app.ipa", text: $address)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button(model.tr("Pobierz", "Download")) { model.installURL(address); address = "" }
            Button(model.tr("Anuluj", "Cancel"), role: .cancel) {}
        }
        .sheet(item: $selected) { item in
            Group {
                switch item {
                case .inside(let app): ArivaInsideSheet(app: app)
                case .phone(let bundleID): ArivaPhoneSheet(bundleID: bundleID)
                }
            }
            .environmentObject(model)
            .environmentObject(sharedModel)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    @ViewBuilder
    private func row(_ item: ArivaLibraryItem) -> some View {
        switch item {
        case .inside(let app):
            ArivaInsideRow(app: app) { selected = item }
        case .phone(let bundleID):
            if let record = model.installed.first(where: { $0.bundleID == bundleID }) {
                phoneRow(record, item: item)
            }
        }
    }

    private func phoneRow(_ record: ArivaInstalledApp, item: ArivaLibraryItem) -> some View {
        let allowed = model.isRefreshAllowed(for: record)
        var detail = model.tr("Ekran główny iOS", "iOS Home Screen")
        if let version = record.version { detail += " · v" + version }
        return HStack(spacing: 10) {
            ArivaIcon(image: arivaRecordIcon(record), name: record.name, size: 52).grayscale(allowed ? 0 : 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(record.name).font(.system(size: 16, weight: .semibold)).foregroundColor(.arivaInk).lineLimit(1)
                Text(detail).font(.system(size: 12)).foregroundColor(allowed ? .arivaMuted : .red).lineLimit(1)
            }
            Spacer(minLength: 0)
            ArivaOptionsButton { selected = item }
            if allowed {
                Button { model.refresh(record) } label: {
                    Label(model.tr("Odśwież", "Refresh"), systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(ArivaPillStyle())
                .disabled(model.busy != nil)
            } else {
                Label(model.tr("Nie pasuje", "Mismatch"), systemImage: "exclamationmark.shield")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.red)
                    .padding(.horizontal, 12).frame(minHeight: 40)
                    .background(Color.red.opacity(0.12), in: Capsule())
            }
        }
        .padding(14)
    }
}

private struct ArivaOptionsButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "slider.horizontal.3")
                .foregroundColor(.arivaMuted)
                .frame(width: 42, height: 42)
                .overlay { Circle().strokeBorder(Color.arivaLine) }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}

/// Ustawienia JIT jednej aplikacji uruchamianej w ArivaStore.
private enum ArivaAppJIT {
    static func autoKey(_ app: LCAppModel) -> String { "arivaAutoJIT." + (app.appInfo.relativeBundlePath ?? "") }
    static func scriptKey(_ app: LCAppModel) -> String { "arivaScript." + (app.appInfo.relativeBundlePath ?? "") }
}

/// Otwiera aplikację z uwzględnieniem wyboru JIT (tryb normalny JIT działa na pełnym ekranie bez nakładek wielozadaniowości).
@available(iOS 16.0, *)
@MainActor
private func arivaOpen(_ app: LCAppModel, sharedModel: SharedModel, fail: @escaping (String) -> Void) {
    let defaults = UserDefaults.standard
    let choice = defaults.object(forKey: ArivaAppJIT.autoKey(app)) as? Bool
    let useBuiltInJIT = choice ?? (ArivaJITEngine.launchWithBuiltIn ? true : nil)
    if let useBuiltInJIT {
        let script = defaults.string(forKey: ArivaAppJIT.scriptKey(app))
        Task {
            do {
                if useBuiltInJIT {
                    try await app.runApp(multitask: false, arivaScript: script.map { ArivaJITScript.named($0) } ?? ArivaJITScript.selected, chromelessFullscreen: true)
                } else {
                    try await app.runApp(forceJIT: false)
                }
            } catch {
                fail(error.localizedDescription)
            }
        }
        return
    }
    var link = URLComponents()
    link.scheme = "livecontainer"
    link.host = "livecontainer-launch"
    link.queryItems = [URLQueryItem(name: "bundle-name", value: app.appInfo.relativeBundlePath)]
    sharedModel.selectedTab = .apps
    sharedModel.deepLink = link.url
}

/// Otwiera aplikację w trybie wielozadaniowości z pełnymi kontrolkami (oraz aktywuje JIT, jeśli jest włączony dla tej aplikacji).
@available(iOS 16.0, *)
@MainActor
private func arivaOpenMultitask(_ app: LCAppModel, scriptName: String? = nil, forceJIT: Bool? = nil, fail: @escaping (String) -> Void) {
    let defaults = UserDefaults.standard
    let useJIT = forceJIT ?? (defaults.object(forKey: ArivaAppJIT.autoKey(app)) as? Bool ?? ArivaJITEngine.launchWithBuiltIn)
    let script = scriptName ?? defaults.string(forKey: ArivaAppJIT.scriptKey(app))
    Task {
        do {
            if useJIT {
                try await app.runApp(multitask: true, arivaScript: script.map { ArivaJITScript.named($0) } ?? ArivaJITScript.selected, chromelessFullscreen: false)
            } else {
                try await app.runApp(multitask: true, forceJIT: false, chromelessFullscreen: false)
            }
        } catch {
            fail(error.localizedDescription)
        }
    }
}

@available(iOS 16.0, *)
private struct ArivaInsideRow: View {
    @EnvironmentObject var model: ArivaModel
    @EnvironmentObject var sharedModel: SharedModel
    @ObservedObject var app: LCAppModel
    let options: () -> Void
    @State private var error: String?

    var body: some View {
        HStack(spacing: 10) {
            ArivaIcon(image: app.appInfo.arivaPlainIcon(), name: app.appInfo.displayName() ?? "?", size: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.appInfo.displayName() ?? "?")
                    .font(.system(size: 16, weight: .semibold)).foregroundColor(.arivaInk).lineLimit(1)
                Text(model.tr("Uruchamianie z Arivy", "Runs inside Ariva") + " · v" + (app.appInfo.version() ?? "?"))
                    .font(.system(size: 12)).foregroundColor(.arivaMuted).lineLimit(1)
            }
            Spacer(minLength: 0)
            ArivaOptionsButton(action: options)
            Button {
                arivaOpen(app, sharedModel: sharedModel) { error = $0 }
            } label: {
                if app.isSigningInProgress {
                    ProgressView()
                } else {
                    Label(model.tr("Otwórz", "Open"), systemImage: "play.fill")
                }
            }
            .buttonStyle(ArivaPillStyle(filled: true))
            .disabled(app.isAppRunning)
        }
        .padding(14)
        .contextMenu {
            Button {
                arivaOpen(app, sharedModel: sharedModel) { error = $0 }
            } label: {
                Label(model.tr("Otwórz", "Open"), systemImage: "play.fill")
            }
            Button {
                arivaOpenMultitask(app) { error = $0 }
            } label: {
                Label(model.tr("Wielozadaniowość", "Multitask"), systemImage: "macwindow.badge.plus")
            }
            Button {
                options()
            } label: {
                Label(model.tr("Opcje", "Options"), systemImage: "slider.horizontal.3")
            }
        }
        .alert("ArivaStore", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }
}

@available(iOS 16.0, *)
private struct ArivaSheetHeader: View {
    @Environment(\.dismiss) private var dismiss
    let image: UIImage?
    let name: String
    let detail: String
    let bundleID: String

    var body: some View {
        HStack(spacing: 14) {
            ArivaIcon(image: image, name: name, size: 64)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 21, weight: .bold)).foregroundColor(.arivaInk)
                Text(detail).font(.system(size: 13)).foregroundColor(.arivaMuted)
                Text(bundleID).font(.system(size: 12, design: .monospaced)).foregroundColor(.arivaMuted)
            }
            Spacer(minLength: 0)
            Button { dismiss() } label: {
                Image(systemName: "xmark").foregroundColor(.arivaMuted)
                    .frame(width: 40, height: 40)
                    .background(Color.arivaLine, in: Circle())
            }
        }
    }
}

private struct ArivaPNGDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.png] }
    let data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

@available(iOS 16.0, *)
private struct ArivaInsideSheet: View {
    @EnvironmentObject var model: ArivaModel
    @EnvironmentObject var sharedModel: SharedModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var app: LCAppModel
    @State private var autoJIT = false
    @State private var script = "universal.js"
    @State private var deleting = false
    @State private var error: String?
    @State private var showingProfile = false
    @State private var profileURL = URL(string: "https://apple.com")!
    @State private var copiedLink = false
    @State private var exportingIcon = false
    @State private var iconDocument: ArivaPNGDocument?

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                ArivaSheetHeader(image: app.appInfo.arivaPlainIcon(),
                                 name: app.appInfo.displayName() ?? "?",
                                 detail: "v" + (app.appInfo.version() ?? "?") + " · " + model.tr("Uruchamianie z Arivy", "Runs inside Ariva"),
                                 bundleID: app.appInfo.bundleIdentifier() ?? "")
                Divider()
                if #available(iOS 17.4, *) {
                    Toggle(isOn: Binding(get: { autoJIT }, set: {
                        autoJIT = $0
                        UserDefaults.standard.set($0, forKey: ArivaAppJIT.autoKey(app))
                    })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.tr("Automatyczny JIT przy starcie", "Auto-JIT on launch")).font(.system(size: 15, weight: .semibold))
                            Text(model.tr("Włączany automatycznie przy otwieraniu aplikacji.", "Enabled automatically when the app opens."))
                                .font(.system(size: 12)).foregroundColor(.arivaMuted)
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(model.tr("Skrypt JIT", "JIT script")).font(.system(size: 13)).foregroundColor(.arivaMuted)
                        ArivaScriptPicker(script: Binding(get: { script }, set: {
                            script = $0
                            UserDefaults.standard.set($0, forKey: ArivaAppJIT.scriptKey(app))
                        }))
                    }
                }
                HStack(spacing: 10) {
                    Button {
                        dismiss()
                        Task {
                            do { try await app.runApp(multitask: false, arivaScript: .named(script), chromelessFullscreen: true) } catch { model.message = error.localizedDescription }
                        }
                    } label: {
                        Label(model.tr("Aktywuj JIT", "Enable JIT"), systemImage: "bolt")
                    }
                    .buttonStyle(ArivaPillStyle(wide: true))
                    Button {
                        dismiss()
                        arivaOpen(app, sharedModel: sharedModel) { model.message = $0 }
                    } label: {
                        Label(model.tr("Otwórz", "Open"), systemImage: "play.fill")
                    }
                    .buttonStyle(ArivaPillStyle(filled: true, wide: true))
                }
                Button {
                    dismiss()
                    arivaOpenMultitask(app, scriptName: script, forceJIT: autoJIT) { model.message = $0 }
                } label: {
                    Label(model.tr("Wielozadaniowość", "Multitask"), systemImage: "macwindow.badge.plus")
                }
                .buttonStyle(ArivaPillStyle(wide: true))
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    Text(model.tr("Skrót i ikona", "Shortcut and icon"))
                        .font(.system(size: 13)).foregroundColor(.arivaMuted)
                    // Aplikacji z JIT nie da się poprawnie uruchomić z ekranu głównego, więc nie dajemy tam skrótu.
                    let jit = autoJIT || app.appInfo.isJITNeeded || app.appInfo.is32bit
                    if jit {
                        Text(model.tr("Aplikacje z JIT uruchamiaj z ArivaStore. Skrót na ekranie głównym jest niedostępny.",
                                      "Open JIT apps from ArivaStore. Home Screen shortcuts are not available for them."))
                            .font(.system(size: 12)).foregroundColor(.arivaMuted)
                    } else {
                        Button {
                            addToHomeScreenProfile()
                        } label: {
                            Label(model.tr("Dodaj do ekranu głównego (profil)", "Add to Home Screen (profile)"), systemImage: "plus.app")
                        }
                        .buttonStyle(ArivaPillStyle(wide: true))
                    }
                    HStack(spacing: 10) {
                        if !jit {
                            Button {
                                copyLaunchLink()
                            } label: {
                                Label(copiedLink ? model.tr("Skopiowano", "Copied") : model.tr("Kopiuj link", "Copy link"),
                                      systemImage: copiedLink ? "checkmark" : "link")
                            }
                            .buttonStyle(ArivaPillStyle(wide: true))
                        }
                        Button {
                            saveIconToFiles()
                        } label: {
                            Label(model.tr("Zapisz ikonę", "Save icon"), systemImage: "square.and.arrow.down")
                        }
                        .buttonStyle(ArivaPillStyle(wide: true))
                    }
                }
                Divider()
                Button(role: .destructive) { deleting = true } label: {
                    Label(model.tr("Usuń aplikację", "Delete app"), systemImage: "trash")
                }
            }
            .padding(22)
        }
        .onAppear {
            let defaults = UserDefaults.standard
            autoJIT = defaults.object(forKey: ArivaAppJIT.autoKey(app)) as? Bool ?? ArivaJITEngine.launchWithBuiltIn
            script = defaults.string(forKey: ArivaAppJIT.scriptKey(app))
                ?? defaults.string(forKey: "arivaJITScript") ?? "universal.js"
        }
        .confirmationDialog(model.tr("Usunąć tę aplikację?", "Delete this app?"), isPresented: $deleting, titleVisibility: .visible) {
            Button(model.tr("Usuń, zachowaj dane", "Delete, keep data"), role: .destructive) { delete(data: false) }
            Button(model.tr("Usuń razem z danymi", "Delete with data"), role: .destructive) { delete(data: true) }
        }
        .alert("ArivaStore", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
        .fullScreenCover(isPresented: $showingProfile) {
            SafariView(url: $profileURL)
        }
        .fileExporter(
            isPresented: $exportingIcon,
            document: iconDocument,
            contentType: .png,
            defaultFilename: safeIconFilename
        ) { result in
            if case .failure(let failure) = result {
                self.error = failure.localizedDescription
            }
        }
    }

    private var safeIconFilename: String {
        let raw = app.appInfo.displayName() ?? "App"
        return raw.replacingOccurrences(of: "/", with: "_") + " Icon"
    }

    private var launchURLString: String? {
        guard let relativeBundlePath = app.appInfo.relativeBundlePath else { return nil }
        var components = URLComponents()
        components.scheme = UserDefaults.lcAppUrlScheme() ?? "livecontainer"
        components.host = "livecontainer-launch"
        var items = [URLQueryItem(name: "bundle-name", value: relativeBundlePath)]
        if let folderName = app.uiSelectedContainer?.folderName {
            items.append(URLQueryItem(name: "container-folder-name", value: folderName))
        }
        components.queryItems = items
        return components.url?.absoluteString
    }

    private func addToHomeScreenProfile() {
        let style: GeneratedIconStyle = colorScheme == .dark ? .Dark : .Light
        do {
            guard let profile = app.appInfo.generateWebClipConfig(
                withContainerId: app.uiSelectedContainer?.folderName,
                iconStyle: style
            ) else {
                throw CocoaError(.propertyListWriteInvalid)
            }
            let data = try PropertyListSerialization.data(fromPropertyList: profile, format: .xml, options: 0)
            guard let url = URL(string: "data:application/x-apple-aspen-config;base64,\(data.base64EncodedString())") else {
                throw CocoaError(.fileWriteUnknown)
            }
            profileURL = url
            showingProfile = true
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func copyLaunchLink() {
        guard let link = launchURLString else { return }
        UIPasteboard.general.string = link
        copiedLink = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            copiedLink = false
        }
    }

    private func saveIconToFiles() {
        let style: GeneratedIconStyle = colorScheme == .dark ? .Dark : .Light
        let image = app.appInfo.generateLiveContainerWrappedIcon(with: style) ?? app.appInfo.iconIsDarkIcon(colorScheme == .dark)
        guard let data = image?.pngData() else {
            self.error = model.tr("Nie udało się wygenerować ikony aplikacji.", "Failed to export app icon.")
            return
        }
        iconDocument = ArivaPNGDocument(data: data)
        exportingIcon = true
    }

    /// Te same kroki co „Odinstaluj” w liście silnika.
    private func delete(data: Bool) {
        let containers = app.appInfo.containers
        do {
            guard let path = app.appInfo.bundlePath() else { throw CocoaError(.fileNoSuchFile) }
            try FileManager.default.removeItem(atPath: path)
            sharedModel.apps.removeAll { $0 == app }
            sharedModel.hiddenApps.removeAll { $0 == app }
            if data {
                for container in containers {
                    let uuid = container.folderName
                    try FileManager.default.removeItem(at: LCPath.dataPath.appendingPathComponent(uuid))
                    LCUtils.removeAppKeychain(dataUUID: uuid)
                    DataManager.shared.model.appDataFolderNames.removeAll { $0 == uuid }
                }
            }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct ArivaScriptPicker: View {
    @Binding var script: String

    var body: some View {
        Menu {
            Picker("", selection: $script) {
                ForEach(ArivaJITScript.bundled + ArivaJITScript.imported, id: \.self) { Text($0).tag($0) }
            }
        } label: {
            HStack {
                Text(script).font(.system(size: 15, design: .monospaced)).foregroundColor(.arivaInk)
                Spacer()
                Image(systemName: "chevron.up.chevron.down").foregroundColor(.arivaInk)
            }
            .arivaField()
        }
    }
}

@available(iOS 16.0, *)
private struct ArivaPhoneSheet: View {
    @EnvironmentObject var model: ArivaModel
    @EnvironmentObject var sharedModel: SharedModel
    @Environment(\.dismiss) private var dismiss
    let bundleID: String

    var body: some View {
        ScrollView {
            if let record = model.installed.first(where: { $0.bundleID == bundleID }) {
                content(record)
            }
        }
    }

    private func content(_ record: ArivaInstalledApp) -> some View {
        let state = model.installState(for: record.bundleID)
        let allowed = model.isRefreshAllowed(for: record)
        return VStack(spacing: 18) {
            ArivaSheetHeader(image: arivaRecordIcon(record), name: record.name,
                             detail: (record.version.map { "v\($0) · " } ?? "") + model.tr("Ekran główny iOS", "iOS Home Screen"),
                             bundleID: record.bundleID)
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: state == .verified ? "checkmark.shield" : allowed ? "questionmark.diamond" : "exclamationmark.shield")
                        .font(.title3)
                        .foregroundColor(state == .verified ? .green : allowed ? .orange : .red)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.tr("Weryfikacja na iPhonie (get-task-allow)", "iPhone check (get-task-allow)"))
                            .font(.system(size: 14, weight: .semibold))
                        Text(explanation(state)).font(.system(size: 13)).foregroundColor(.arivaMuted)
                        if let expires = record.expires {
                            Text(expires < Date() ? model.tr("Podpis wygasł", "Signature expired")
                                 : model.tr("Podpis ważny do ", "Signature valid until ")
                                    + expires.formatted(date: .abbreviated, time: .shortened))
                                .font(.system(size: 12)).foregroundColor(expires < Date() ? .red : .arivaMuted)
                        }
                    }
                }
                Divider()
                HStack {
                    Text(model.lastVerifiedAt.map { model.tr("Sprawdzono: ", "Checked: ") + $0.formatted(date: .omitted, time: .shortened) }
                         ?? model.tr("Jeszcze nie sprawdzono", "Not checked yet"))
                        .font(.system(size: 12)).foregroundColor(.arivaMuted)
                    Spacer()
                    Button(model.tr("Sprawdź ponownie", "Check again")) { model.verifyInstalledOnDevice() }
                        .font(.system(size: 13, weight: .semibold))
                        .disabled(!model.hasPairing || model.busy != nil)
                }
            }
            .padding(16)
            .arivaGlass(22)
            if record.ipa != "self" && record.bundleID != Bundle.main.bundleIdentifier {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Auto JIT (ArivaJIT)", isOn: Binding(
                        get: { model.autoJIT(for: record) },
                        set: { on in
                            model.setAutoJIT(on, for: record)
                            if on && record.options?.arivaJIT != true { dismiss() }
                        }))
                        .font(.system(size: 14, weight: .semibold))
                        .disabled(record.options?.arivaJIT != true && (!allowed || model.busy != nil))
                    Text(record.options?.arivaJIT == true
                         ? model.tr("Po otwarciu aplikacja sama poprosi ArivaStore o JIT.", "When opened, the app asks ArivaStore for JIT.")
                         : model.tr("Włączenie zainstaluje aplikację ponownie z ArivaJIT.", "Turning this on reinstalls the app with ArivaJIT."))
                        .font(.system(size: 12)).foregroundColor(.arivaMuted)
                }
                .padding(16)
                .arivaGlass(22)
            }
            HStack(spacing: 10) {
                Button {
                    ArivaJITSessions.shared.start("JIT: \(record.name)", target: ["bundleID": record.bundleID])
                    sharedModel.selectedTab = .jit
                    dismiss()
                } label: {
                    Label(model.tr("Aktywuj JIT", "Enable JIT"), systemImage: "bolt")
                }
                .buttonStyle(ArivaPillStyle(wide: true))
                .disabled(!allowed || !model.hasPairing)
                Button {
                    dismiss()
                    model.refresh(record)
                } label: {
                    Label(model.tr("Odśwież", "Refresh"), systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(ArivaPillStyle(filled: true, wide: true))
                .disabled(!allowed || model.busy != nil)
            }
            if !allowed {
                Text(model.tr("Nie można odświeżyć aplikacji, której nie wykryto na iPhonie lub której get-task-allow nie pasuje.",
                              "Cannot refresh an app that is missing from the iPhone or lacks get-task-allow."))
                    .font(.system(size: 13)).foregroundColor(.red).multilineTextAlignment(.center)
            }
            Button(role: .destructive) {
                dismiss()
                model.forget(record)
            } label: {
                Label(model.tr("Usuń z biblioteki", "Remove from library"), systemImage: "trash")
            }
        }
        .padding(22)
    }

    private func explanation(_ state: ArivaDeviceInstallState) -> String {
        switch state {
        case .verified:
            return model.tr("Aplikacja jest na urządzeniu i ma get-task-allow — możesz odświeżyć podpis.",
                            "The app is on the device with get-task-allow, so you can refresh it.")
        case .notInstalled:
            return model.tr("Nie wykryto aplikacji na iPhonie. Odświeżanie jest zablokowane.",
                            "The app was not found on the iPhone. Refresh is blocked.")
        case .mismatch:
            return model.tr("Brak get-task-allow: podpis nie pasuje i odświeżanie jest zablokowane.",
                            "get-task-allow is missing: the signature does not match and refresh is blocked.")
        case .unknown:
            return model.tr("Stan nieznany. Sprawdź urządzenie (potrzebny plik parowania i WireGuard / LocalDevVPN).",
                            "Unknown. Check the device (needs a pairing file and WireGuard / LocalDevVPN).")
        }
    }
}

// MARK: - Ustawienia

private let arivaAccents: [(pl: String, en: String, hex: String)] = [
    ("Ocean", "Ocean", "#0A84FF"), ("Indygo", "Indigo", "#5E5CE6"), ("Szmaragd", "Emerald", "#34C77B"),
    ("Róż", "Rose", "#F2445E"), ("Bursztyn", "Amber", "#F5A623"), ("Grafit", "Graphite", "#475569"),
]

@available(iOS 16.0, *)
struct ArivaSettingsView: View {
    @EnvironmentObject var model: ArivaModel
    @EnvironmentObject var sharedModel: SharedModel
    @Environment(\.colorScheme) private var scheme
    @State private var password = ""
    @AppStorage("arivaOnboardingDone") private var onboarded = false
    @State private var showingMultitaskSettings = false
    @State private var showingLaunchLog = false
    @AppStorage(ArivaBackground.enabledKey) private var backgroundRefresh = true
    @AppStorage("arivaBuiltInJIT") private var builtInJIT = false
    @AppStorage("arivaJITScript") private var script = "universal.js"

    var body: some View {
        ArivaScreen {
            ArivaTitle(title: model.tr("Ustawienia", "Settings"),
                       subtitle: model.tr("Wygląd Liquid Glass, motyw, język, główny kolor aplikacji, Apple ID oraz informacje o projekcie.",
                                          "Liquid Glass look, theme, language, accent color, Apple ID and project info."))
            Button(model.tr("Uruchom ponownie konfigurację wstępną", "Run initial setup again")) { onboarded = false }
                .buttonStyle(ArivaPillStyle(wide: true))
            appearance
            engine
            account
            device
            signing
            container
            advanced
            about
        }
        .sheet(isPresented: $showingMultitaskSettings) {
            NavigationStack {
                LCMultitaskSettingView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(model.tr("Gotowe", "Done")) { showingMultitaskSettings = false }
                        }
                    }
            }
        }
        .sheet(isPresented: $showingLaunchLog) {
            ArivaLaunchLogSheet()
                .environmentObject(model)
        }
    }

    private var appearance: some View {
        VStack(alignment: .leading, spacing: 16) {
            ArivaCardTitle(title: model.tr("Wygląd i personalizacja", "Appearance"),
                           subtitle: model.tr("Zmiany od razu widać w przyciskach, szkle i poświacie tła.",
                                              "Changes apply instantly to buttons, glass and the background glow."))
            ArivaSegments(options: [
                (value: "light", title: model.tr("Jasny", "Light"), icon: "sun.max"),
                (value: "dark", title: model.tr("Ciemny", "Dark"), icon: "moon"),
            ], selection: Binding(
                get: { model.colorSchemeMode == "system" ? (scheme == .dark ? "dark" : "light") : model.colorSchemeMode },
                set: { model.colorSchemeMode = $0 }))
            Divider()
            row(model.tr("Język interfejsu", "Interface language"), icon: "globe",
                detail: model.tr("Przełącz ekrany ArivaStore między polskim i angielskim.",
                                 "Switch ArivaStore screens between Polish and English."))
            ArivaSegments(options: [(value: "pl", title: "Polski", icon: nil), (value: "en", title: "English", icon: nil)],
                          selection: Binding(get: { model.language }, set: { model.language = $0 }))
            Divider()
            HStack {
                Text(model.tr("Główny kolor akcentu", "Accent color")).font(.system(size: 15, weight: .semibold))
                Spacer()
                Text(model.accentHex.uppercased()).font(.system(size: 13, design: .monospaced)).foregroundColor(.arivaMuted)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 46), spacing: 8)], spacing: 12) {
                ForEach(arivaAccents, id: \.hex) { preset in swatch(preset) }
                VStack(spacing: 5) {
                    ColorPicker("", selection: Binding(get: { model.accentColor }, set: { model.accentHex = $0.arivaHex }),
                                supportsOpacity: false)
                        .labelsHidden()
                        .frame(width: 44, height: 44)
                    Text(model.tr("Własny", "Custom")).font(.system(size: 11)).foregroundColor(.arivaMuted)
                }
            }
            if #available(iOS 26.0, *) {
                Divider()
                Toggle(isOn: model.$liquidGlass) {
                    row(model.tr("Prawdziwe Liquid Glass", "Real Liquid Glass"), icon: nil,
                        detail: model.tr("Przyciski i pasek w oficjalnym szkle Apple.",
                                         "Buttons and tab bar use Apple's official glass."))
                }
            }
            Divider()
            row(model.tr("Przezroczystość Liquid Glass", "Liquid Glass opacity"), icon: nil,
                detail: model.tr("Reguluje przepuszczalność paneli.", "Controls how see-through the panels are."))
            ArivaSegments(options: [
                (value: "subtle", title: model.tr("Delikatne", "Subtle"), icon: nil),
                (value: "standard", title: "Standard", icon: nil),
                (value: "deep", title: model.tr("Głębokie", "Deep"), icon: nil),
            ], selection: Binding(get: { model.glassIntensity }, set: { model.glassIntensity = $0 }))
        }
        .arivaCard()
    }

    private func swatch(_ preset: (pl: String, en: String, hex: String)) -> some View {
        let selected = model.accentHex.uppercased() == preset.hex
        return Button {
            model.accentHex = preset.hex
        } label: {
            VStack(spacing: 5) {
                Circle().fill(Color(arivaHex: preset.hex))
                    .frame(width: 42, height: 42)
                    .overlay { if selected { Image(systemName: "checkmark").font(.headline).foregroundColor(.white) } }
                    .shadow(color: Color(arivaHex: preset.hex).opacity(0.35), radius: 8, y: 4)
                Text(model.isEnglish ? preset.en : preset.pl)
                    .font(.system(size: 11)).foregroundColor(.arivaMuted).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .buttonStyle(.plain)
    }

    private func row(_ title: String, icon: String?, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            if let icon { Image(systemName: icon).foregroundColor(model.accentColor) }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundColor(.arivaInk)
                Text(detail).font(.system(size: 13)).foregroundColor(.arivaMuted)
            }
        }
    }

    private var engine: some View {
        VStack(alignment: .leading, spacing: 16) {
            ArivaCardTitle(title: model.tr("Silnik Ariva i Auto-JIT", "Ariva engine and Auto-JIT"),
                           subtitle: model.tr("Domyślne zachowanie przy otwieraniu aplikacji z biblioteki.",
                                              "Default behavior when opening apps from the library."))
            if #available(iOS 17.4, *) {
                Toggle(isOn: $builtInJIT) {
                    row(model.tr("Automatyczny JIT przy starcie", "Auto-JIT on launch"), icon: nil,
                        detail: model.tr("Debugger Ariva aktywuje JIT podczas otwierania.", "Ariva's debugger enables JIT while opening."))
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(model.tr("Domyślny skrypt .js", "Default .js script")).font(.system(size: 13)).foregroundColor(.arivaMuted)
                ArivaScriptPicker(script: $script)
            }
            Divider()
            Button {
                showingMultitaskSettings = true
            } label: {
                Label(model.tr("Wielozadaniowość", "Multitask"), systemImage: "macwindow.badge.plus")
            }
            .buttonStyle(ArivaPillStyle(wide: true))
            Divider()
            Toggle(model.tr("Zwiększony limit pamięci", "Increased memory limit"), isOn: model.$increasedMemoryLimit)
                .font(.system(size: 15, weight: .medium))
        }
        .arivaCard()
    }

    private var account: some View {
        VStack(alignment: .leading, spacing: 14) {
            ArivaCardTitle(title: model.tr("Konto Apple ID", "Apple ID account"),
                           subtitle: model.tr("Do podpisywania i odświeżania aplikacji na ekranie iPhone'a.",
                                              "Used to sign and refresh apps on your Home Screen."))
            if let team = model.teamID {
                Text(model.email).font(.system(size: 15, weight: .semibold))
                Text(model.tr("Zespół: ", "Team: ") + team).font(.system(size: 13)).foregroundColor(.arivaMuted)
                Button(model.tr("Wyloguj", "Sign out"), role: .destructive) { model.logout() }
                    .buttonStyle(ArivaPillStyle())
            } else {
                TextField(model.tr("Apple ID (e-mail)", "Apple ID (email)"), text: model.$email)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .arivaField()
                SecureField(model.tr("Hasło", "Password"), text: $password).arivaField()
                Button(model.tr("Zaloguj", "Sign in")) { model.login(password: password); password = "" }
                    .buttonStyle(ArivaPillStyle(filled: true))
                    .disabled(model.email.isEmpty || password.isEmpty || model.busy != nil)
                Text(model.tr("Hasło trafia do pęku kluczy tego telefonu i do serwerów Apple. Najbezpieczniej użyć osobnego Apple ID.",
                              "The password goes to this phone's Keychain and to Apple. A separate Apple ID is safest."))
                    .font(.system(size: 12)).foregroundColor(.arivaMuted)
            }
        }
        .arivaCard()
    }

    private var device: some View {
        VStack(alignment: .leading, spacing: 14) {
            ArivaCardTitle(title: model.tr("Urządzenie i RPPairing", "Device and RPPairing"),
                           subtitle: model.tr("Połączenie tunelu WireGuard / LocalDevVPN dla debuggera JIT i podpisywania.",
                                              "WireGuard / LocalDevVPN tunnel connection for the JIT debugger and signing."))
            ArivaPairingPanel()
            Divider()
            ArivaWireGuardPanel()
            Divider()
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(model.tr("IP urządzenia", "Device IP")).font(.system(size: 12)).foregroundColor(.arivaMuted)
                    TextField("10.7.0.1", text: model.$deviceIP).keyboardType(.numbersAndPunctuation).arivaField()
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Port").font(.system(size: 12)).foregroundColor(.arivaMuted)
                    TextField("49152", value: model.$rpPort, format: .number.grouping(.never))
                        .keyboardType(.numberPad).arivaField()
                }
            }
        }
        .arivaCard()
    }

    private var signing: some View {
        VStack(alignment: .leading, spacing: 14) {
            ArivaCardTitle(title: model.tr("Podpis i odświeżanie", "Signing and refresh"))
            Toggle(model.tr("Odświeżaj w tle codziennie", "Refresh daily in background"), isOn: $backgroundRefresh)
                .font(.system(size: 15, weight: .medium))
                .onChange(of: backgroundRefresh) { _ in ArivaBackground.schedule() }
            if let status = UserDefaults.standard.string(forKey: ArivaBackground.statusKey) {
                Text(model.tr("Ostatnio: ", "Last run: ") + status).font(.system(size: 12)).foregroundColor(.arivaMuted)
            }
            Button(model.tr("Eksportuj podpis (.p12)", "Export signature (.p12)")) { model.exportP12() }
                .buttonStyle(ArivaPillStyle(wide: true))
                .disabled(model.busy != nil)
        }
        .arivaCard()
    }

    private var container: some View {
        VStack(alignment: .leading, spacing: 12) {
            ArivaCardTitle(title: model.tr("Silnik LiveContainer", "LiveContainer engine"))
            VStack(alignment: .leading, spacing: 2) {
                Text(model.tr("Grupa aplikacji: ", "App group: ") + (LCSharedUtils.appGroupID() == "Unknown" ? model.tr("BRAK", "MISSING") : "OK"))
                Text(model.tr("Zespół podpisu: ", "Signing team: ") + (LCSharedUtils.teamIdentifier() ?? "?"))
                Text(model.tr("Certyfikat w LC: ", "LC certificate: ") + (LCUtils.certificateData() == nil ? model.tr("BRAK", "MISSING") : "OK"))
            }
            .font(.system(size: 12, design: .monospaced))
            .foregroundColor(.arivaMuted)
            if sharedModel.multiLCStatus != 2 {
                Button(model.tr("Importuj podpis z ArivaStore", "Import signature from ArivaStore")) { model.importCertificateFromAriva() }
                    .buttonStyle(ArivaPillStyle(wide: true))
                    .disabled(model.busy != nil)
                Button(model.tr("Podpisz ArivaStore od nowa (naprawa)", "Re-sign ArivaStore (repair)")) { model.reinstallSelf() }
                    .buttonStyle(ArivaPillStyle(wide: true))
                    .disabled(model.busy != nil)
                HStack {
                    Button(model.tr("Tweaki", "Tweaks")) { sharedModel.selectedTab = .tweaks }
                    Spacer()
                    Button(model.tr("Źródła LC", "LC sources")) { sharedModel.selectedTab = .sources }
                    Spacer()
                    Button(model.tr("Ustawienia LC", "LC settings")) { sharedModel.selectedTab = .settings }
                }
                .font(.system(size: 14, weight: .semibold))
            }
        }
        .arivaCard()
    }

    private var advanced: some View {
        VStack(alignment: .leading, spacing: 14) {
            ArivaCardTitle(title: model.tr("Zaawansowane (Anisette)", "Advanced (Anisette)"),
                           subtitle: model.tr("Puste pola korzystają z domyślnych ustawień logowania.",
                                              "Empty fields use the default sign-in settings."))
            Group {
                TextField(model.tr("Serwer anisette (opcjonalnie)", "Anisette server (optional)"), text: model.$anisetteURL)
                TextField(model.tr("X-Mme-Client-Info (opcjonalnie)", "X-Mme-Client-Info (optional)"), text: model.$clientInfo)
                TextField(model.tr("User-Agent (opcjonalnie)", "User-Agent (optional)"), text: model.$userAgent)
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .arivaField()
            Button {
                showingLaunchLog = true
            } label: {
                Label(model.tr("Pokaż pełny log zdarzeń", "View full event log"), systemImage: "doc.text.magnifyingglass")
            }
            .buttonStyle(ArivaPillStyle(filled: true, wide: true))
            Button {
                UIPasteboard.general.string = ArivaLaunchLog.text
                model.message = model.tr("Skopiowano dziennik uruchomień.", "Launch log copied.")
            } label: {
                Label(model.tr("Kopiuj dziennik uruchomień", "Copy launch log"), systemImage: "doc.on.doc")
            }
            .buttonStyle(ArivaPillStyle(wide: true))
            Button {
                model.resetAnisetteState()
            } label: {
                Label(model.tr("Resetuj stan Anisette", "Reset Anisette state"), systemImage: "arrow.counterclockwise")
            }
            .buttonStyle(ArivaPillStyle(wide: true))
        }
        .arivaCard()
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 12) {
            ArivaCardTitle(title: model.tr("O aplikacji i podstawa technologiczna", "About and technology"))
            Text(model.tr("Ariva Store została zbudowana na bazie otwartoźródłowych projektów LiveContainer oraz StikJIT.",
                          "Ariva Store is built on the open source LiveContainer and StikJIT projects."))
                .font(.system(size: 13)).foregroundColor(.arivaMuted)
            Text(model.tr("Twórcy LiveContainer i StikJIT nie odpowiadają za ten projekt ani nie są z nim powiązani.",
                          "The LiveContainer and StikJIT authors are not responsible for or affiliated with this project."))
                .font(.system(size: 13, weight: .medium)).foregroundColor(.arivaInk)
            Text(model.tr("Wersja", "Version") + " · "
                 + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"))
                .font(.system(size: 12, design: .monospaced)).foregroundColor(.arivaMuted)
            Divider()
            link("LiveContainer",
                 model.tr("Kontener uruchamiający aplikacje iOS wewnątrz jednej podpisanej aplikacji bez limitu slotów.",
                          "Runs iOS apps inside one signed app without slot limits."),
                 "github.com/LiveContainer/LiveContainer")
            link("StikJIT",
                 model.tr("Aktywacja JIT bez komputera przez lokalny tunel RPPairing i skrypty .js.",
                          "Computer-free JIT through a local RPPairing tunnel and .js scripts."),
                 "github.com/StikDebug/StikJIT")
            link(model.tr("Ariva Store na GitHubie", "Ariva Store on GitHub"),
                 model.tr("Kod źródłowy, zgłoszenia błędów i kolejne wersje aplikacji.",
                          "Source code, bug reports and new versions."),
                 "github.com/Eksemekse-dev/ArivaStore")
        }
        .arivaCard()
    }

    @ViewBuilder
    private func link(_ title: String, _ detail: String, _ address: String) -> some View {
        if let url = URL(string: "https://" + address) {
            Link(destination: url) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(title).font(.system(size: 16, weight: .bold)).foregroundColor(.arivaInk)
                        Spacer()
                        Image(systemName: "arrow.up.right.square").foregroundColor(.arivaMuted)
                    }
                    Text(detail).font(.system(size: 13)).foregroundColor(.arivaMuted).multilineTextAlignment(.leading)
                    Text(address).font(.system(size: 12, design: .monospaced)).foregroundColor(model.accentColor)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.arivaLine) }
            }
        }
    }
}

// MARK: - Okna instalacji, certyfikatów i 2FA

@available(iOS 16.0, *)
struct ArivaTargetChoiceView: View {
    @EnvironmentObject var model: ArivaModel
    let choice: ArivaPendingTargetChoice
    @State private var toLiveContainer = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(model.tr("Miejsce instalacji", "Install destination"), selection: $toLiveContainer) {
                        Text(model.tr("Aplikacje LC", "LC Apps")).tag(true)
                        Text(model.tr("Na iPhonie", "On iPhone")).tag(false)
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text(choice.title)
                } footer: {
                    Text(toLiveContainer
                         ? model.tr("Aplikacja trafi do zakładki „Aplikacje LC”. Nie zużywa limitu aplikacji Apple ID.",
                                    "The app will be added inside ArivaStore and won't use an Apple ID app slot.")
                         : model.tr("Klasyczna instalacja na ekran główny iPhone'a przy użyciu certyfikatu Apple ID oraz WireGuard / LocalDevVPN.",
                                    "Standard installation to the iPhone Home Screen using your Apple ID certificate and WireGuard / LocalDevVPN."))
                }
            }
            .navigationTitle(model.tr("Gdzie zainstalować?", "Where to install?"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(model.tr("Anuluj", "Cancel")) { model.cancelTargetChoice(choice) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(toLiveContainer ? model.tr("Zainstaluj", "Install") : model.tr("Dalej", "Next")) {
                        if toLiveContainer {
                            model.installInLiveContainer(choice)
                        } else {
                            model.chooseIphoneInstall(choice)
                        }
                    }
                }
            }
        }
        .interactiveDismissDisabled()
    }
}

@available(iOS 16.0, *)
struct ArivaCertificateView: View {
    @EnvironmentObject var model: ArivaModel
    let request: ArivaCertificateRequest
    @State private var selected: ArivaCertificate?
    private let own = arivaOwnCertificateSerials()

    private func reply(_ serial: String?) {
        request.answer(serial)
        model.certificateChoice = nil
    }

    private func isOwn(_ certificate: ArivaCertificate) -> Bool {
        own.contains(arivaNormalizedSerial(certificate.serial))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(request.certificates) { certificate in
                        Button { selected = certificate } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(certificate.machine ?? certificate.name ?? model.tr("Certyfikat", "Certificate"))
                                Text("…\(String(certificate.serial.suffix(8)))")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                if isOwn(certificate) {
                                    Text(model.tr("Nim jest podpisana ArivaStore. Nie wybieraj go.", "ArivaStore is signed with this one. Do not select it."))
                                        .font(.caption.bold())
                                        .foregroundStyle(.red)
                                }
                            }
                        }
                    }
                } header: {
                    Text(model.tr("Limit certyfikatów", "Certificate limit"))
                } footer: {
                    Text(model.tr("Wybierz certyfikat do unieważnienia, aby zrobić miejsce na nowy. Aplikacje nim podpisane mogą przestać się otwierać, dopóki nie zainstalujesz ich ponownie.", "Choose a certificate to revoke to make room for a new one. Apps signed with it may stop opening until reinstalled."))
                }
            }
            .navigationTitle(model.tr("Certyfikaty", "Certificates"))
            .toolbar {
                Button(model.tr("Anuluj", "Cancel")) { reply(nil) }
            }
            .confirmationDialog(
                model.tr("Unieważnić ten certyfikat?", "Revoke this certificate?"),
                isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } }),
                titleVisibility: .visible,
                presenting: selected
            ) { certificate in
                Button(model.tr("Unieważnij", "Revoke"), role: .destructive) { reply(certificate.serial) }
            } message: { certificate in
                Text(isOwn(certificate)
                     ? model.tr("ArivaStore przestanie się otwierać i trzeba ją będzie zainstalować z komputera.",
                                "ArivaStore will stop opening and will need to be reinstalled from a computer.")
                     : model.tr("Tej operacji nie można cofnąć.", "This action cannot be undone."))
            }
        }
        .interactiveDismissDisabled()
    }
}

@available(iOS 16.0, *)
struct ArivaTwoFactorView: View {
    @EnvironmentObject var model: ArivaModel
    let request: ArivaTwoFactorRequest
    @State private var code = ""

    private func reply(_ value: ArivaTwoFactorReply) {
        request.answer(value)
        model.twoFactor = nil
    }

    var body: some View {
        NavigationStack {
            Form {
                if let error = request.params.lastError {
                    Text(error).foregroundStyle(.red)
                }
                Section(model.tr("Kod weryfikacyjny", "Verification code")) {
                    TextField("000000", text: $code)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                    Button(model.tr("Potwierdź", "Confirm")) { reply(.code(code.trimmingCharacters(in: .whitespaces))) }
                        .disabled(code.isEmpty)
                }
                Section(model.tr("Nie dostałeś kodu?", "Didn't get a code?")) {
                    if !request.params.unknown {
                        Button(model.tr("Wyślij ponownie", "Resend code")) { reply(.resend) }
                    }
                    if request.params.sms || request.params.unknown {
                        Button(model.tr("Wyślij na moje urządzenia Apple", "Send to my Apple devices")) { reply(.devices) }
                    }
                    ForEach(request.params.numbers) { number in
                        Button(model.tr("SMS na \(number.numberWithDialCode)", "SMS to \(number.numberWithDialCode)")) { reply(.sms(number.id)) }
                    }
                }
            }
            .navigationTitle(model.tr("Weryfikacja", "Verification"))
            .toolbar {
                Button(model.tr("Anuluj", "Cancel")) { reply(.abort) }
            }
        }
        .interactiveDismissDisabled()
    }
}


@available(iOS 16.0, *)
private struct ArivaLaunchLogSheet: View {
    @EnvironmentObject var model: ArivaModel
    @Environment(\.dismiss) private var dismiss
    @State private var logText = ArivaLaunchLog.text
    @State private var copied = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                ScrollView {
                    let content = logText.isEmpty
                        ? model.tr("Brak zapisanych zdarzeń.", "No recorded events yet.")
                        : logText
                    Text(content)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.arivaInk)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(14)
                }
                .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.horizontal)

                HStack(spacing: 10) {
                    Button {
                        UIPasteboard.general.string = logText
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
                    } label: {
                        Label(copied ? model.tr("Skopiowano", "Copied") : model.tr("Kopiuj", "Copy"),
                              systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(ArivaPillStyle(filled: true, wide: true))
                    .disabled(logText.isEmpty)

                    ShareLink(item: logText) {
                        Label(model.tr("Udostępnij", "Share"), systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(ArivaPillStyle(wide: true))
                    .disabled(logText.isEmpty)
                }
                .padding(.horizontal)
                .padding(.bottom, 12)
            }
            .padding(.top, 8)
            .navigationTitle(model.tr("Log zdarzeń", "Event log"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(model.tr("Wyczyść", "Clear"), role: .destructive) {
                        ArivaLaunchLog.clear()
                        logText = ""
                    }
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        logText = ArivaLaunchLog.text
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    Button(model.tr("Gotowe", "Done")) { dismiss() }
                }
            }
        }
        .onAppear {
            logText = ArivaLaunchLog.text
        }
    }
}
