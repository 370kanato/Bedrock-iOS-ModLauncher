import Foundation

public enum ZIPCentralDirectoryPreflightError: Error, LocalizedError, Equatable, CustomStringConvertible {
    case malformedEndRecord
    case archiveFileTooLarge
    case symbolicLinkArchive
    case archiveChangedDuringRead
    case multiDiskArchive
    case zip64NotSupported
    case tooManyEntries
    case malformedCentralDirectory
    case encryptedEntry
    case unsupportedCompressionMethod(UInt16)

    public var description: String {
        switch self {
        case .malformedEndRecord: return "ZIP end-of-central-directory record is malformed"
        case .archiveFileTooLarge: return "Compressed ZIP archive exceeds the file-size limit"
        case .symbolicLinkArchive: return "ZIP archive URL must not be a symbolic link"
        case .archiveChangedDuringRead: return "ZIP archive size changed while it was being read"
        case .multiDiskArchive: return "Multi-disk ZIP archives are not supported"
        case .zip64NotSupported: return "ZIP64 archives are not supported by the current MOD package format"
        case .tooManyEntries: return "ZIP archive contains too many entries"
        case .malformedCentralDirectory: return "ZIP central directory is malformed or inconsistent"
        case .encryptedEntry: return "Encrypted ZIP entries are not supported"
        case .unsupportedCompressionMethod(let method): return "Unsupported ZIP compression method: \(method)"
        }
    }
    public var errorDescription: String? { description }
}

/// Validates raw ZIP central-directory records before ZIPFoundation iteration.
/// This is necessary because ZIPFoundation 0.9.21 omits encrypted entries from
/// its public Entry sequence rather than exposing their encryption flag.
public enum ZIPCentralDirectoryPreflight {
    private static let eocdSignature: UInt32 = 0x06054b50
    private static let centralSignature: UInt32 = 0x02014b50
    private static let localSignature: UInt32 = 0x04034b50
    private static let maxCommentLength = 65_535
    private static let fixedEOCDLength = 22
    private static let fixedCentralLength = 46
    public static let maximumArchiveFileBytes: UInt64 = 640 * 1_024 * 1_024

    public static func validate(archiveAt url: URL) throws -> Int {
        try validate(
            archiveAt: url,
            maximumEntryCount: ModArchivePreflight.maximumEntryCount,
            maximumArchiveBytes: maximumArchiveFileBytes
        )
    }

