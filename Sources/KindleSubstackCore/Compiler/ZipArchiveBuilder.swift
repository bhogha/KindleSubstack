import Foundation
import zlib

public struct ZipEntry: Sendable {
    public let path: String
    public let data: Data
    public let compress: Bool

    public init(path: String, data: Data, compress: Bool = true) {
        self.path = path
        self.data = data
        self.compress = compress
    }
}

public enum ZipArchiveError: Error, LocalizedError {
    case compressionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .compressionFailed(let path):
            return "Failed to deflate ZIP entry: \(path)"
        }
    }
}

/// Pure-Swift ZIP builder using `zlib` with exact control over uncompressed `mimetype` first entry.
public enum ZipArchiveBuilder {
    public static func build(entries: [ZipEntry]) throws -> Data {
        var archive = Data()
        var centralDirectory = Data()

        let (dosTime, dosDate) = currentDOSTimeAndDate()

        for entry in entries {
            let nameData = Data(entry.path.utf8)
            let crc = crc32Checksum(entry.data)
            let uncompressedSize = UInt32(entry.data.count)

            let payload: Data
            let method: UInt16
            if entry.compress && !entry.data.isEmpty {
                let deflated = try rawDeflate(entry.data, path: entry.path)
                if deflated.count < entry.data.count {
                    payload = deflated
                    method = 8
                } else {
                    payload = entry.data
                    method = 0
                }
            } else {
                payload = entry.data
                method = 0
            }

            let compressedSize = UInt32(payload.count)
            let localHeaderOffset = UInt32(archive.count)

            // Local file header (30 bytes + filename)
            archive.appendUInt32LE(0x04034B50)
            archive.appendUInt16LE(20) // version needed: 2.0
            archive.appendUInt16LE(0x0800) // UTF-8 filename flag
            archive.appendUInt16LE(method)
            archive.appendUInt16LE(dosTime)
            archive.appendUInt16LE(dosDate)
            archive.appendUInt32LE(crc)
            archive.appendUInt32LE(compressedSize)
            archive.appendUInt32LE(uncompressedSize)
            archive.appendUInt16LE(UInt16(nameData.count))
            archive.appendUInt16LE(0) // extra field length
            archive.append(nameData)
            archive.append(payload)

            // Central directory file header (46 bytes + filename)
            centralDirectory.appendUInt32LE(0x02014B50)
            centralDirectory.appendUInt16LE(0x031E) // Unix, ZIP 3.0
            centralDirectory.appendUInt16LE(20)
            centralDirectory.appendUInt16LE(0x0800) // UTF-8
            centralDirectory.appendUInt16LE(method)
            centralDirectory.appendUInt16LE(dosTime)
            centralDirectory.appendUInt16LE(dosDate)
            centralDirectory.appendUInt32LE(crc)
            centralDirectory.appendUInt32LE(compressedSize)
            centralDirectory.appendUInt32LE(uncompressedSize)
            centralDirectory.appendUInt16LE(UInt16(nameData.count))
            centralDirectory.appendUInt16LE(0) // extra
            centralDirectory.appendUInt16LE(0) // comment
            centralDirectory.appendUInt16LE(0) // disk number
            centralDirectory.appendUInt16LE(0) // internal attrs
            centralDirectory.appendUInt32LE(0x81A40000) // external attrs: regular file 0644
            centralDirectory.appendUInt32LE(localHeaderOffset)
            centralDirectory.append(nameData)
        }

        let centralDirOffset = UInt32(archive.count)
        let centralDirSize = UInt32(centralDirectory.count)
        archive.append(centralDirectory)

        // End of central directory record (22 bytes)
        let count = UInt16(entries.count)
        archive.appendUInt32LE(0x06054B50)
        archive.appendUInt16LE(0)
        archive.appendUInt16LE(0)
        archive.appendUInt16LE(count)
        archive.appendUInt16LE(count)
        archive.appendUInt32LE(centralDirSize)
        archive.appendUInt32LE(centralDirOffset)
        archive.appendUInt16LE(0)

        return archive
    }

    private static func crc32Checksum(_ data: Data) -> UInt32 {
        data.withUnsafeBytes { rawBuffer -> UInt32 in
            guard let ptr = rawBuffer.bindMemory(to: Bytef.self).baseAddress else { return 0 }
            let result = zlib.crc32(0, ptr, uInt(data.count))
            return UInt32(truncatingIfNeeded: result)
        }
    }

    private static func rawDeflate(_ data: Data, path: String) throws -> Data {
        var stream = z_stream()
        let initStatus = deflateInit2_(
            &stream,
            Z_DEFAULT_COMPRESSION,
            Z_DEFLATED,
            -MAX_WBITS, // raw deflate stream (no zlib header/trailer)
            MAX_MEM_LEVEL,
            Z_DEFAULT_STRATEGY,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else {
            throw ZipArchiveError.compressionFailed(path)
        }
        defer { deflateEnd(&stream) }

        var output = Data()
        let chunkSize = 16384
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        let status: Int32 = data.withUnsafeBytes { rawBuffer in
            guard let basePtr = rawBuffer.bindMemory(to: Bytef.self).baseAddress else {
                return Z_DATA_ERROR
            }
            stream.next_in = UnsafeMutablePointer(mutating: basePtr)
            stream.avail_in = uInt(data.count)

            var res: Int32 = Z_OK
            repeat {
                buffer.withUnsafeMutableBytes { outRaw in
                    let outPtr = outRaw.bindMemory(to: Bytef.self).baseAddress!
                    stream.next_out = outPtr
                    stream.avail_out = uInt(chunkSize)
                    res = deflate(&stream, Z_FINISH)
                    let written = chunkSize - Int(stream.avail_out)
                    if written > 0 {
                        output.append(outPtr, count: written)
                    }
                }
            } while stream.avail_out == 0 && res == Z_OK
            return res
        }

        guard status == Z_STREAM_END else {
            throw ZipArchiveError.compressionFailed(path)
        }
        return output
    }

    private static func currentDOSTimeAndDate() -> (UInt16, UInt16) {
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date())
        let year = max(1980, comps.year ?? 2026) - 1980
        let month = comps.month ?? 1
        let day = comps.day ?? 1
        let hour = comps.hour ?? 0
        let minute = comps.minute ?? 0
        let second = (comps.second ?? 0) / 2

        let dosTime = UInt16((hour << 11) | (minute << 5) | second)
        let dosDate = UInt16((year << 9) | (month << 5) | day)
        return (dosTime, dosDate)
    }
}

private extension Data {
    mutating func appendUInt16LE(_ value: UInt16) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }

    mutating func appendUInt32LE(_ value: UInt32) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }
}
