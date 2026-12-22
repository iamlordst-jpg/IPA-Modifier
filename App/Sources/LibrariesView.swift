import SwiftUI
import UniformTypeIdentifiers
import IPACore

struct LibrariesView: View {
    @EnvironmentObject var model: AppModel
    let project: Project

    @State private var dylibs: [DylibReference] = []
    @State private var frameworks: [URL] = []
    @State private var importing = false
    @State private var weak = false
    @State private var selected: DylibReference?
    @State private var newPath = ""

    var body: some View {
        List {
            Section {
                Toggle("Weak load (app still opens if it is missing)", isOn: $weak)
                Button("Inject dylib or framework…") { importing = true }
            } footer: {
                Text("The file is copied into Frameworks/ and added to the main executable. Tweaks that depend on Substrate also need that framework added, with their load path pointed at it. Sign the app afterwards.")
            }
            Section("Files in Frameworks") {
                ForEach(frameworks, id: \.self) { Text($0.lastPathComponent) }
                    .onDelete { offsets in
                        let targets = offsets.map { frameworks[$0] }
                        model.attempt {
                            for target in targets {
                                if dylibs.contains(where: { $0.path.contains("/" + target.lastPathComponent) }) {
                                    throw IPAError("The executable still loads \(target.lastPathComponent). Remove or make that load command weak first.")
                                }
                                try FileManager.default.removeItem(at: target)
                            }
                        }
                    }
                if frameworks.isEmpty { Text("None").foregroundStyle(.secondary) }
            }
            Section("Libraries the executable loads") {
                ForEach(dylibs) { dylib in
                    Button {
                        newPath = dylib.path
                        selected = dylib
                    } label: {
                        VStack(alignment: .leading) {
                            Text((dylib.path as NSString).lastPathComponent)
                            Text((dylib.isWeak ? "weak · " : "") + dylib.path)
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .foregroundStyle(.primary)
                }
            }
        }
        .navigationTitle("Libraries")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: load)
        .onChange(of: model.revision) { _ in load() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item, .folder]) { result in
            guard case .success(let url) = result, let workspace = project.workspace else { return }
            let weak = weak
            model.attempt {
                let copy = try importCopy(of: url)
                try workspace.inject(copy, weak: weak)
            }
        }
        .alert("Load command", isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } })) {
            TextField("Path", text: $newPath).autocorrectionDisabled().textInputAutocapitalization(.never)
            Button("Save path") { edit { try $0.setDylib($1.path, newPath: newPath, weak: $1.isWeak) } }
            Button(selected?.isWeak == true ? "Make required" : "Make weak") {
                edit { try $0.setDylib($1.path, newPath: $1.path, weak: !$1.isWeak) }
            }
            Button("Remove", role: .destructive) { edit { try $0.removeDylib($1.path) } }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func edit(_ change: (inout MachOFile, DylibReference) throws -> Void) {
        guard let dylib = selected, let workspace = project.workspace else { return }
        model.attempt {
            let url = try workspace.executableURL()
            var binary = try MachOFile(url: url)
            if try binary.isEncrypted() { throw IPAError("The executable is encrypted and cannot be modified.") }
            try change(&binary, dylib)
            try binary.write(to: url)
        }
    }

    private func load() {
        guard let workspace = project.workspace else { return }
        frameworks = workspace.frameworks()
        dylibs = (try? MachOFile(url: workspace.executableURL()).dylibs()) ?? []
    }
}
