import SwiftUI
import PhotosUI
import IPACore

struct ProjectView: View {
    @EnvironmentObject var model: AppModel
    let project: Project

    @State private var info: AppInfo?
    @State private var encrypted = false
    @State private var photo: PhotosPickerItem?

    var body: some View {
        Form {
            if let workspace = project.workspace, info != nil {
                if encrypted {
                    Section {
                        Label("This executable is FairPlay encrypted. You can browse and edit resources, but it cannot be patched, injected or re-signed.",
                              systemImage: "lock.fill").foregroundStyle(.orange)
                    }
                }
                Section {
                    HStack {
                        AppIconView(workspace: workspace, size: 64).id(model.revision)
                        Spacer()
                        PhotosPicker("Change icon", selection: $photo, matching: .images)
                    }
                }
                Section("App") {
                    field("Name", \.name)
                    field("Bundle ID", \.bundleID)
                    field("Version", \.version)
                    field("Build", \.build)
                    field("Minimum iOS", \.minimumOS)
                    Button("Save changes") {
                        model.attempt { if let info { try workspace.apply(info) } }
                    }
                    .disabled(info == (try? workspace.info()))
                }
                Section("Tools") {
                    NavigationLink { PlistEditorView(url: workspace.infoPlistURL) } label: {
                        Label("Info.plist", systemImage: "list.bullet.rectangle")
                    }
                    NavigationLink { FileBrowserView(directory: project.contents) } label: {
                        Label("Files and assets", systemImage: "folder")
                    }
                    NavigationLink { LibrariesView(project: project) } label: {
                        Label("Dylibs and frameworks", systemImage: "puzzlepiece.extension")
                    }
                    NavigationLink { PatchView(project: project) } label: {
                        Label("Patch binary", systemImage: "bandage")
                    }
                    if let executable = try? workspace.executableURL() {
                        NavigationLink { HexView(url: executable) } label: {
                            Label("Hex editor", systemImage: "number")
                        }
                    }
                    NavigationLink { EntitlementsView(project: project) } label: {
                        Label("Entitlements", systemImage: "key")
                    }
                }
                Section {
                    NavigationLink { ExportView(project: project) } label: {
                        Label("Sign and export", systemImage: "signature")
                    }
                }
            }
        }
        .navigationTitle(info?.name ?? "App")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: load)
        .onChange(of: model.revision) { _ in load() }
        .onChange(of: photo) { item in
            guard let item else { return }
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                photo = nil
                guard let data, let image = UIImage(data: data), let workspace = project.workspace else { return }
                model.attempt {
                    try workspace.replaceIcon { try squarePNG(image, pixels: $0) }
                }
            }
        }
    }

    private func load() {
        info = try? project.workspace?.info()
        if let url = try? project.workspace?.executableURL() {
            encrypted = (try? MachOFile(url: url).isEncrypted()) ?? false
        }
    }

    private func field(_ title: String, _ path: WritableKeyPath<AppInfo, String>) -> some View {
        LabeledContent(title) {
            TextField(title, text: Binding(get: { info?[keyPath: path] ?? "" },
                                           set: { info?[keyPath: path] = $0 }))
                .multilineTextAlignment(.trailing)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
        }
    }
}

/// Aspect-fills an image into an opaque square PNG.
func squarePNG(_ image: UIImage, pixels: Int) throws -> Data {
    let side = CGFloat(pixels)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    let scale = side / min(image.size.width, image.size.height)
    let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
    return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).pngData { _ in
        image.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2,
                              width: size.width, height: size.height))
    }
}
