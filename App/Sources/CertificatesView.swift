import SwiftUI
import UniformTypeIdentifiers
import IPACore

struct CertificatesView: View {
    @EnvironmentObject var model: AppModel

    private enum Picking { case certificate, profile }

    @State private var picking = Picking.certificate
    @State private var importing = false
    @State private var certificate: URL?
    @State private var profile: URL?
    @State private var password = ""

    var body: some View {
        Form {
            Section("Add a signing identity") {
                Button(certificate?.lastPathComponent ?? "Choose certificate (.p12)") { picking = .certificate; importing = true }
                Button(profile?.lastPathComponent ?? "Choose provisioning profile") { picking = .profile; importing = true }
                SecureField("Certificate password", text: $password)
                Button("Add") { add() }.disabled(certificate == nil || profile == nil)
            }
            Section("Saved") {
                ForEach(model.identities) { identity in
                    let details = try? ProvisioningProfile(url: identity.profile)
                    VStack(alignment: .leading) {
                        Text(identity.commonName)
                        Text("\(details?.name ?? "") · team \(identity.teamID)").font(.caption)
                        if let expires = details?.expires {
                            Text("Expires \(expires.formatted(date: .abbreviated, time: .omitted))")
                                .font(.caption).foregroundStyle(expires < Date() ? .red : .secondary)
                        }
                    }
                }
                .onDelete { offsets in
                    offsets.map { model.identities[$0] }.forEach(IdentityStore.remove)
                    model.identities.remove(atOffsets: offsets)
                }
                if model.identities.isEmpty { Text("None yet").foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Certificates")
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { result in
            guard case .success(let url) = result else { return }
            model.attempt {
                let copy = try importCopy(of: url)
                if picking == .certificate { certificate = copy } else { profile = copy }
            }
        }
    }

    private func add() {
        guard let certificate, let profile else { return }
        model.attempt {
            model.identities.append(try IdentityStore.add(p12: certificate, password: password, profile: profile))
            // The temporary copies hold the private key, so remove them.
            try? FileManager.default.removeItem(at: certificate)
            try? FileManager.default.removeItem(at: profile)
            self.certificate = nil
            self.profile = nil
            password = ""
        }
    }
}
