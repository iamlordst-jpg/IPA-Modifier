import Foundation

extension Data {
    /// Bounds-checked little-endian read. `offset` is relative to the start of the data.
    func le32(_ offset: Int) throws -> UInt32 {
        guard offset >= 0, offset + 4 <= count else { throw IPAError("The binary is truncated or malformed.") }
        let i = startIndex + offset
        return UInt32(self[i]) | UInt32(self[i + 1]) << 8 | UInt32(self[i + 2]) << 16 | UInt32(self[i + 3]) << 24
    }

    func be32(_ offset: Int) throws -> UInt32 { try le32(offset).byteSwapped }

    func le64(_ offset: Int) throws -> UInt64 {
        try UInt64(le32(offset)) | UInt64(le32(offset + 4)) << 32
    }

    func be64(_ offset: Int) throws -> UInt64 {
        try UInt64(be32(offset)) << 32 | UInt64(be32(offset + 4))
    }

    mutating func setLE32(_ value: UInt32, at offset: Int) {
        for i in 0..<4 { self[startIndex + offset + i] = UInt8(truncatingIfNeeded: value >> (8 * i)) }
    }

    static func le32Bytes(_ value: UInt32) -> Data {
        var v = value.littleEndian
        return Data(bytes: &v, count: 4)
    }
}
