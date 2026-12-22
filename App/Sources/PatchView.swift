import SwiftUI
import UniformTypeIdentifiers
import IPACore

struct PatchView: View {
    @EnvironmentObject var model: AppModel
    let project: Project

    private enum Mode: String, CaseIterable { case pattern = "Pattern", offset = "File offset", address = "Address" }
    private static let presets = [("NOP", "1F 20 03 D5"), ("RET", "C0 03 5F D6"),
                                  ("Return 0", "00 00 80 52 C0 03 5F D6"), ("Return 1", "20 00 80 52 C0 03 5F D6")]

    @State private var mode = Mode.pattern
    @State private var target = ""
    @State private var location = ""
    @State private var replacement = ""
    @State private var matches = 1
    @State private var importing = false

    var body: some View {
        Form {
            Section {
                TextField("File inside the app (blank = main executable)", text: $target)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                Picker("Locate by", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented)
                TextField(mode == .pattern ? "Find bytes, ?? matches any" : "Hex value, e.g. 0x1A2B0", text: $location)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                if mode == .pattern {
                    Stepper("Expected matches: \(matches)", value: $matches, in: 1...100)
                }
                TextField("Replacement bytes", text: $replacement)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                Menu("Insert ARM64 instruction") {
                    ForEach(Self.presets, id: \.0) { name, bytes in Button(name) { replacement = bytes } }
                }
            }
            Section {
                Button("Apply patch") { apply() }.disabled(location.isEmpty || replacement.isEmpty)
                Button("Import patch file (JSON)…") { importing = true }
                Button("Restore original file", role: .destructive) { restore() }
            } footer: {
                Text("A patch file is a list such as [{\"name\":\"skip check\",\"find\":\"00 00 80 52\",\"replace\":\"20 00 80 52\"}]. Either every patch applies or nothing changes. Sign the app afterwards.")
            }
        }
        .font(.system(.body, design: .monospaced))
        .navigationTitle("Patch")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            guard case .success(let url) = result else { return }
            model.attempt {
                let patches = try JSONDecoder().decode([Patch].self, from: Data(contentsOf: importCopy(of: url)))
                try run(patches)
            }
        }
    }

    /// Resolves a path inside the app bundle, refusing anything that leaves it.
    private func file(_ name: String) throws -> URL {
        guard let workspace = project.workspace else { throw IPAError("The app is missing.") }
        if name.isEmpty { return try workspace.executableURL() }
        let url = workspace.appURL.appendingPathComponent(name).standardizedFileURL.resolvingSymlinksInPath()
        let root = workspace.appURL.standardizedFileURL.resolvingSymlinksInPath().path + "/"
        guard url.path.hasPrefix(root) else { throw IPAError("\(name) is outside the app.") }
        return url
    }

    private func backup(_ url: URL) -> URL {
        let relative = url.lastPathComponent + "-" + String(url.path.components(separatedBy: ".app/").last?.hashValueStable ?? 0)
        return project.backups.appendingPathComponent(relative)
    }

    private func run(_ patches: [Patch]) throws {
        var files: [URL: Data] = [:]
        var changed = 0
        for patch in patches {
            let url = try file(patch.file ?? target)
            var data = try files[url] ?? Data(contentsOf: url)
            if MachOFile.isMachO(url), try MachOFile(data: data).isEncrypted() {
                throw IPAError("That binary is encrypted and cannot be patched.")
            }
            changed += try patch.apply(to: &data).count
            files[url] = data
        }
        try FileManager.default.createDirectory(at: project.backups, withIntermediateDirectories: true)
        for (url, data) in files {
            if !FileManager.default.fileExists(atPath: backup(url).path) {
                try FileManager.default.copyItem(at: url, to: backup(url))
            }
            let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions]
            try data.write(to: url, options: .atomic)
            if let mode { try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path) }
        }
        model.message = "Patched \(changed) location(s)."
    }

    private func apply() {
        model.attempt {
            var patch = Patch(name: "Manual patch", replace: replacement, expectedMatches: matches)
            if mode == .pattern {
                patch.find = location
            } else {
                let text = location.lowercased().replacingOccurrences(of: "0x", with: "")
                guard let value = UInt64(text, radix: 16) else { throw IPAError("Enter a hex number.") }
                if mode == .offset {
                    patch.offset = Int(exactly: value)
                } else {
                    patch.offset = try MachOFile(url: file(target)).fileOffset(forVMAddress: value)
                    if patch.offset == nil { throw IPAError("That address is not in any segment of the file.") }
                }
            }
            try run([patch])
        }
    }

    private func restore() {
        model.attempt {
            let url = try file(target)
            guard FileManager.default.fileExists(atPath: backup(url).path) else {
                throw IPAError("There is no backup for that file.")
            }
            _ = try FileManager.default.replaceItemAt(url, withItemAt: backup(url))
            model.message = "Restored. This also undoes library changes made after the first patch."
        }
    }
}

private extension String {
    /// A hash that stays the same between launches (FNV-1a), for backup file names.
    var hashValueStable: UInt64 {
        utf8.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
    }
}
