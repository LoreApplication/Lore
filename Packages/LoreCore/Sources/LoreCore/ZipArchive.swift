import Foundation

// A small, read-only zip reader for the Google Takeout download (Maps import). Pure Swift on
// Foundation: it reads the central directory, then each wanted file's bytes, stored or deflated.
// Deflate goes through `NSData.decompressed(using: .zlib)`, which is raw DEFLATE (RFC 1951),
// exactly what a zip holds. No packages, nothing written to disk.
//
// Supported: stored (0) and deflated (8) entries, ZIP64 sizes and offsets, UTF-8 or legacy names.
// Not supported: encrypted entries, archives split across files, other compression methods.

public enum ZipArchiveError: Error, Equatable {
    /// No end-of-central-directory record: not a zip (or cut short).
    case notAZip
    /// A header points outside the file or has the wrong signature.
    case corrupt
    /// A password-protected entry.
    case encrypted
    /// A compression method other than stored or deflate.
    case unsupportedCompression(UInt16)
    /// The entry would unpack to more than `ZipArchive.maxEntryBytes`.
    case tooLarge
    /// The unpacked bytes don't match the entry's size or checksum.
    case checksumMismatch
}

/// One file in the archive, as the central directory lists it.
public struct ZipEntry: Equatable, Sendable {
    /// The path inside the archive, with "/" between folders ("Takeout/Saved/Want to go.csv").
    public let path: String
    public let compressionMethod: UInt16
    public let compressedSize: UInt64
    public let uncompressedSize: UInt64
    public let crc32: UInt32
    let localHeaderOffset: UInt64
    let flags: UInt16

    /// A folder entry ("Takeout/Saved/").
    public var isDirectory: Bool { path.hasSuffix("/") }
    /// The last path component ("Want to go.csv").
    public var fileName: String { path.split(separator: "/").last.map(String.init) ?? path }
}

public struct ZipArchive {
    /// Nothing in a Saved places export comes near this; it keeps a hostile file from filling memory.
    public static let maxEntryBytes: UInt64 = 64 * 1024 * 1024

    public let entries: [ZipEntry]
    private let data: Data

    /// Reads the central directory. Throws `notAZip` for anything that isn't a zip.
    public init(data: Data) throws {
        self.data = data
        self.entries = try ZipArchive.readCentralDirectory(data)
    }

    /// The unpacked bytes of `entry`, checked against its size and CRC-32.
    public func contents(of entry: ZipEntry) throws -> Data {
        if entry.flags & 0x1 != 0 { throw ZipArchiveError.encrypted }
        guard entry.uncompressedSize <= Self.maxEntryBytes, entry.compressedSize <= Self.maxEntryBytes
        else { throw ZipArchiveError.tooLarge }
        let reader = ByteReader(data)
        let local = Int(clamping: entry.localHeaderOffset)
        guard reader.u32(local) == 0x04034b50,
              let nameLength = reader.u16(local + 26), let extraLength = reader.u16(local + 28)
        else { throw ZipArchiveError.corrupt }
        let start = local + 30 + Int(nameLength) + Int(extraLength)
        let count = Int(entry.compressedSize)
        guard start >= 0, start + count <= data.count else { throw ZipArchiveError.corrupt }
        let packed = data.subdata(in: (data.startIndex + start)..<(data.startIndex + start + count))

        let unpacked: Data
        switch entry.compressionMethod {
        case 0:
            unpacked = packed
        case 8:
            if packed.isEmpty, entry.uncompressedSize == 0 { return Data() }
            guard let out = try? (packed as NSData).decompressed(using: .zlib) as Data
            else { throw ZipArchiveError.corrupt }
            unpacked = out
        default:
            throw ZipArchiveError.unsupportedCompression(entry.compressionMethod)
        }
        guard UInt64(unpacked.count) == entry.uncompressedSize, CRC32.checksum(unpacked) == entry.crc32
        else { throw ZipArchiveError.checksumMismatch }
        return unpacked
    }

    // MARK: Central directory

