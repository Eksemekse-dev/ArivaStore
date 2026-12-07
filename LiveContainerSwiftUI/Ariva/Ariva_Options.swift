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
                    TextField("Nazwa (puste = bez zmian)", text: $options.name)
                    TextField("Bundle ID (puste = bez zmian)", text: $options.bundleID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                } header: {
                    Text(item.title)
                } footer: {
                    Text("Inne Bundle ID instaluje osobną kopię i zużywa nowe App ID. Do podanego ID dopisywany jest identyfikator zespołu.")
                }

                Section("Ikona") {
                    if let preview {
                        Image(uiImage: preview)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 64, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    PhotosPicker("Wybierz ze zdjęć", selection: $photo, matching: .images)
                }

                Section {
                    ForEach(options.dylibs, id: \.self) { Text($0) }
                        .onDelete { options.dylibs.remove(atOffsets: $0) }
                    Button("Dodaj plik .dylib") { importing = true }
                } header: {
                    Text("Wstrzykiwanie")
                } footer: {
                    Text("Dodawaj tylko biblioteki z zaufanego źródła: działają z pełnym dostępem do danych tej aplikacji. Tweaki wymagające jailbreaka nie zadziałają.")
                }

                Section {
                    Toggle("Zwiększony limit pamięci", isOn: $options.increasedMemoryLimit)
                    Toggle("Usuń rozszerzenia z IPA", isOn: Binding(
                        get: { options.removeExtensions ?? false },
                        set: { options.removeExtensions = $0 }))
                } footer: {
                    Text("Każde rozszerzenie (widżety, udostępnianie, Watch) zajmuje osobne App ID. Po usunięciu apka zużywa tylko jedno, ale te funkcje przestaną działać, a niektóre aplikacje mogą nie działać w pełni.")
                }
            }
            .navigationTitle("Instalacja")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Anuluj") { model.cancel(item) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Zainstaluj") {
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
            error = "\(name) nie jest plikiem .dylib"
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
                throw ArivaCoreError(message: "Nie można odczytać obrazu.")
            }
            try arivaWriteIcons(image, to: ArivaPaths.mods(item.ipa))
            preview = image
            options.hasIcon = true
        } catch {
            self.error = error.localizedDescription
        }
    }
}