    public static func validate(
        archiveAt url: URL,
        maximumEntryCount: Int,
        maximumArchiveBytes: UInt64
    ) throws -> Int {
        let resourceValues: URLResourceValues
        do {
            resourceValues = try url.resourceValues(forKeys: [.isSymbolicLinkKey])
        } catch {
            throw ZIPCentralDirectoryPreflightError.malformedEndRecord
        }
        guard resourceValues.isSymbolicLink != true else {
            throw ZIPCentralDirectoryPreflightError.symbolicLinkArchive
        }
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let fileSize = attributes[.size] as? NSNumber,
              fileSize.uint64Value <= maximumArchiveBytes else {
            throw ZIPCentralDirectoryPreflightError.archiveFileTooLarge
        }
        let data: Data
        do {
            data = try Data(contentsOf: url, options: [.mappedIfSafe])
        } catch {
            throw ZIPCentralDirectoryPreflightError.malformedEndRecord
        }
        guard UInt64(data.count) == fileSize.uint64Value else {
            throw ZIPCentralDirectoryPreflightError.archiveChangedDuringRead
        }
        guard data.count >= fixedEOCDLength else {
            throw ZIPCentralDirectoryPreflightError.malformedEndRecord
        }

        let lowerBound = max(0, data.count - fixedEOCDLength - maxCommentLength)
        var eocdOffset: Int?
        if data.count >= fixedEOCDLength {
            for offset in stride(from: data.count - fixedEOCDLength, through: lowerBound, by: -1) {
                if readUInt32(data, offset) == eocdSignature {
                    let commentLength = Int(readUInt16(data, offset + 20))
                    if offset + fixedEOCDLength + commentLength == data.count {
                        eocdOffset = offset
                        break
                    }
                }
            }
        }
        guard let endOffset = eocdOffset else {
            throw ZIPCentralDirectoryPreflightError.malformedEndRecord
        }

        let diskNumber = readUInt16(data, endOffset + 4)
        let centralDisk = readUInt16(data, endOffset + 6)
        let entriesOnDisk = readUInt16(data, endOffset + 8)
        let totalEntries = readUInt16(data, endOffset + 10)
        let centralSize = readUInt32(data, endOffset + 12)
        let centralOffset = readUInt32(data, endOffset + 16)

        guard diskNumber == 0, centralDisk == 0, entriesOnDisk == totalEntries else {
            throw ZIPCentralDirectoryPreflightError.multiDiskArchive
        }
        guard entriesOnDisk != .max, totalEntries != .max,
              centralSize != .max, centralOffset != .max else {
            throw ZIPCentralDirectoryPreflightError.zip64NotSupported
        }
        let count = Int(totalEntries)
        guard maximumEntryCount >= 0, count <= maximumEntryCount else {
            throw ZIPCentralDirectoryPreflightError.tooManyEntries
        }

        let start = Int(centralOffset)
        let size = Int(centralSize)
        guard start >= 0, size >= 0, start <= endOffset,
              size <= endOffset - start, start + size == endOffset else {
            throw ZIPCentralDirectoryPreflightError.malformedCentralDirectory
        }

        var cursor = start
        var localRecordRanges: [Range<Int>] = []
        for _ in 0..<count {
            guard cursor <= endOffset - fixedCentralLength,
                  readUInt32(data, cursor) == centralSignature else {
                throw ZIPCentralDirectoryPreflightError.malformedCentralDirectory
            }
            let flags = readUInt16(data, cursor + 8)
            let method = readUInt16(data, cursor + 10)
            let compressedSize = readUInt32(data, cursor + 20)
            let uncompressedSize = readUInt32(data, cursor + 24)
            let nameLength = Int(readUInt16(data, cursor + 28))
            let extraLength = Int(readUInt16(data, cursor + 30))
            let commentLength = Int(readUInt16(data, cursor + 32))
            let diskStart = readUInt16(data, cursor + 34)
            let localOffsetRaw = readUInt32(data, cursor + 42)
            let (variableLength, overflowA) = nameLength.addingReportingOverflow(extraLength)
            let (fullVariableLength, overflowB) = variableLength.addingReportingOverflow(commentLength)
            guard !overflowA, !overflowB,
                  fullVariableLength <= endOffset - cursor - fixedCentralLength else {
                throw ZIPCentralDirectoryPreflightError.malformedCentralDirectory
            }
            guard compressedSize != .max, uncompressedSize != .max, localOffsetRaw != .max else {
                throw ZIPCentralDirectoryPreflightError.zip64NotSupported
            }
            guard diskStart == 0 else {
                throw ZIPCentralDirectoryPreflightError.multiDiskArchive
            }
            // Reject traditional, strong, and central-directory encrypted entries.
            guard (flags & (1 << 0)) == 0,
                  (flags & (1 << 6)) == 0,
                  (flags & (1 << 13)) == 0 else {
                throw ZIPCentralDirectoryPreflightError.encryptedEntry
            }
            guard method == 0 || method == 8 else {
                throw ZIPCentralDirectoryPreflightError.unsupportedCompressionMethod(method)
            }

            // Verify the corresponding local header agrees with the central directory.
            let localOffset = Int(localOffsetRaw)
            guard localOffset <= start, start - localOffset >= 30,
                  readUInt32(data, localOffset) == localSignature else {
                throw ZIPCentralDirectoryPreflightError.malformedCentralDirectory
            }
            let localFlags = readUInt16(data, localOffset + 6)
            let localMethod = readUInt16(data, localOffset + 8)
            let localNameLength = Int(readUInt16(data, localOffset + 26))
            let localExtraLength = Int(readUInt16(data, localOffset + 28))
            guard localFlags == flags, localMethod == method,
                  localNameLength == nameLength else {
                throw ZIPCentralDirectoryPreflightError.malformedCentralDirectory
            }
            let localNameStart = localOffset + 30
            let localDataStart = localNameStart + localNameLength + localExtraLength
            guard localDataStart <= start,
                  UInt64(compressedSize) <= UInt64(start - localDataStart),
                  data[(cursor + fixedCentralLength)..<(cursor + fixedCentralLength + nameLength)]
                    == data[localNameStart..<(localNameStart + localNameLength)] else {
                throw ZIPCentralDirectoryPreflightError.malformedCentralDirectory
            }

            let centralCRC = readUInt32(data, cursor + 16)
            let localCRC = readUInt32(data, localOffset + 14)
            let localCompressedSize = readUInt32(data, localOffset + 18)
            let localUncompressedSize = readUInt32(data, localOffset + 22)
            let usesDataDescriptor = (flags & (1 << 3)) != 0
            let recordEnd: Int
            if usesDataDescriptor {
                guard (localCRC == 0 || localCRC == centralCRC),
                      (localCompressedSize == 0 || localCompressedSize == compressedSize),
                      (localUncompressedSize == 0 || localUncompressedSize == uncompressedSize) else {
                    throw ZIPCentralDirectoryPreflightError.malformedCentralDirectory
                }
                let descriptorStart = localDataStart + Int(compressedSize)
                let descriptorCandidates = [descriptorStart + 4, descriptorStart]
                var matchedEnd: Int?
                for crcOffset in descriptorCandidates {
                    guard crcOffset >= descriptorStart,
                          crcOffset <= start - 12,
                          (crcOffset == descriptorStart ||
                           readUInt32(data, descriptorStart) == 0x08074b50) else {
                        continue
                    }
                    if readUInt32(data, crcOffset) == centralCRC,
                       readUInt32(data, crcOffset + 4) == compressedSize,
                       readUInt32(data, crcOffset + 8) == uncompressedSize {
                        matchedEnd = crcOffset + 12
                        break
                    }
                }
                guard let matchedEnd else {
                    throw ZIPCentralDirectoryPreflightError.malformedCentralDirectory
                }
                recordEnd = matchedEnd
            } else {
                guard localCRC == centralCRC,
                      localCompressedSize == compressedSize,
                      localUncompressedSize == uncompressedSize else {
                    throw ZIPCentralDirectoryPreflightError.malformedCentralDirectory
                }
                recordEnd = localDataStart + Int(compressedSize)
            }

            let localRange = localOffset..<recordEnd
            localRecordRanges.append(localRange)
            cursor += fixedCentralLength + fullVariableLength
        }
        guard cursor == endOffset else {
            throw ZIPCentralDirectoryPreflightError.malformedCentralDirectory
        }

        // Sort once and compare adjacent ranges. Checking every new range against
        // all previous ranges is quadratic and lets a valid-looking 50k-entry
        // archive consume excessive CPU during preflight.
        let sortedLocalRanges = localRecordRanges.sorted {
            $0.lowerBound < $1.lowerBound
        }
        for (previous, next) in zip(sortedLocalRanges, sortedLocalRanges.dropFirst()) {
            guard previous.upperBound <= next.lowerBound else {
                throw ZIPCentralDirectoryPreflightError.malformedCentralDirectory
            }
        }
        return count
    }

    private static func readUInt16(_ data: Data, _ offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readUInt32(_ data: Data, _ offset: Int) -> UInt32 {
        UInt32(data[offset]) |
        (UInt32(data[offset + 1]) << 8) |
        (UInt32(data[offset + 2]) << 16) |
        (UInt32(data[offset + 3]) << 24)
    }
}
