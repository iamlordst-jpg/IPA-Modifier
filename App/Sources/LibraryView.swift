import SwiftUI
import UniformTypeIdentifiers
import IPACore

extension UTType {
    static let ipa = UTType(importedAs: "com.apple.itunes.ipa")
}

struct LibraryView: View {
    @EnvironmentObject var model: AppModel
    @State private var importing = false

    var body: some View {
        List {
            ForEach(model.projects) { project in
                NavigationLink(value: project) { ProjectRow(project: project) }
            }
            .onDelete { offsets in offsets.map { model.projects[$0] }.forEach(model.delete) }
        }
        .overlay {
            if model.projects.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "shippingbox").font(.system(size: 48)).foregroundStyle(.secondary)
                    Text("No apps yet").font(.headline)
                    Button("Import IPA") { importing = true }.buttonStyle(.borderedProminent)
                }
            }
        }
        .navigationTitle("IPA Modifier")
        .navigationDestination(for: Project.self) { ProjectView(project: $0) }
        .toolbar {
            Button { importing = true } label: { Label("Import IPA", systemImage: "plus") }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.ipa, .zip]) { result in
            if case .success(let url) = result { model.importIPA(url) }
        }
    }
}

struct ProjectRow: View {
    let project: Project

    var body: some View {
        let workspace = project.workspace
        let info = try? workspace?.info()
        HStack(spacing: 12) {
            AppIconView(workspace: workspace, size: 48)
            VStack(alignment: .leading) {
                Text(info?.name ?? "Unknown app").font(.headline)
                Text("\(info?.bundleID ?? "") · \(info?.version ?? "")")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

struct AppIconView: View {
    let workspace: Workspace?
    let size: CGFloat

    private var image: UIImage? {
        guard let workspace, let plist = try? Plist.dictionary(workspace.infoPlistURL) else { return nil }
        let icons = plist["CFBundleIcons"] as? [String: Any]
        let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
        let names = primary?["CFBundleIconFiles"] as? [String] ?? []
        let files = workspace.contents(of: workspace.appURL).filter { file in
            file.pathExtension == "png" && names.contains { file.lastPathComponent.hasPrefix($0) }
        }
        return files.compactMap { UIImage(contentsOfFile: $0.path) }.max { $0.size.width * $0.scale < $1.size.width * $1.scale }
    }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable()
            } else {
                Image(systemName: "app.dashed").resizable().foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
    }
}
