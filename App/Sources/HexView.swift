import SwiftUI
import IPACore

struct HexView: View {
    @EnvironmentObject var model: AppModel
    let url: URL

    private let pageSize = 512
    private let width = 8

    @State private var page = 0
    @State private var bytes = Data()
    @State private var size = 0
    @State private var offsetText = ""
    @State private var query = ""
    @State private var asText = false
    @State private var found: Int?
    @State private var editing: Int?
    @State private var editText = ""

    var body: some View {
        List {
            Section {
                HStack {
                    TextField("Go to offset (hex)", text: $offsetText)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    Button("Go") { go() }.buttonStyle(.borderless)
                }
                HStack {
                    TextField(asText ? "Find text" : "Find bytes, e.g. 1F 20 ?? D5", text: $query)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    Button("Next") { search() }.buttonStyle(.borderless)
                }
                Toggle("Search as text", isOn: $asText)
            }
            Section("Page \(page + 1) of \(max(1, (size + pageSize - 1) / pageSize))") {
                ForEach(Array(stride(from: 0, to: bytes.count, by: width)), id: \.self) { start in
                    row(start)
                }
            }
        }
        .font(.system(.footnote, design: .monospaced))
        .navigationTitle(url.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .bottomBar) {
                Button { page -= 1; load() } label: { Image(systemName: "chevron.left") }.disabled(page == 0)
                Spacer()
                Text(String(format: "0x%X of 0x%X", page * pageSize, size)).font(.caption)
                Spacer()
                Button { page += 1; load() } label: { Image(systemName: "chevron.right") }
                    .disabled((page + 1) * pageSize >= size)
            }
        }
        .onAppear(perform: load)
        .alert("Edit bytes", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField("Hex bytes", text: $editText).autocorrectionDisabled().textInputAutocapitalization(.never)
            Button("Cancel", role: .cancel) {}
            Button("Write") { write() }
        } message: {
            Text(String(format: "Overwrites starting at 0x%X. Use ?? to keep a byte.", editing ?? 0))
        }
    }

    private func row(_ start: Int) -> some View {
        let slice = bytes.dropFirst(start).prefix(width)
        let offset = page * pageSize + start
        let hex = slice.map { String(format: "%02X", $0) }.joined(separator: " ")
        let ascii = String(slice.map { (32..<127).contains($0) ? Character(UnicodeScalar($0)) : "." })
        let highlighted = found.map { $0 >= offset && $0 < offset + width } ?? false
        return Button {
            editText = hex
            editing = offset
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(String(format: "%08X", offset)).foregroundStyle(.secondary)
                HStack { Text(hex); Spacer(); Text(ascii).foregroundStyle(.secondary) }
            }
        }
        .foregroundStyle(.primary)
        .listRowBackground(highlighted ? Color.accentColor.opacity(0.25) : nil)
    }

    private func load() {
        size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        bytes = (try? HexFile.read(url, offset: page * pageSize, length: pageSize)) ?? Data()
    }

    private func go() {
        let text = offsetText.lowercased().replacingOccurrences(of: "0x", with: "")
        guard let offset = Int(text, radix: 16), offset >= 0, offset < size else {
            model.message = "That offset is outside the file."
            return
        }
        found = offset
        page = offset / pageSize
        load()
    }

    private func search() {
        model.attempt {
            guard !query.isEmpty else { return }
            let pattern = try asText ? BytePattern(literal: Data(query.utf8)) : BytePattern(query)
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            let next = pattern.matches(in: data, from: found.map { $0 + 1 } ?? 0, limit: 1).first
                ?? pattern.matches(in: data, limit: 1).first
            guard let next else { throw IPAError("No match.") }
            found = next
            page = next / pageSize
            load()
        }
    }

    private func write() {
        guard let offset = editing else { return }
        model.attempt {
            let pattern = try BytePattern(editText)
            var data = try HexFile.read(url, offset: offset, length: pattern.bytes.count)
            guard data.count == pattern.bytes.count else { throw IPAError("The edit would run past the end of the file.") }
            for (i, byte) in pattern.bytes.enumerated() { if let byte { data[data.startIndex + i] = byte } }
            try HexFile.write(url, offset: offset, bytes: data)
        }
        load()
    }
}
