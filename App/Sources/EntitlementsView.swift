import SwiftUI
import IPACore

struct EntitlementsView: View {
    @EnvironmentObject var model: AppModel
    let project: Project
    @State private var custom = false

    var body: some View {
        List {
            Section {
                if custom {
                    NavigationLink("Edit custom entitlements") { PlistEditorView(url: project.entitlements) }
                    Button("Discard and use defaults", role: .destructive) {
                        model.attempt { try FileManager.default.removeItem(at: project.entitlements) }
                    }
                } else {
                    Button("Start from the app's current entitlements") { create(from: nil) }
                    ForEach(model.identities) { identity in
                        Button("Start from profile (\(identity.teamID))") { create(from: identity) }
                    }
                }
            } footer: {
                Text("With no custom entitlements, signing uses the provisioning profile's (ad-hoc signing keeps the app's own). iOS refuses to install an app that asks for more than its profile grants.")
            }
        }
        .navigationTitle("Entitlements")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: load)
        .onChange(of: model.revision) { _ in load() }
    }

    private func load() {
        custom = FileManager.default.fileExists(atPath: project.entitlements.path)
    }

    private func create(from identity: StoredIdentity?) {
        model.attempt {
            guard let workspace = project.workspace else { return }
            let value: Any
            if let identity {
                value = try ProvisioningProfile(url: identity.profile).entitlements(for: workspace.info().bundleID)
            } else if let data = try MachOFile(url: workspace.executableURL()).entitlements() {
                value = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
            } else {
                value = [String: Any]()
            }
            try Plist.write(value, to: project.entitlements, format: .xml)
        }
    }
}
