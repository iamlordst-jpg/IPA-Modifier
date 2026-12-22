import SwiftUI
import IPACore

struct TextEditorView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let url: URL
    var isPlist = false

    @State private var text = ""
    @State private var loaded = false

    var body: some View {
        TextEditor(text: $text)
            .font(.system(.footnote, design: .monospaced))
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .navigationTitle(url.lastPathComponent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("Save") {
                    model.attempt {
                        if isPlist {
                            // Validate, then keep the file's original binary or XML format.
                            let format = (try? Plist.read(url).format) ?? .xml
                            try Plist.write(Plist.parse(text), to: url, format: format)
                        } else {
                            try Data(text.utf8).write(to: url, options: .atomic)
                        }
                        dismiss()
                    }
                }
                .disabled(!loaded)
            }
            .onAppear {
                guard !loaded else { return }
                model.attempt {
                    if isPlist {
                        text = try Plist.xml(Plist.read(url).value)
                    } else {
                        text = try String(contentsOf: url, encoding: .utf8)
                    }
                    loaded = true
                }
            }
    }
}