    private static func readCentralDirectory(_ data: Data) throws -> [ZipEntry] {
        let reader = ByteReader(data)
        guard let eocd = findEndOfCentralDirectory(reader) else { throw ZipArchiveError.notAZip }
        guard var total = reader.u16(eocd + 10).map(UInt64.init),
              var size = reader.u32(eocd + 12).map(UInt64.init),
              var offset = reader.u32(eocd + 16).map(UInt64.init)
        else { throw ZipArchiveError.corrupt }

        // ZIP64: the real numbers are in the ZIP64 end record, found through its locator.
        if total == 0xFFFF || size == 0xFFFF_FFFF || offset == 0xFFFF_FFFF {
            let locator = eocd - 20
            if locator >= 0, reader.u32(locator) == 0x07064b50,
               let recordOffset = reader.u64(locator + 8) {
                let record = Int(clamping: recordOffset)
                guard reader.u32(record) == 0x06064b50,
                      let t = reader.u64(record + 32), let s = reader.u64(record + 40), let o = reader.u64(record + 48)
                else { throw ZipArchiveError.corrupt }
                total = t; size = s; offset = o
            }
        }
        // Not `offset + size`: the numbers come from the file, and a broken one can overflow the sum.
        let length = UInt64(data.count)
        guard size <= length, offset <= length - size else { throw ZipArchiveError.corrupt }

        var entries: [ZipEntry] = []
        var at = Int(offset)
        for _ in 0..<total {
            guard reader.u32(at) == 0x02014b50,
                  let flags = reader.u16(at + 8), let method = reader.u16(at + 10),
                  let crc = reader.u32(at + 16),
                  let packed32 = reader.u32(at + 20), let unpacked32 = reader.u32(at + 24),
                  let nameLength = reader.u16(at + 28), let extraLength = reader.u16(at + 30),
                  let commentLength = reader.u16(at + 32), let local32 = reader.u32(at + 42),
                  let nameBytes = reader.bytes(at + 46, Int(nameLength))
            else { throw ZipArchiveError.corrupt }

            var packed = UInt64(packed32), unpacked = UInt64(unpacked32), local = UInt64(local32)
            // ZIP64 extra field (0x0001): the values that were 0xFFFFFFFF, in this order.
            var extra = at + 46 + Int(nameLength)
            let extraEnd = extra + Int(extraLength)
            while extra + 4 <= extraEnd, let id = reader.u16(extra), let length = reader.u16(extra + 2) {
                if id == 0x0001 {
                    var field = extra + 4
                    if unpacked32 == 0xFFFF_FFFF, let v = reader.u64(field) { unpacked = v; field += 8 }
                    if packed32 == 0xFFFF_FFFF, let v = reader.u64(field) { packed = v; field += 8 }
                    if local32 == 0xFFFF_FFFF, let v = reader.u64(field) { local = v }
                }
                extra += 4 + Int(length)
            }

            // Bit 11: the name is UTF-8. Older tools wrote code page 437; Latin-1 is close enough
            // for the folder and file names this reads.
            let name = (flags & 0x800 != 0 ? String(data: nameBytes, encoding: .utf8) : nil)
                ?? String(data: nameBytes, encoding: .utf8)
                ?? String(data: nameBytes, encoding: .isoLatin1) ?? ""
            entries.append(ZipEntry(path: name.replacingOccurrences(of: "\\", with: "/"),
                                    compressionMethod: method, compressedSize: packed,
                                    uncompressedSize: unpacked, crc32: crc,
                                    localHeaderOffset: local, flags: flags))
            at = extraEnd + Int(commentLength)
        }
        return entries
    }

    /// The end record sits in the last 22 bytes plus up to a 64 KB comment.
    private static func findEndOfCentralDirectory(_ reader: ByteReader) -> Int? {
        let count = reader.count
        guard count >= 22 else { return nil }
        let lowest = max(0, count - 22 - 0xFFFF)
        var at = count - 22
        while at >= lowest {
            if reader.u32(at) == 0x06054b50 { return at }
            at -= 1
        }
        return nil
    }
}

/// Little-endian reads that return nil past the end instead of trapping.
private struct ByteReader {
    let data: Data
    init(_ data: Data) { self.data = data }
    var count: Int { data.count }

    func byte(_ i: Int) -> UInt8? {
        guard i >= 0, i < data.count else { return nil }
        return data[data.startIndex + i]
    }
    func u16(_ i: Int) -> UInt16? {
        guard let a = byte(i), let b = byte(i + 1) else { return nil }
        return UInt16(a) | UInt16(b) << 8
    }
    func u32(_ i: Int) -> UInt32? {
        guard let a = u16(i), let b = u16(i + 2) else { return nil }
        return UInt32(a) | UInt32(b) << 16
    }
    func u64(_ i: Int) -> UInt64? {
        guard let a = u32(i), let b = u32(i + 4) else { return nil }
        return UInt64(a) | UInt64(b) << 32
    }
    func bytes(_ i: Int, _ n: Int) -> Data? {
        guard i >= 0, n >= 0, i + n <= data.count else { return nil }
        return data.subdata(in: (data.startIndex + i)..<(data.startIndex + i + n))
    }
}

/// CRC-32 (IEEE), as zip uses.
enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            for b in raw { crc = table[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8) }
        }
        return crc ^ 0xFFFF_FFFF
    }
}
