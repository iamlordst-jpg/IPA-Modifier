import Foundation
import Security
import IPACore

/// A certificate (.p12) and provisioning profile pair. The password lives in the Keychain.
struct StoredIdentity: Identifiable, Codable, Hashable {
    let id: String
    var commonName: String
    var teamID: String

    var folder: URL { IdentityStore.folder.appendingPathComponent(id, isDirectory: true) }
    var p12: URL { folder.appendingPathComponent("certificate.p12") }
    var profile: URL { folder.appendingPathComponent("profile.mobileprovision") }

    var signingIdentity: SigningIdentity {
        SigningIdentity(p12: p12, password: IdentityStore.password(for: id), profile: profile)
    }
}

enum IdentityStore {
    static let folder = URL.applicationSupportDirectory.appendingPathComponent("Identities", isDirectory: true)

    static func load() -> [StoredIdentity] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap {
            guard let data = try? Data(contentsOf: $0.appendingPathComponent("identity.json")) else { return nil }
            return try? JSONDecoder().decode(StoredIdentity.self, from: data)
        }
    }

    static func add(p12: URL, password: String, profile: URL) throws -> StoredIdentity {
        let checked = try Signer.check(SigningIdentity(p12: p12, password: password, profile: profile))
        let identity = StoredIdentity(id: UUID().uuidString, commonName: checked.commonName, teamID: checked.teamID)
        try FileManager.default.createDirectory(at: identity.folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: p12, to: identity.p12)
        try FileManager.default.copyItem(at: profile, to: identity.profile)
        try JSONEncoder().encode(identity).write(to: identity.folder.appendingPathComponent("identity.json"))
        let status = SecItemAdd(query(identity.id).merging([
            kSecValueData as String: Data(password.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]) { $1 } as CFDictionary, nil)
        guard status == errSecSuccess else {
            try? FileManager.default.removeItem(at: identity.folder)
            throw IPAError("The password could not be saved to the Keychain (\(status)).")
        }
        return identity
    }

    static func remove(_ identity: StoredIdentity) {
        SecItemDelete(query(identity.id) as CFDictionary)
        try? FileManager.default.removeItem(at: identity.folder)
    }

    static func password(for id: String) -> String {
        var result: AnyObject?
        let request = query(id).merging([kSecReturnData as String: true]) { $1 }
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    private static func query(_ id: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.iamlordst.ipamodifier.p12",
         kSecAttrAccount as String: id]
    }
}
