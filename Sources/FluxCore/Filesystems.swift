import Foundation

/// A file or directory found on a disk.
public struct FileEntry: Sendable, Hashable, Identifiable {
    /// Full path within the volume, with "/" between the parts.
    public var path: String
    public var name: String
    public var isDirectory: Bool
    public var size: Int
    public var modified: Date?
    /// Directory contents; nil for files.
    public var children: [FileEntry]?
    /// Where the file starts: a header block or a first cluster.
    var locator: Int

    public var id: String { path }

    /// This entry's files and those in all directories below it.
    public var allFiles: [FileEntry] {
        isDirectory ? (children ?? []).flatMap(\.allFiles) : [self]
    }
}

/// A read-only view of the files in a sector image.
public protocol DiskVolume: Sendable {
    /// Name of the filesystem, for display.
    var kind: String { get }
    var name: String { get }
    var entries: [FileEntry] { get }
    /// Problems met while walking the directories (damaged blocks and such).
    var warnings: [String] { get }
    func contents(of file: FileEntry) throws -> [UInt8]
}

extension DiskVolume {
    public var allFiles: [FileEntry] { entries.flatMap(\.allFiles) }
}

public enum Filesystems {
    /// Recognises the filesystem in a raw sector image, if it is one we know.
    public static func open(_ bytes: [UInt8]) -> DiskVolume? {
        AmigaVolume(bytes) ?? FATVolume(bytes)
    }

    public static func open(_ image: DiskImage, layout: DiskLayout) -> DiskVolume? {
        open(ImageFiles.bytes(of: image, layout: layout))
    }

    /// Writes the files below `entries` into `directory`, recreating the
    /// directory structure. Returns the number of files written.
    @discardableResult
    public static func export(
        _ entries: [FileEntry], of volume: DiskVolume, to directory: URL
    ) throws -> Int {
        var count = 0
        for entry in entries {
            let target = directory.appendingPathComponent(safeName(entry.name))
            if entry.isDirectory {
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                count += try export(entry.children ?? [], of: volume, to: target)
            } else {
                try Data(try volume.contents(of: entry)).write(to: target)
                if let modified = entry.modified {
                    try? FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: target.path)
                }
                count += 1
            }
        }
        return count
    }

    /// A name from a disk must not be able to climb out of the target folder.
    static func safeName(_ name: String) -> String {
        let cleaned = name.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        return cleaned.isEmpty || cleaned == "." || cleaned == ".." ? "_" : cleaned
    }
}

private func be32(_ bytes: [UInt8], _ offset: Int) -> Int {
    Int(bytes[offset]) << 24 | Int(bytes[offset + 1]) << 16 | Int(bytes[offset + 2]) << 8 | Int(bytes[offset + 3])
}

private func le16(_ bytes: [UInt8], _ offset: Int) -> Int {
    Int(bytes[offset]) | Int(bytes[offset + 1]) << 8
}

private func le32(_ bytes: [UInt8], _ offset: Int) -> Int {
    le16(bytes, offset) | le16(bytes, offset + 2) << 16
}

// MARK: - AmigaDOS (OFS and FFS)

/// The Amiga's native filesystem, in its "old" (OFS) and "fast" (FFS)
/// variants. Directories are hash tables of header blocks; every header
/// names its parent, its own type and the blocks holding the data.
public struct AmigaVolume: DiskVolume {
    static let blockSize = 512
    static let tableSize = 72

    public private(set) var kind = ""
    public private(set) var name = ""
    public private(set) var entries: [FileEntry] = []
    public private(set) var warnings: [String] = []
    private let bytes: [UInt8]
    private let isFFS: Bool
    private var blockCount: Int { bytes.count / Self.blockSize }

