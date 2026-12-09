import Compression
import Foundation

enum ZipError: LocalizedError {
    case notAZip
    case corrupt
    case unsupported(String)

    var errorDescription: String? {
        switch self {
        case .notAZip:
            return "This file is not a ZIP archive."
        case .corrupt:
            return "The archive is damaged or incomplete."
        case .unsupported(let feature):
            return "This archive uses \(feature), which ReadAloud does not unpack."
        }
    }
}

/// Just enough ZIP support to read `word/document.xml` out of a `.docx`.
///
/// ZIP stores each entry as raw DEFLATE, which is what the Compression
/// framework's `COMPRESSION_ZLIB` decoder expects, so Word import needs no
/// third-party dependency.
struct ZipArchive {
    private struct Entry {
        let method: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let headerOffset: Int
    }

    private let bytes: [UInt8]
    private let entries: [String: Entry]

    init(data: Data) throws {
        let bytes = [UInt8](data)
        guard let end = Self.endOfCentralDirectory(in: bytes) else { throw ZipError.notAZip }

        let count = Int(Self.u16(bytes, end + 10))
        let directoryOffset = Int(Self.u32(bytes, end + 16))
        guard count > 0, directoryOffset > 0, directoryOffset < bytes.count else {
            throw ZipError.notAZip
        }

        var found: [String: Entry] = [:]
        var cursor = directoryOffset

        for _ in 0..<count {
            guard Self.u32(bytes, cursor) == 0x0201_4b50 else { throw ZipError.corrupt }

            let method = Self.u16(bytes, cursor + 10)
            let compressedSize = Int(Self.u32(bytes, cursor + 20))
            let uncompressedSize = Int(Self.u32(bytes, cursor + 24))
            let nameLength = Int(Self.u16(bytes, cursor + 28))
            let extraLength = Int(Self.u16(bytes, cursor + 30))
            let commentLength = Int(Self.u16(bytes, cursor + 32))
            let headerOffset = Int(Self.u32(bytes, cursor + 42))

            guard compressedSize != 0xFFFF_FFFF,
                  uncompressedSize != 0xFFFF_FFFF,
                  headerOffset < bytes.count,
                  cursor + 46 + nameLength <= bytes.count
            else {
                throw ZipError.unsupported("ZIP64 fields")
            }

            let name = String(
                decoding: bytes[(cursor + 46)..<(cursor + 46 + nameLength)],
                as: UTF8.self
            )
            found[name] = Entry(
                method: method,
                compressedSize: compressedSize,
                uncompressedSize: uncompressedSize,
                headerOffset: headerOffset
            )

            cursor += 46 + nameLength + extraLength + commentLength
        }

        self.bytes = bytes
        self.entries = found
    }

    func data(for name: String) throws -> Data? {
        guard let entry = entries[name] else { return nil }
        guard Self.u32(bytes, entry.headerOffset) == 0x0403_4b50 else { throw ZipError.corrupt }

        let nameLength = Int(Self.u16(bytes, entry.headerOffset + 26))
        let extraLength = Int(Self.u16(bytes, entry.headerOffset + 28))
        let start = entry.headerOffset + 30 + nameLength + extraLength
        guard start >= 0, start + entry.compressedSize <= bytes.count else {
            throw ZipError.corrupt
        }

        let payload = Array(bytes[start..<(start + entry.compressedSize)])
        switch entry.method {
        case 0:
            return Data(payload)
        case 8:
            return Data(try Self.inflate(payload, expectedSize: entry.uncompressedSize))
        default:
            throw ZipError.unsupported("compression method \(entry.method)")
        }
    }

    private static func inflate(_ input: [UInt8], expectedSize: Int) throws -> [UInt8] {
        guard expectedSize > 0 else { return [] }

        var output = [UInt8](repeating: 0, count: expectedSize)
        let capacity = expectedSize
        let inputCount = input.count

        let written = input.withUnsafeBytes { (source: UnsafeRawBufferPointer) -> Int in
            output.withUnsafeMutableBytes { (destination: UnsafeMutableRawBufferPointer) -> Int in
                guard let sourceBase = source.bindMemory(to: UInt8.self).baseAddress,
                      let destinationBase = destination.bindMemory(to: UInt8.self).baseAddress
                else {
                    return 0
                }

                return compression_decode_buffer(
                    destinationBase,
                    capacity,
                    sourceBase,
                    inputCount,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
        }

        guard written == expectedSize else { throw ZipError.corrupt }
        return output
    }

    private static func endOfCentralDirectory(in bytes: [UInt8]) -> Int? {
        guard bytes.count >= 22 else { return nil }

        var index = bytes.count - 22
        let earliest = max(0, index - 65_535)
        while index >= earliest {
            if u32(bytes, index) == 0x0605_4b50 {
                return index
            }
            if index == 0 { break }
            index -= 1
        }
        return nil
    }

    private static func u16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        guard offset >= 0, offset + 2 <= bytes.count else { return 0 }
        return UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private static func u32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= bytes.count else { return 0 }
        return UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }
}
