import Foundation

public struct DylibReference: Identifiable, Equatable {
    public var id: String { path }
    public let path: String
    public let isWeak: Bool
}

/// Reads and edits Mach-O load commands (thin and universal 64-bit binaries).
public struct MachOFile {
    public private(set) var data: Data

    private static let magic64: UInt32 = 0xfeed_facf
    private static let headerSize = 32
    private static let loadDylib: UInt32 = 0x0c
    private static let loadWeakDylib: UInt32 = 0x8000_0018
    // Every command that consumes a two-level namespace library ordinal.
    private static let ordinalCommands: Set<UInt32> = [0x0c, 0x8000_0018, 0x8000_001f, 0x20, 0x8000_0023]
    private static let segment64: UInt32 = 0x19
    private static let codeSignature: UInt32 = 0x1d
    private static let encryptionInfo64: UInt32 = 0x2c

    public init(data: Data) throws {
        self.data = Data(data)
        _ = try sliceOffsets()
    }

    public init(url: URL) throws {
        try self.init(data: Data(contentsOf: url))
    }

    public static func isMachO(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 4), head.count == 4,
              let magic = try? head.le32(0) else { return false }
        return magic == magic64 || magic == 0xbeba_feca || magic == 0xbfba_feca
    }

    public func write(to url: URL) throws {
        // Writing over the existing file keeps its executable permission.
        let permissions = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.posixPermissions]
        try data.write(to: url, options: .atomic)
        if let permissions {
            try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
        }
    }

    // MARK: Slices

    func sliceOffsets() throws -> [Int] {
        let magic = try data.be32(0)
        var offsets: [Int] = []
        if magic == 0xcafe_babe || magic == 0xcafe_babf {
            let wide = magic == 0xcafe_babf
            let count = Int(try data.be32(4))
            guard count > 0, count < 32 else { throw IPAError("Unreadable universal binary.") }
            for i in 0..<count {
                let entry = 8 + i * (wide ? 32 : 20)
                let offset = wide ? Int(truncatingIfNeeded: try data.be64(entry + 8)) : Int(try data.be32(entry + 8))
                if (try? data.le32(offset)) == Self.magic64 { offsets.append(offset) }
            }
        } else if try data.le32(0) == Self.magic64 {
            offsets = [0]
        }
        guard !offsets.isEmpty else { throw IPAError("Not a 64-bit Mach-O binary.") }
        return offsets
    }

    private func commands(at slice: Int) throws -> [Data] {
        let count = Int(try data.le32(slice + 16))
        let total = Int(try data.le32(slice + 20))
        guard slice + Self.headerSize + total <= data.count else { throw IPAError("Load commands exceed the file.") }
        var cursor = slice + Self.headerSize
        let end = cursor + total
        var result: [Data] = []
        for _ in 0..<count {
            let size = Int(try data.le32(cursor + 4))
            guard size >= 8, cursor + size <= end else { throw IPAError("Malformed load command.") }
            result.append(Data(data[cursor..<cursor + size]))
            cursor += size
        }
        return result
    }

    /// File offset (within the slice) where real content begins; load commands must end before it.
    private func contentStart(_ commands: [Data]) throws -> Int {
        var start = Int.max
        for command in commands where try command.le32(0) == Self.segment64 {
            let sections = Int(try command.le32(64))
            for s in 0..<sections {
                let offset = Int(try command.le32(72 + s * 80 + 48))
                if offset > 0 { start = min(start, offset) }
            }
        }
        guard start != Int.max else { throw IPAError("The binary has no sections.") }
        return start
    }

    private mutating func replace(_ commands: [Data], at slice: Int) throws {
        let total = commands.reduce(0) { $0 + $1.count }
        let old = Int(try data.le32(slice + 20))
        guard Self.headerSize + total <= (try contentStart(commands)) else {
            throw IPAError("There is no room left in the binary header for this change.")
        }
        var area = Data()
        commands.forEach { area.append($0) }
        if total < old { area.append(Data(count: old - total)) }
        let start = slice + Self.headerSize
        data.replaceSubrange(start..<start + area.count, with: area)
        data.setLE32(UInt32(commands.count), at: slice + 16)
        data.setLE32(UInt32(total), at: slice + 20)
    }

    // MARK: Dylibs

    private static func isDylib(_ command: Data) -> Bool {
        let type = (try? command.le32(0)) ?? 0
        return type == loadDylib || type == loadWeakDylib
    }

    private static func dylibPath(_ command: Data) -> String? {
        guard let offset = try? command.le32(8), offset < command.count else { return nil }
        let bytes = command.dropFirst(Int(offset)).prefix { $0 != 0 }
        return String(data: Data(bytes), encoding: .utf8)
    }

    private static func dylibCommand(path: String, weak: Bool) -> Data {
        var name = Data(path.utf8)
        name.append(0)
        while (24 + name.count) % 8 != 0 { name.append(0) }
        var command = Data()
        for value in [weak ? loadWeakDylib : loadDylib, UInt32(24 + name.count), 24, 2, 0, 0] {
            command.append(Data.le32Bytes(value))
        }
        command.append(name)
        return command
    }

    public func dylibs() throws -> [DylibReference] {
        try commands(at: sliceOffsets()[0]).filter(Self.isDylib).compactMap { command in
            Self.dylibPath(command).map {
                DylibReference(path: $0, isWeak: (try? command.le32(0)) == Self.loadWeakDylib)
            }
        }
    }

    public mutating func addDylib(_ path: String, weak: Bool) throws {
        guard !path.isEmpty else { throw IPAError("The library path is empty.") }
        for slice in try sliceOffsets() {
            var list = try commands(at: slice)
            if list.contains(where: { Self.isDylib($0) && Self.dylibPath($0) == path }) { continue }
            list.append(Self.dylibCommand(path: path, weak: weak))
            try replace(list, at: slice)
        }
    }

    /// Only the last library can be removed: removing an earlier one renumbers the
    /// library ordinals that symbol bindings refer to, which makes the app crash.
    public mutating func removeDylib(_ path: String) throws {
        for slice in try sliceOffsets() {
            var list = try commands(at: slice)
            guard let index = list.firstIndex(where: { Self.isDylib($0) && Self.dylibPath($0) == path }) else { continue }
            let later = list[(index + 1)...].contains { Self.ordinalCommands.contains((try? $0.le32(0)) ?? 0) }
            if later {
                throw IPAError("Other libraries are linked after this one, so removing it would break symbol binding. Make it weak or change its path instead.")
            }
            list.remove(at: index)
            try replace(list, at: slice)
        }
    }

    public mutating func setDylib(_ path: String, newPath: String, weak: Bool) throws {
        guard !newPath.isEmpty else { throw IPAError("The library path is empty.") }
        for slice in try sliceOffsets() {
            var list = try commands(at: slice)
            guard let index = list.firstIndex(where: { Self.isDylib($0) && Self.dylibPath($0) == path }) else { continue }
            var command = Self.dylibCommand(path: newPath, weak: weak)
            // Keep the original version numbers.
            command.replaceSubrange(12..<24, with: list[index][12..<24])
            list[index] = command
            try replace(list, at: slice)
        }
    }

    // MARK: Inspection

    /// True when a slice is still FairPlay encrypted (App Store download).
    public func isEncrypted() throws -> Bool {
        try sliceOffsets().contains { slice in
            try commands(at: slice).contains {
                try $0.le32(0) == Self.encryptionInfo64 && $0.le32(16) != 0
            }
        }
    }

    /// Entitlements embedded in the existing code signature, as plist data.
    public func entitlements() throws -> Data? {
        let slice = try sliceOffsets()[0]
        guard let command = try commands(at: slice).first(where: { (try? $0.le32(0)) == Self.codeSignature })
        else { return nil }
        let base = slice + Int(try command.le32(8))
        guard base + 12 <= data.count, try data.be32(base) == 0xfade_0cc0 else { return nil }
        for i in 0..<Int(min(try data.be32(base + 8), 64)) {
            guard try data.be32(base + 12 + i * 8) == 5 else { continue }
            let blob = base + Int(try data.be32(base + 16 + i * 8))
            guard try data.be32(blob) == 0xfade_7171 else { continue }
            let length = Int(try data.be32(blob + 4))
            guard length >= 8, blob + length <= data.count else { return nil }
            return Data(data[blob + 8..<blob + length])
        }
        return nil
    }

    /// Converts an address from a disassembler into an offset in this file (first slice).
    public func fileOffset(forVMAddress address: UInt64) throws -> Int? {
        let slice = try sliceOffsets()[0]
        for command in try commands(at: slice) where try command.le32(0) == Self.segment64 {
            let vmaddr = try command.le64(24)
            let fileoff = try command.le64(40)
            let filesize = try command.le64(48)
            if address >= vmaddr, address - vmaddr < filesize {
                return slice + Int(fileoff + (address - vmaddr))
            }
        }
        return nil
    }
}
