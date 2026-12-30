import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Pliki ikon, których oczekuje rdzeń (rozmiary w pikselach).
let arivaIconSizes: [(name: String, pixels: CGFloat)] = [
    ("ArivaIcon60x60@2x.png", 120),
    ("ArivaIcon60x60@3x.png", 180),
    ("ArivaIcon76x76@2x~ipad.png", 152),
    ("ArivaIcon83.5x83.5@2x~ipad.png", 167),
]

/// Przycina obraz do kwadratu i zapisuje nieprzezroczyste PNG.
private func arivaWriteIcons(_ image: UIImage, to folder: URL) throws {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    for icon in arivaIconSizes {
        let side = icon.pixels
        let scale = side / max(1, min(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let data = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            image.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2,
                                  width: size.width, height: size.height))
        }
        try data.write(to: folder.appendingPathComponent(icon.name), options: .atomic)
    }
}

@available(iOS 16.0, *)
struct ArivaOptionsView: View {
    @EnvironmentObject var model: ArivaModel
    let item: ArivaPendingInstall
    @State private var options: ArivaInstallOptions
    @State private var photo: PhotosPickerItem?
    @State private var preview: UIImage?
    @State private var importing = false
    @State private var error: String?

    init(item: ArivaPendingInstall, memoryLimit: Bool) {
        self.item = item
        _options = State(initialValue: ArivaInstallOptions(increasedMemoryLimit: memoryLimit))
    }

    var body: some View {
        NavigationStack {
            Form {
                if let error {
                    Text(error).foregroundStyle(.red)
                }
                Section {
                    TextField(model.tr("Nazwa (puste = bez zmian)", "Name (empty = unchanged)"), text: $options.name)
                    TextField(model.tr("Bundle ID (puste = bez zmian)", "Bundle ID (empty = unchanged)"), text: $options.bundleID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                } header: {
                    Text(item.title)
                } footer: {
                    Text(model.tr("Inne Bundle ID instaluje osobną kopię i zużywa nowe App ID. Do podanego ID dopisywany jest identyfikator zespołu.", "A different Bundle ID installs a separate copy and uses a new App ID. Your team ID is appended to the entered ID."))
                }

                Section(model.tr("Ikona", "Icon")) {
                    if let preview {
                        Image(uiImage: preview)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 64, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    PhotosPicker(model.tr("Wybierz ze zdjęć", "Choose from Photos"), selection: $photo, matching: .images)
                }

                Section {
                    ForEach(options.dylibs, id: \.self) { Text($0) }
                        .onDelete { options.dylibs.remove(atOffsets: $0) }
                    Button(model.tr("Dodaj plik .dylib", "Add .dylib file")) { importing = true }
                } header: {
                    Text(model.tr("Wstrzykiwanie", "Injection"))
                } footer: {
                    Text(model.tr("Dodawaj tylko biblioteki z zaufanego źródła: działają z pełnym dostępem do danych tej aplikacji. Tweaki wymagające jailbreaka nie zadziałają.", "Only add libraries from trusted sources: they run with full access to this app's data. Tweaks requiring a jailbreak will not work."))
                }

                Section {
                    Toggle(model.tr("Zwiększony limit pamięci", "Increased memory limit"), isOn: $options.increasedMemoryLimit)
                    Toggle("ArivaJIT (auto JIT)", isOn: Binding(get: { options.arivaJIT == true }, set: { options.arivaJIT = $0 }))
                    Toggle(model.tr("Usuń rozszerzenia z IPA", "Remove extensions from IPA"), isOn: Binding(
                        get: { options.removeExtensions ?? false },
                        set: { options.removeExtensions = $0 }))
                } footer: {
                    Text(model.tr("Każde rozszerzenie (widżety, udostępnianie, Watch) zajmuje osobne App ID. Po usunięciu apka zużywa tylko jedno, ale te funkcje przestaną działać, a niektóre aplikacje mogą nie działać w pełni.", "Each extension (widgets, share sheet, Watch) uses a separate App ID. Removing them keeps the app to one ID, but those features stop working and some apps may not function fully."))
                }
            }
            .navigationTitle(model.tr("Instalacja", "Install"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(model.tr("Anuluj", "Cancel")) { model.cancel(item) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(model.tr("Zainstaluj", "Install")) {
                        var result = options
                        result.name = result.name.trimmingCharacters(in: .whitespaces)
                        result.bundleID = result.bundleID.trimmingCharacters(in: .whitespaces)
                        model.confirm(item, options: result)
                    }
                    .disabled(model.busy != nil)
                }
            }
            .fileImporter(isPresented: $importing,
                          allowedContentTypes: [.data],
                          allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { urls.forEach(addDylib) }
            }
            .onChange(of: photo) { selected in
                Task { await setIcon(selected) }
            }
        }
        .interactiveDismissDisabled()
    }

    private func addDylib(_ url: URL) {
        let name = url.lastPathComponent
        guard url.pathExtension.lowercased() == "dylib" else {
            error = model.tr("\(name) nie jest plikiem .dylib", "\(name) is not a .dylib file")
            return
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            try data.write(to: ArivaPaths.mods(item.ipa).appendingPathComponent(name), options: .atomic)
            if !options.dylibs.contains(name) { options.dylibs.append(name) }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func setIcon(_ selected: PhotosPickerItem?) async {
        guard let selected else { return }
        do {
            guard let data = try await selected.loadTransferable(type: Data.self),
                  let image = UIImage(data: data) else {
                throw ArivaCoreError(message: model.tr("Nie można odczytać obrazu.", "Could not read image."))
            }
            try arivaWriteIcons(image, to: ArivaPaths.mods(item.ipa))
            preview = image
            options.hasIcon = true
        } catch {
            self.error = error.localizedDescription
        }
    }
}
