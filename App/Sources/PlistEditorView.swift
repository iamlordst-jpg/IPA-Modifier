import SwiftUI
import IPACore

enum PlistKind: String, CaseIterable, Identifiable {
    case string = "String", integer = "Integer", real = "Real", boolean = "Boolean"
    case date = "Date", data = "Data", array = "Array", dictionary = "Dictionary"
    var id: String { rawValue }

    static func of(_ value: Any) -> PlistKind {
        if value is [String: Any] { return .dictionary }
        if value is [Any] { return .array }
        if value is String { return .string }
        if value is Date { return .date }
        if value is Data { return .data }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return .boolean }
            return CFNumberIsFloatType(number) ? .real : .integer
        }
        return .string
    }

    func parse(_ text: String) throws -> Any {
        switch self {
        case .string: return text
        case .integer: if let v = Int(text) { return v }
        case .real: if let v = Double(text) { return v }
        case .boolean: return ["true", "yes", "1"].contains(text.lowercased())
        case .date:
            if text.isEmpty { return Date() }
            if let v = ISO8601DateFormatter().date(from: text) { return v }
        case .data: if let v = Data(base64Encoded: text) { return v }
        case .array: return [Any]()
        case .dictionary: return [String: Any]()
        }
        throw IPAError("“\(text)” is not a valid \(rawValue.lowercased()).")
    }

    static func text(_ value: Any) -> String {
        switch of(value) {
        case .dictionary: return "\((value as? [String: Any])?.count ?? 0) keys"
        case .array: return "\((value as? [Any])?.count ?? 0) items"
        case .boolean: return (value as? Bool) == true ? "true" : "false"
        case .date: return ISO8601DateFormatter().string(from: value as? Date ?? Date())
        case .data: return (value as? Data)?.base64EncodedString() ?? ""
        default: return "\(value)"
        }
    }
}

/// A step into a plist: a dictionary key or an array index.
enum PlistStep: Hashable {
    case key(String)
    case index(Int)
}

/// Returns `root` with the value at `path` replaced, or removed when `value` is nil.
func plistSetting(_ root: Any, _ path: ArraySlice<PlistStep>, _ value: Any?) -> Any {
    guard let step = path.first else { return value ?? root }
    let rest = path.dropFirst()
    switch step {
    case .key(let key):
        var dictionary = root as? [String: Any] ?? [:]
        if rest.isEmpty { dictionary[key] = value }
        else if let child = dictionary[key] { dictionary[key] = plistSetting(child, rest, value) }
        return dictionary
    case .index(let index):
        var array = root as? [Any] ?? []
        if rest.isEmpty {
            if index == array.count, let value { array.append(value) }
            else if array.indices.contains(index) {
                if let value { array[index] = value } else { array.remove(at: index) }
            }
        } else if array.indices.contains(index) {
            array[index] = plistSetting(array[index], rest, value)
        }
        return array
    }
}

struct PlistEditorView: View {
    @EnvironmentObject var model: AppModel
    let url: URL
    var path: [PlistStep] = []

    @State private var node: Any?
    @State private var editing: PlistStep?
    @State private var adding = false
    @State private var key = ""
    @State private var text = ""
    @State private var kind = PlistKind.string

    private var rows: [(step: PlistStep, value: Any)] {
        if let dictionary = node as? [String: Any] {
            return dictionary.keys.sorted().map { (.key($0), dictionary[$0]!) }
        }
        return (node as? [Any] ?? []).enumerated().map { (.index($0.offset), $0.element) }
    }

    var body: some View {
        List {
            ForEach(rows, id: \.step) { row in
                let type = PlistKind.of(row.value)
                if type == .dictionary || type == .array {
                    NavigationLink { PlistEditorView(url: url, path: path + [row.step]) } label: { label(row) }
                } else {
                    Button {
                        kind = type
                        text = PlistKind.text(row.value)
                        editing = row.step
                    } label: { label(row) }.foregroundStyle(.primary)
                }
            }
            .onDelete { offsets in
                let current = rows
                for offset in offsets.sorted(by: >) { change(current[offset].step, nil) }
            }
        }
        .navigationTitle(path.last.map(title) ?? url.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if path.isEmpty {
                NavigationLink("XML") { TextEditorView(url: url, isPlist: true) }
            }
            Button {
                key = ""; text = ""; kind = .string; adding = true
            } label: { Label("Add", systemImage: "plus") }
        }
        .onAppear(perform: load)
        .onChange(of: model.revision) { _ in load() }
        .alert("Edit value", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField("Value", text: $text).autocorrectionDisabled().textInputAutocapitalization(.never)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                if let step = editing { model.attempt { try save(step, kind.parse(text)) } }
            }
        } message: {
            Text("\(editing.map(title) ?? "") (\(kind.rawValue))")
        }
        .sheet(isPresented: $adding) { addSheet }
    }

    private var addSheet: some View {
        NavigationStack {
            Form {
                if node is [String: Any] {
                    TextField("Key", text: $key).autocorrectionDisabled().textInputAutocapitalization(.never)
                }
                Picker("Type", selection: $kind) {
                    ForEach(PlistKind.allCases) { Text($0.rawValue).tag($0) }
                }
                if kind != .array && kind != .dictionary {
                    TextField("Value", text: $text).autocorrectionDisabled().textInputAutocapitalization(.never)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { adding = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        adding = false
                        let step: PlistStep = node is [String: Any] ? .key(key) : .index(rows.count)
                        model.attempt { try save(step, kind.parse(text)) }
                    }
                    .disabled(node is [String: Any] && key.isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func label(_ row: (step: PlistStep, value: Any)) -> some View {
        VStack(alignment: .leading) {
            Text(title(row.step))
            Text(PlistKind.text(row.value)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
    }

    private func title(_ step: PlistStep) -> String {
        switch step {
        case .key(let key): return key
        case .index(let index): return "Item \(index)"
        }
    }

    private func load() {
        var value: Any? = try? Plist.read(url).value
        for step in path {
            switch step {
            case .key(let key): value = (value as? [String: Any])?[key]
            case .index(let index):
                let array = value as? [Any] ?? []
                value = array.indices.contains(index) ? array[index] : nil
            }
        }
        node = value
    }

    private func save(_ step: PlistStep, _ value: Any?) throws {
        let (root, format) = try Plist.read(url)
        try Plist.write(plistSetting(root, ArraySlice(path + [step]), value), to: url, format: format)
    }

    private func change(_ step: PlistStep, _ value: Any?) {
        model.attempt { try save(step, value) }
    }
}
