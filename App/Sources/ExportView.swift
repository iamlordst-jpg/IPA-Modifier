import SwiftUI
import IPACore

struct ExportView: View {
    @EnvironmentObject var model: AppModel
    let project: Project

    private enum Method: Hashable { case none, adHoc, identity(StoredIdentity) }

    @State private var method = Method.none
    @State private var removeExtensions = true
    @State private var hasExtensions = false
    @State private var exported: URL?
    @State private var warning: String?

    var body: some View {
        Form {
            Section {
                Picker("Signature", selection: $method) {
                    Text("Do not sign").tag(Method.none)
                    Text("Ad-hoc").tag(Method.adHoc)
                    ForEach(model.identities) { Text($0.commonName).tag(Method.identity($0)) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("Signature")
            } footer: {
                Text("Use your certificate to install on a normal iPhone. Ad-hoc only works with installers such as TrollStore. Add certificates in the Certificates tab.")
            }
            if hasExtensions {
                Section {
                    Toggle("Remove extensions and Watch app", isOn: $removeExtensions)
                } footer: {
                    Text("Extensions need their own identifiers and profiles. This signer uses one profile, so keeping them often stops installation.")
                }
            }
            if let warning {
                Section { Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            }
            Section {
                Button("Build IPA") { build() }
                if let exported {
                    ShareLink("Share \(exported.lastPathComponent)", item: exported)
                }
            }
        }
        .navigationTitle("Export")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { hasExtensions = project.workspace?.hasExtensions ?? false }
        .onChange(of: method) { _ in check(); exported = nil }
    }

    private func check() {
        warning = nil
        guard case .identity(let identity) = method,
              let info = try? project.workspace?.info(),
              let profile = try? ProvisioningProfile(url: identity.profile) else { return }
        if let expires = profile.expires, expires < Date() {
            warning = "This provisioning profile has expired."
        } else if !profile.allows(bundleID: info.bundleID) {
            warning = "The profile is for \(profile.applicationID), which does not cover \(info.bundleID). Change the bundle ID first."
        }
    }

    private func build() {
        let method = method
        let project = project
        let strip = hasExtensions && removeExtensions
        let info = try? project.workspace?.info()
        let safe = "\(info?.name ?? "App")-\(info?.version ?? "")".map { $0.isLetter || $0.isNumber || ".-_ ".contains($0) ? $0 : "-" }
        let output = project.exports.appendingPathComponent(String(safe) + ".ipa")
        exported = nil
        model.run(method == .none ? "Packing…" : "Signing and packing…", {
            // Work on a copy so the project is left as you edited it.
            let manager = FileManager.default
            let temporary = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? manager.removeItem(at: temporary) }
            try manager.copyItem(at: project.contents, to: temporary)
            let workspace = try Workspace(root: temporary)
            if strip { try workspace.removeExtensions() }
            var entitlements: [String: Any]?
            if manager.fileExists(atPath: project.entitlements.path) {
                entitlements = try Plist.dictionary(project.entitlements)
            }
            switch method {
            case .none: break
            case .adHoc: try Signer.sign(workspace, identity: nil, entitlements: entitlements)
            case .identity(let stored): try Signer.sign(workspace, identity: stored.signingIdentity, entitlements: entitlements)
            }
            try manager.createDirectory(at: project.exports, withIntermediateDirectories: true)
            try workspace.pack(to: output)
        }, then: { exported = output })
    }
}