    public init?(_ bytes: [UInt8]) {
        guard bytes.count >= 4 * Self.blockSize, bytes.count % Self.blockSize == 0,
            bytes[0] == 0x44, bytes[1] == 0x4f, bytes[2] == 0x53, bytes[3] < 8  // "DOS", flags
        else { return nil }
        self.bytes = bytes
        isFFS = bytes[3] & 1 != 0

        let rootBlock = blockCount / 2
        guard let root = block(rootBlock), be32(root, 0) == 2, be32(root, 508) == 1 else { return nil }
        name = Self.string(root, 432, maxLength: 30)
        kind = L("AmigaDOS ") + (isFFS ? "FFS" : "OFS") + (bytes[3] & 2 != 0 ? L(" (international)") : "")

        var visited: Set<Int> = [rootBlock]
        entries = directory(root, path: "", visited: &visited, depth: 0)
    }

    private func block(_ number: Int) -> [UInt8]? {
        guard number > 0, number < blockCount else { return nil }
        return Array(bytes[(number * Self.blockSize)..<((number + 1) * Self.blockSize)])
    }

    /// A BCPL string: a length byte followed by the characters, in Latin-1.
    private static func string(_ block: [UInt8], _ offset: Int, maxLength: Int) -> String {
        let length = min(Int(block[offset]), maxLength)
        return String(block[(offset + 1)..<(offset + 1 + length)].map { Character(UnicodeScalar($0)) })
    }

    /// Days since 1978, minutes since midnight, and fiftieths of a second.
    private static func date(_ block: [UInt8], _ offset: Int) -> Date? {
        let days = be32(block, offset)
        let minutes = be32(block, offset + 4)
        let ticks = be32(block, offset + 8)
        guard days < 36_500, minutes < 1440, ticks < 3000 else { return nil }
        // 1978-01-01 is 252 460 800 s after the Unix epoch.
        return Date(
            timeIntervalSince1970: 252_460_800 + Double(days) * 86_400 + Double(minutes) * 60 + Double(ticks) / 50)
    }

    private mutating func directory(
        _ header: [UInt8], path: String, visited: inout Set<Int>, depth: Int
    ) -> [FileEntry] {
        var found: [FileEntry] = []
        guard depth < 32 else { return found }

        for slot in 0..<Self.tableSize {
            // Entries whose names hash alike are chained through the headers.
            var number = be32(header, 24 + slot * 4)
            while number != 0 {
                guard visited.insert(number).inserted, let entry = block(number), be32(entry, 0) == 2 else {
                    warnings.append(L("Beschädigter Verzeichniseintrag in Block \(number)"))
                    break
                }
                let name = Self.string(entry, 432, maxLength: 30)
                let entryPath = path.isEmpty ? name : path + "/" + name
                let type = Int(Int32(truncatingIfNeeded: be32(entry, 508)))
                switch type {
                case 2:
                    let children = directory(entry, path: entryPath, visited: &visited, depth: depth + 1)
                    found.append(
                        FileEntry(
                            path: entryPath, name: name, isDirectory: true, size: 0,
                            modified: Self.date(entry, 420), children: children, locator: number))
                case -3:
                    found.append(
                        FileEntry(
                            path: entryPath, name: name, isDirectory: false, size: be32(entry, 324),
                            modified: Self.date(entry, 420), children: nil, locator: number))
                default:
                    break  // links
                }
                number = be32(entry, 496)
            }
        }
        return found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public func contents(of file: FileEntry) throws -> [UInt8] {
        guard !file.isDirectory, let first = block(file.locator) else {
            throw FluxError(L("\(file.name) lässt sich nicht lesen"))
        }
        var data: [UInt8] = []
        data.reserveCapacity(file.size)
        var header = first
        var visited: Set<Int> = [file.locator]

        // The header lists up to 72 data blocks, last table slot first; longer
        // files continue in extension blocks of the same layout.
        while data.count < file.size {
            let listed = min(be32(header, 8), Self.tableSize)
            for i in 0..<listed where data.count < file.size {
                guard let dataBlock = block(be32(header, 308 - i * 4)) else {
                    throw FluxError(L("\(file.name): Datenblock liegt außerhalb der Diskette"))
                }
                let remaining = file.size - data.count
                if isFFS {
                    data += dataBlock.prefix(remaining)
                } else {
                    // OFS data blocks carry a 24-byte header with their fill.
                    let used = min(be32(dataBlock, 12), Self.blockSize - 24, remaining)
                    guard used > 0 else { throw FluxError(L("\(file.name): leerer Datenblock")) }
                    data += dataBlock[24..<(24 + used)]
                }
            }
            if data.count >= file.size { break }
            let next = be32(header, 504)
            guard listed > 0, visited.insert(next).inserted, let extensionBlock = block(next) else {
                throw FluxError(L("\(file.name): Blockliste ist unvollständig"))
            }
            header = extensionBlock
        }
        return data
    }
}

// MARK: - FAT12

/// The filesystem of PC, Atari ST and MSX floppies.
public struct FATVolume: DiskVolume {
    public let kind = "FAT12"
    public private(set) var name = ""
    public private(set) var entries: [FileEntry] = []
    public private(set) var warnings: [String] = []
    private let bytes: [UInt8]
    private let sectorSize: Int
    private let clusterSize: Int
    private let fatOffset: Int
    private let rootOffset: Int
    private let rootEntries: Int
    private let dataOffset: Int
    private let clusterCount: Int

