import Foundation

/// A byte pattern such as "1F 20 ?? D5", where ?? matches any byte.
public struct BytePattern: Equatable {
    public let bytes: [UInt8?]

    public init(_ text: String) throws {
        let cleaned = text.filter { !$0.isWhitespace }
        guard !cleaned.isEmpty, cleaned.count % 2 == 0 else {
            throw IPAError("Enter whole bytes, for example 1F 20 03 D5.")
        }
        var result: [UInt8?] = []
        var index = cleaned.startIndex
        while index < cleaned.endIndex {
            let next = cleaned.index(index, offsetBy: 2)
            let pair = cleaned[index..<next]
            if pair == "??" {
                result.append(nil)
            } else if pair.allSatisfy(\.isHexDigit), let value = UInt8(pair, radix: 16) {
                result.append(value)
            } else {
                throw IPAError("“\(pair)” is not a hex byte.")
            }
            index = next
        }
        bytes = result
    }

    public init(literal: Data) { bytes = literal.map { $0 } }

    public func matches(in data: Data, from start: Int = 0, limit: Int = 1000) -> [Int] {
        guard !bytes.isEmpty, start >= 0, data.count >= bytes.count, start <= data.count - bytes.count else { return [] }
        return data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) -> [Int] in
            var found: [Int] = []
            var offset = start
            while offset <= buffer.count - bytes.count, found.count < limit {
                var matched = true
                for (i, expected) in bytes.enumerated() where expected != nil && buffer[offset + i] != expected {
                    matched = false
                    break
                }
                if matched { found.append(offset) }
                offset += 1
            }
            return found
        }
    }
}

/// One patch. Either `find` (all matches must equal `expectedMatches`) or `offset` locates it.
public struct Patch: Codable, Identifiable, Equatable {
    public var id = UUID()
    public var name: String
    public var file: String?
    public var find: String?
    public var offset: Int?
    public var replace: String
    public var expectedMatches: Int?

    public init(name: String, file: String? = nil, find: String? = nil, offset: Int? = nil,
                replace: String, expectedMatches: Int? = nil) {
        self.name = name
        self.file = file
        self.find = find
        self.offset = offset
        self.replace = replace
        self.expectedMatches = expectedMatches
    }

    private enum CodingKeys: String, CodingKey { case name, file, find, offset, replace, expectedMatches }

    /// Applies the patch in memory and returns the offsets that changed.
    @discardableResult
    public func apply(to data: inout Data) throws -> [Int] {
        let replacement = try BytePattern(replace)
        let offsets: [Int]
        if let find, !find.isEmpty {
            let pattern = try BytePattern(find)
            guard pattern.bytes.count == replacement.bytes.count else {
                throw IPAError("\(name): find and replace must be the same length.")
            }
            offsets = pattern.matches(in: data)
            let expected = expectedMatches ?? 1
            guard offsets.count == expected else {
                throw IPAError("\(name): expected \(expected) match(es), found \(offsets.count). Nothing was changed.")
            }
        } else if let offset {
            guard offset >= 0, offset <= data.count - replacement.bytes.count else {
                throw IPAError("\(name): the offset is outside the file.")
            }
            offsets = [offset]
        } else {
            throw IPAError("\(name): give either a pattern or an offset.")
        }
        for start in offsets {
            for (i, byte) in replacement.bytes.enumerated() {
                if let byte { data[data.startIndex + start + i] = byte }
            }
        }
        return offsets
    }
}

public enum HexFile {
    public static func read(_ url: URL, offset: Int, length: Int) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(max(0, offset)))
        return try handle.read(upToCount: length) ?? Data()
    }

    /// Overwrites bytes in place; the file never changes size.
    public static func write(_ url: URL, offset: Int, bytes: Data) throws {
        let size = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int ?? 0
        guard offset >= 0, offset + bytes.count <= size else { throw IPAError("The edit would run past the end of the file.") }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(offset))
        try handle.write(contentsOf: bytes)
    }
}
