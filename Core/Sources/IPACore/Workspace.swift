import Foundation
import ZIPFoundation

public struct AppInfo: Equatable {
    public var name: String
    public var bundleID: String
    public var version: String
    public var build: String
    public var minimumOS: String
    public var executable: String
}

/// An unpacked IPA on disk.
public struct Workspace {
    /// Directory holding `Payload/` and anything else that was in the archive.
    public let root: URL
    public let appURL: URL

    public var infoPlistURL: URL { appURL.appendingPathComponent("Info.plist") }
    public var frameworksURL: URL { appURL.appendingPathComponent("Frameworks", isDirectory: true) }

    public init(root: URL) throws {
        self.root = root
        let payload = root.appendingPathComponent("Payload", isDirectory: true)
        let entries = (try? FileManager.default.contentsOfDirectory(at: payload, includingPropertiesForKeys: nil)) ?? []
        guard let app = entries.first(where: { $0.pathExtension == "app" }) else {
            throw IPAError("This archive has no Payload/*.app, so it is not an IPA.")
        }
        appURL = app
    }

    /// Unpacks an IPA into `root`. ZIPFoundation rejects entries that escape the destination.
    public static func unpack(ipa: URL, into root: URL) throws -> Workspace {
        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        do {
            try manager.unzipItem(at: ipa, to: root)
            return try Workspace(root: root)
        } catch {
            try? manager.removeItem(at: root)
            throw error
        }
    }

    public func pack(to destination: URL) throws {
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.zipItem(at: root, to: destination, shouldKeepParent: false,
                                        compressionMethod: .deflate)
    }

    public func info() throws -> AppInfo {
        let plist = try Plist.dictionary(infoPlistURL)
        func string(_ key: String) -> String { plist[key] as? String ?? "" }
        let display = string("CFBundleDisplayName")
        return AppInfo(name: display.isEmpty ? string("CFBundleName") : display,
                       bundleID: string("CFBundleIdentifier"),
                       version: string("CFBundleShortVersionString"),
                       build: string("CFBundleVersion"),
                       minimumOS: string("MinimumOSVersion"),
                       executable: string("CFBundleExecutable"))
    }

    public func executableURL() throws -> URL {
        let name = try info().executable
        guard !name.isEmpty, !name.contains("/") else { throw IPAError("Info.plist has no usable CFBundleExecutable.") }
        return appURL.appendingPathComponent(name)
    }

    /// Updates name, identifier and versions. App extension identifiers follow the new prefix.
    public func apply(_ new: AppInfo) throws {
        let old = try info()
        guard !new.bundleID.isEmpty,
              new.bundleID.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") })
        else { throw IPAError("Bundle identifiers may only use letters, digits, dots and hyphens.") }

        var (value, format) = try Plist.read(infoPlistURL)
        guard var plist = value as? [String: Any] else { throw IPAError("Info.plist is not a dictionary.") }
        if new.name != old.name {
            plist["CFBundleDisplayName"] = new.name
            plist["CFBundleName"] = new.name
            removeLocalizedNames()
        }
        plist["CFBundleIdentifier"] = new.bundleID
        plist["CFBundleShortVersionString"] = new.version
        plist["CFBundleVersion"] = new.build
        if !new.minimumOS.isEmpty { plist["MinimumOSVersion"] = new.minimumOS }
        value = plist
        try Plist.write(value, to: infoPlistURL, format: format)

        if new.bundleID != old.bundleID { try renameExtensions(from: old.bundleID, to: new.bundleID) }
    }

    /// Localized InfoPlist.strings would otherwise override the new name.
    private func removeLocalizedNames() {
        for folder in contents(of: appURL) where folder.pathExtension == "lproj" {
            let url = folder.appendingPathComponent("InfoPlist.strings")
            guard var (value, format) = try? Plist.read(url), var strings = value as? [String: Any] else { continue }
            strings["CFBundleDisplayName"] = nil
            strings["CFBundleName"] = nil
            value = strings
            try? Plist.write(value, to: url, format: format)
        }
    }