    public init?(_ bytes: [UInt8]) {
        guard bytes.count >= 512 * 16 else { return nil }
        sectorSize = le16(bytes, 11)
        let sectorsPerCluster = Int(bytes[13])
        let reserved = le16(bytes, 14)
        let fats = Int(bytes[16])
        rootEntries = le16(bytes, 17)
        let totalSectors = le16(bytes, 19) != 0 ? le16(bytes, 19) : le32(bytes, 32)
        let sectorsPerFAT = le16(bytes, 22)
        guard [512, 1024].contains(sectorSize), sectorsPerCluster > 0,
            sectorsPerCluster & (sectorsPerCluster - 1) == 0, reserved > 0, (1...2).contains(fats),
            rootEntries > 0, rootEntries % 16 == 0, sectorsPerFAT > 0, totalSectors > 0,
            totalSectors * sectorSize <= bytes.count + 64 * sectorSize
        else { return nil }

        self.bytes = bytes
        clusterSize = sectorsPerCluster * sectorSize
        fatOffset = reserved * sectorSize
        rootOffset = fatOffset + fats * sectorsPerFAT * sectorSize
        dataOffset = rootOffset + rootEntries * 32
        guard dataOffset < bytes.count else { return nil }
        clusterCount = (min(totalSectors * sectorSize, bytes.count) - dataOffset) / clusterSize
        // More clusters than that would make it FAT16, which floppies don't use.
        guard clusterCount > 0, clusterCount < 4085 else { return nil }

        var visited: Set<Int> = []
        entries = directory(Array(bytes[rootOffset..<dataOffset]), path: "", visited: &visited, depth: 0)
    }

    private func nextCluster(_ cluster: Int) -> Int {
        let offset = fatOffset + cluster * 3 / 2
        guard offset + 1 < bytes.count else { return 0xfff }
        let pair = le16(bytes, offset)
        return cluster & 1 == 0 ? pair & 0xfff : pair >> 4
    }

    /// Follows a cluster chain and returns the data, at most `limit` bytes.
    private func chain(from first: Int, limit: Int) throws -> [UInt8] {
        var data: [UInt8] = []
        var cluster = first
        var steps = 0
        while cluster >= 2, cluster < 0xff8, data.count < limit {
            guard cluster < clusterCount + 2, steps <= clusterCount else {
                throw FluxError(L("Fehlerhafte Clusterkette"))
            }
            let start = dataOffset + (cluster - 2) * clusterSize
            data += bytes[start..<min(start + clusterSize, bytes.count)]
            cluster = nextCluster(cluster)
            steps += 1
        }
        return Array(data.prefix(limit))
    }

