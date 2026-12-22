import Foundation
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
    /// Returns the certificate common name and team, or throws why they do not match.
    public static func check(_ identity: SigningIdentity) throws -> (commonName: String, teamID: String) {
        var name = [CChar](repeating: 0, count: 512)
        var team = [CChar](repeating: 0, count: 128)
        var error = [CChar](repeating: 0, count: 2048)
        let status = zk_check_identity(identity.p12.path, identity.password, identity.profile.path,
                                       &name, name.count, &team, team.count, &error, error.count)
        guard status == 0 else { throw IPAError(text(error)) }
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
        var error = [CChar](repeating: 0, count: 2048)
        let status = zk_sign(workspace.appURL.path, identity?.p12.path ?? "", identity?.password ?? "",
                             identity?.profile.path ?? "", file?.path ?? "", identity == nil ? 1 : 0,
                             &error, error.count)
        guard status == 0 else { throw IPAError(text(error)) }
    }

    private static func text(_ buffer: [CChar]) -> String {
        String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
