import Foundation
import Security
import ZSignBridge

public struct ProvisioningProfile {
    public let name: String
    public let teamID: String
    public let expires: Date?
    public let deviceCount: Int?
    public let entitlements: [String: Any]

    public var applicationID: String { entitlements["application-identifier"] as? String ?? "" }

    public init(url: URL) throws {
        let data = try Data(contentsOf: url)
        // A profile is a CMS envelope around a plain XML plist.
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = try PropertyListSerialization.propertyList(
                from: data.subdata(in: start.lowerBound..<end.upperBound), options: [], format: nil) as? [String: Any]
        else { throw IPAError("This is not a provisioning profile.") }
        name = plist["Name"] as? String ?? "Unnamed profile"
        teamID = (plist["TeamIdentifier"] as? [String])?.first ?? ""
        expires = plist["ExpirationDate"] as? Date
        deviceCount = (plist["ProvisionedDevices"] as? [String])?.count
        entitlements = plist["Entitlements"] as? [String: Any] ?? [:]
    }

    public func allows(bundleID: String) -> Bool {
        let pattern = applicationID.drop { $0 != "." }.dropFirst()
        if pattern.hasSuffix("*") { return bundleID.hasPrefix(pattern.dropLast()) }
        return pattern == bundleID
    }

    /// Profile entitlements with wildcards resolved for one app.
    public func entitlements(for bundleID: String) -> [String: Any] {
        var result = entitlements
        let prefix = String(applicationID.prefix { $0 != "." })
        if !prefix.isEmpty {
            result["application-identifier"] = "\(prefix).\(bundleID)"
            if let groups = result["keychain-access-groups"] as? [String] {
                result["keychain-access-groups"] = groups.map {
                    $0 == "\(prefix).*" ? "\(prefix).\(bundleID)" : $0
                }
            }
        }
        return result
    }
}

public struct SigningIdentity {
    public var p12: URL
    public var password: String
    public var profile: URL

    public init(p12: URL, password: String, profile: URL) {
        self.p12 = p12
        self.password = password
        self.profile = profile
    }
}

public enum Signer {
    /// Older .p12 files use RC2, which the bundled OpenSSL cannot read but Apple's
    /// Security framework can. Unpack those into a DER key and certificate.
    private static func unpack(_ identity: SigningIdentity) throws -> (key: URL, certificate: URL) {
        var options: [String: Any] = [kSecImportExportPassphrase as String: identity.password]
        #if os(macOS)
        if #available(macOS 15.0, *) { options[kSecImportToMemoryOnly as String] = true }
        #endif
        var items: CFArray?
        let status = SecPKCS12Import(try Data(contentsOf: identity.p12) as CFData, options as CFDictionary, &items)
        guard status == errSecSuccess,
              let first = (items as? [[String: Any]])?.first,
              let value = first[kSecImportItemIdentity as String]
        else { throw IPAError("The .p12 could not be opened. Check the password.") }
        let secIdentity = value as! SecIdentity
        var certificate: SecCertificate?
        var key: SecKey?
        guard SecIdentityCopyCertificate(secIdentity, &certificate) == errSecSuccess, let certificate,
              SecIdentityCopyPrivateKey(secIdentity, &key) == errSecSuccess, let key,
              let keyData = SecKeyCopyExternalRepresentation(key, nil) as Data?
        else { throw IPAError("The private key in the .p12 cannot be read.") }

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let keyURL = folder.appendingPathComponent("key.der")
        let certificateURL = folder.appendingPathComponent("certificate.der")
        try keyData.write(to: keyURL, options: .completeFileProtection)
        try (SecCertificateCopyData(certificate) as Data).write(to: certificateURL)
        return (keyURL, certificateURL)
    }

    /// Runs a zsign call with the .p12 as is, then with the unpacked key if that fails.
    private static func withKey(_ identity: SigningIdentity,
                                _ call: (_ certificate: String, _ key: String) throws -> Void) throws {
        do {
            try call("", identity.p12.path)
        } catch {
            guard let files = try? unpack(identity) else { throw error }
            defer { try? FileManager.default.removeItem(at: files.key.deletingLastPathComponent()) }
            try call(files.certificate.path, files.key.path)
        }
    }

    /// Returns the certificate common name and team, or throws why they do not match.
    public static func check(_ identity: SigningIdentity) throws -> (commonName: String, teamID: String) {
        var name = [CChar](repeating: 0, count: 512)
        var team = [CChar](repeating: 0, count: 128)
        var error = [CChar](repeating: 0, count: 2048)
        try withKey(identity) { certificate, key in
            let status = zk_check_identity(certificate, key, identity.password, identity.profile.path,
                                           &name, name.count, &team, team.count, &error, error.count)
            guard status == 0 else { throw IPAError(text(error)) }
        }
        return (text(name), text(team))
    }

    /// Signs the workspace in place. A nil identity produces an ad-hoc signature.
    public static func sign(_ workspace: Workspace, identity: SigningIdentity?,
                            entitlements: [String: Any]?) throws {
        let executable = try MachOFile(url: workspace.executableURL())
        if try executable.isEncrypted() {
            throw IPAError("This app is still FairPlay encrypted (an App Store copy), so it cannot be re-signed. Use a decrypted IPA you are allowed to modify.")
        }
        var values = entitlements
        if values == nil {
            if let identity {
                values = try ProvisioningProfile(url: identity.profile).entitlements(for: workspace.info().bundleID)
            } else if let embedded = try executable.entitlements() {
                values = try PropertyListSerialization.propertyList(from: embedded, options: [], format: nil) as? [String: Any]
            }
        }
        var file: URL?
        defer { if let file { try? FileManager.default.removeItem(at: file) } }
        if let values {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".plist")
            try Plist.write(values, to: url, format: .xml)
            file = url
        }
        func run(_ certificate: String, _ key: String) throws {
            var error = [CChar](repeating: 0, count: 2048)
            let status = zk_sign(workspace.appURL.path, certificate, key, identity?.password ?? "",
                                 identity?.profile.path ?? "", file?.path ?? "", identity == nil ? 1 : 0,
                                 &error, error.count)
            guard status == 0 else { throw IPAError(text(error)) }
        }
        if let identity {
            try withKey(identity) { try run($0, $1) }
        } else {
            try run("", "")
        }
    }

    private static func text(_ buffer: [CChar]) -> String {
        String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
