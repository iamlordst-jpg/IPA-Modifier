import SwiftUI
import UniformTypeIdentifiers
import IPACore

struct FileBrowserView: View {
    @EnvironmentObject var model: AppModel
    let directory: URL

    private enum Prompt { case newFolder, rename(URL) }

    @State private var items: [URL] = []
    @State private var importing = false
    @State private var replacing: URL?
    @State private var prompt: Prompt?
    @State private var name = ""

    var body: some View {
        List {
            ForEach(items, id: \.self) { item in
                row(item)
                    .swipeActions {
                        Button("Delete", role: .destructive) {
                            model.attempt { try FileManager.default.removeItem(at: item) }
                        }
                        Button("Rename") { name = item.lastPathComponent; prompt = .rename(item) }
                    }
                    .contextMenu {
                        if !isDirectory(item) {
                            Button { replacing = item; importing = true } label: {
                                Label("Replace with file", systemImage: "arrow.triangle.2.circlepath")
                            }
                            ShareLink(item: item)
                            NavigationLink { HexView(url: item) } label: { Label("Open in hex editor", systemImage: "number") }
                        }
                    }
            }
        }
        .navigationTitle(directory.lastPathComponent == "contents" ? "Files" : directory.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Menu {
                Button("Import file") { replacing = nil; importing = true }
                Button("New folder") { name = ""; prompt = .newFolder }
            } label: { Label("Add", systemImage: "plus") }
        }
        .onAppear(perform: load)
        .onChange(of: model.revision) { _ in load() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { result in
            guard case .success(let url) = result else { return }
            model.attempt {
                let copy = try importCopy(of: url)
                let target = replacing ?? directory.appendingPathComponent(copy.lastPathComponent)
                // Keep the original permissions so replaced executables stay executable.
                let mode = (try? FileManager.default.attributesOfItem(atPath: target.path))?[.posixPermissions]
                try Data(contentsOf: copy).write(to: target, options: .atomic)
                if let mode { try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: target.path) }
            }
        }
        .alert("Name", isPresented: Binding(get: { prompt != nil }, set: { if !$0 { prompt = nil } })) {
            TextField("Name", text: $name).autocorrectionDisabled().textInputAutocapitalization(.never)
            Button("Cancel", role: .cancel) {}
            Button("OK") { commit() }
        }
    }

    @ViewBuilder private func row(_ item: URL) -> some View {
        let type = UTType(filenameExtension: item.pathExtension)
        if isLink(item) {
            Label(item.lastPathComponent, systemImage: "link")
        } else if isDirectory(item) {
            NavigationLink { FileBrowserView(directory: item) } label: {
                Label(item.lastPathComponent, systemImage: "folder.fill")
            }
        } else if ["plist", "strings", "entitlements"].contains(item.pathExtension),
                  (try? Plist.read(item)) != nil {
            NavigationLink { PlistEditorView(url: item) } label: {
                Label(item.lastPathComponent, systemImage: "list.bullet.rectangle")
            }
        } else if type?.conforms(to: .image) == true {
            NavigationLink { ImageFileView(url: item) } label: {
                Label(item.lastPathComponent, systemImage: "photo")
            }
        } else if type?.conforms(to: .text) == true || ["json", "js", "html", "css", "txt", "xml"].contains(item.pathExtension) {
            NavigationLink { TextEditorView(url: item) } label: {
                Label(item.lastPathComponent, systemImage: "doc.text")
            }
        } else {
            NavigationLink { HexView(url: item) } label: {
                Label(item.lastPathComponent, systemImage: "doc")
            }
        }
    }

    private func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    private func isLink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
    }

    private func load() {
        items = ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [])
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    private func commit() {
        guard let prompt else { return }
        model.attempt {
            guard !name.isEmpty, !name.contains("/"), name != ".", name != ".." else {
                throw IPAError("That is not a valid file name.")
            }
            let target = directory.appendingPathComponent(name)
            switch prompt {
            case .newFolder: try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
            case .rename(let source): try FileManager.default.moveItem(at: source, to: target)
            }
        }
    }
}