    /// Date and time as DOS packs them into two 16-bit words.
    private static func date(_ date: Int, _ time: Int) -> Date? {
        var parts = DateComponents()
        parts.year = 1980 + (date >> 9)
        parts.month = (date >> 5) & 15
        parts.day = date & 31
        parts.hour = time >> 11
        parts.minute = (time >> 5) & 63
        parts.second = (time & 31) * 2
        guard date != 0, (1...12).contains(parts.month!), (1...31).contains(parts.day!) else { return nil }
        return Calendar(identifier: .gregorian).date(from: parts)
    }

    /// Code page 437 differs from Latin-1 above 0x7f, but for file names the
    /// difference rarely matters; map what is unambiguous.
    private static func shortName(_ entry: ArraySlice<UInt8>) -> String {
        func text(_ part: ArraySlice<UInt8>) -> String {
            String(part.map { Character(UnicodeScalar($0)) }).trimmingCharacters(in: .whitespaces)
        }
        let start = entry.startIndex
        var base = Array(entry[start..<(start + 8)])
        if base[0] == 0x05 { base[0] = 0xe5 }
        let stem = text(base[...])
        let ext = text(entry[(start + 8)..<(start + 11)])
        return ext.isEmpty ? stem : stem + "." + ext
    }

    private mutating func directory(
        _ table: [UInt8], path: String, visited: inout Set<Int>, depth: Int
    ) -> [FileEntry] {
        var found: [FileEntry] = []
        var longName: [UInt16] = []

        for offset in stride(from: 0, to: table.count - 31, by: 32) {
            let entry = table[offset..<(offset + 32)]
            let first = table[offset]
            let attributes = table[offset + 11]
            if first == 0 { break }
            if first == 0xe5 {
                longName = []
                continue
            }
            if attributes == 0x0f {
                // Long names come in pieces of 13 UTF-16 units, last piece first.
                var piece: [UInt16] = []
                for position in [1, 3, 5, 7, 9, 14, 16, 18, 20, 22, 24, 28, 30] {
                    piece.append(UInt16(le16(table, offset + position)))
                }
                if first & 0x40 != 0 { longName = [] }
                longName = piece + longName
                continue
            }
            defer { longName = [] }
            if attributes & 0x08 != 0 {
                if depth == 0, name.isEmpty {
                    name = String(entry.prefix(11).map { Character(UnicodeScalar($0)) })
                        .trimmingCharacters(in: .whitespaces)
                }
                continue
            }

            let short = Self.shortName(entry)
            if short == "." || short == ".." { continue }
            let long = String(decoding: longName.prefix { $0 != 0 && $0 != 0xffff }, as: UTF16.self)
            let entryName = long.isEmpty ? short : long
            let entryPath = path.isEmpty ? entryName : path + "/" + entryName
            let cluster = le16(table, offset + 26)
            let modified = Self.date(le16(table, offset + 24), le16(table, offset + 22))

            if attributes & 0x10 != 0 {
                var children: [FileEntry] = []
                if depth < 32, visited.insert(cluster).inserted,
                    let sub = try? chain(from: cluster, limit: 512 * 1024)
                {
                    children = directory(sub, path: entryPath, visited: &visited, depth: depth + 1)
                } else {
                    warnings.append(L("Verzeichnis \(entryPath) ist beschädigt"))
                }
                found.append(
                    FileEntry(
                        path: entryPath, name: entryName, isDirectory: true, size: 0, modified: modified,
                        children: children, locator: cluster))
            } else {
                found.append(
                    FileEntry(
                        path: entryPath, name: entryName, isDirectory: false, size: le32(table, offset + 28),
                        modified: modified, children: nil, locator: cluster))
            }
        }
        return found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public func contents(of file: FileEntry) throws -> [UInt8] {
        guard !file.isDirectory else { throw FluxError(L("\(file.name) ist ein Verzeichnis")) }
        let data = try chain(from: file.locator, limit: file.size)
        guard data.count == file.size else { throw FluxError(L("\(file.name) ist unvollständig")) }
        return data
    }
}