    private func renameExtensions(from old: String, to new: String) throws {
        guard !old.isEmpty else { return }
        for folder in ["PlugIns", "Extensions"] {
            for bundle in contents(of: appURL.appendingPathComponent(folder)) where bundle.pathExtension == "appex" {
                let url = bundle.appendingPathComponent("Info.plist")
                var (value, format) = try Plist.read(url)
                guard var plist = value as? [String: Any], let id = plist["CFBundleIdentifier"] as? String,
                      id.hasPrefix(old + ".") else { continue }
                plist["CFBundleIdentifier"] = new + id.dropFirst(old.count)
                value = plist
                try Plist.write(value, to: url, format: format)
            }
        }
    }

    public func contents(of directory: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    // MARK: Libraries

    public func frameworks() -> [URL] { contents(of: frameworksURL) }

    /// Copies a .dylib or .framework into Frameworks/ and returns the path the loader should use.
    @discardableResult
    public func addLibrary(from source: URL) throws -> String {
        let manager = FileManager.default
        let name = source.lastPathComponent
        let loadPath: String
        if source.pathExtension == "framework" {
            let plist = try? Plist.dictionary(source.appendingPathComponent("Info.plist"))
            let binary = plist?["CFBundleExecutable"] as? String ?? source.deletingPathExtension().lastPathComponent
            guard MachOFile.isMachO(source.appendingPathComponent(binary)) else {
                throw IPAError("\(name) has no 64-bit binary named \(binary).")
            }
            loadPath = "@executable_path/Frameworks/\(name)/\(binary)"
        } else {
            guard MachOFile.isMachO(source) else { throw IPAError("\(name) is not a 64-bit Mach-O library.") }
            loadPath = "@executable_path/Frameworks/\(name)"
        }
        try manager.createDirectory(at: frameworksURL, withIntermediateDirectories: true)
        let destination = frameworksURL.appendingPathComponent(name)
        try? manager.removeItem(at: destination)
        try manager.copyItem(at: source, to: destination)
        return loadPath
    }

    /// Adds a library and makes the main executable load it.
    public func inject(_ source: URL, weak: Bool) throws {
        let executable = try executableURL()
        var binary = try MachOFile(url: executable)
        if try binary.isEncrypted() { throw IPAError("The executable is encrypted and cannot be modified.") }
        // Check the header has room before copying anything.
        try binary.addDylib("@executable_path/Frameworks/" + source.lastPathComponent
                            + (source.pathExtension == "framework" ? "/" + source.deletingPathExtension().lastPathComponent : ""),
                            weak: weak)
        binary = try MachOFile(url: executable)
        let loadPath = try addLibrary(from: source)
        try binary.addDylib(loadPath, weak: weak)
        try binary.write(to: executable)
    }

    public func removeExtensions() throws {
        for folder in ["PlugIns", "Extensions", "Watch"] {
            let url = appURL.appendingPathComponent(folder)
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        }
    }

    public var hasExtensions: Bool {
        ["PlugIns", "Extensions", "Watch"].contains { !contents(of: appURL.appendingPathComponent($0)).isEmpty }
    }

    // MARK: Icons

    /// Replaces the home screen icon. `render` returns a square PNG of the given pixel size.
    public func replaceIcon(render: (Int) throws -> Data) throws {
        let files = [("IPAModIcon60x60@2x.png", 120), ("IPAModIcon60x60@3x.png", 180),
                     ("IPAModIcon76x76@2x~ipad.png", 152), ("IPAModIcon83.5x83.5@2x~ipad.png", 167)]
        for (name, size) in files {
            try render(size).write(to: appURL.appendingPathComponent(name), options: .atomic)
        }
        var (value, format) = try Plist.read(infoPlistURL)
        guard var plist = value as? [String: Any] else { throw IPAError("Info.plist is not a dictionary.") }
        plist["CFBundleIcons"] = ["CFBundlePrimaryIcon": ["CFBundleIconFiles": ["IPAModIcon60x60"]]]
        plist["CFBundleIcons~ipad"] = ["CFBundlePrimaryIcon": ["CFBundleIconFiles":
            ["IPAModIcon60x60", "IPAModIcon76x76", "IPAModIcon83.5x83.5"]]]
        // Without this, iOS would keep using the icon compiled into Assets.car.
        plist["CFBundleIconName"] = nil
        value = plist
        try Plist.write(value, to: infoPlistURL, format: format)
    }
}
