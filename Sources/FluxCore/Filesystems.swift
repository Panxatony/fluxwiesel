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

    /// The entry with this path, if there is one. Case is not told apart,
    /// as on the filesystems themselves.
    public func entry(at path: String) -> FileEntry? {
        var level = entries
        var found: FileEntry?
        for part in path.split(separator: "/") {
            // An exact match first: an Amiga disk that isn't "international"
            // tells ä from Ä.
            guard
                let next = level.first(where: { $0.name == part })
                    ?? level.first(where: { $0.name.caseInsensitiveCompare(part) == .orderedSame })
            else { return nil }
            found = next
            level = next.children ?? []
        }
        return found
    }
}

/// A volume whose files can be changed. Nothing is changed in place: every
/// change gives a new volume with its own image, so the one before stays
/// whole, to go back to or to compare with.
public protocol EditableVolume: DiskVolume {
    /// The sector image this volume describes.
    var bytes: [UInt8] { get }
    /// Room left for file data.
    var freeBytes: Int { get }
    /// Why this particular volume can't be changed; nil if it can.
    var changeObstacle: String? { get }
    /// `directory` is where the new entry goes; nil is the root.
    func addingFile(named name: String, data: [UInt8], modified: Date, in directory: FileEntry?) throws -> Self
    func addingDirectory(named name: String, modified: Date, in directory: FileEntry?) throws -> Self
    /// Removes a file, or a directory with everything in it.
    func deleting(_ entry: FileEntry) throws -> Self
}

/// What came of copying files from a disk to the Mac.
public struct ExportResult: Sendable {
    public var written = 0
    /// Files that could not be read, with the reason.
    public var failed: [(path: String, reason: String)] = []

    /// A message naming the files left out, or nil if there are none.
    public var failureDescription: String? {
        guard !failed.isEmpty else { return nil }
        let shown = failed.prefix(10).map { "\($0.path) (\($0.reason))" }.joined(separator: "\n")
        return L("\(failed.count) Dateien ließen sich nicht lesen und fehlen:") + "\n" + shown
            + (failed.count > 10 ? "\n…" : "")
    }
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
    /// directory structure. A file that is damaged on the disk is left out
    /// and named in the result; the others are still copied.
    @discardableResult
    public static func export(
        _ entries: [FileEntry], of volume: DiskVolume, to directory: URL
    ) throws -> ExportResult {
        var result = ExportResult()
        for entry in entries {
            let target = directory.appendingPathComponent(safeName(entry.name))
            if entry.isDirectory {
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                let below = try export(entry.children ?? [], of: volume, to: target)
                result.written += below.written
                result.failed += below.failed
            } else {
                let contents: [UInt8]
                do {
                    contents = try volume.contents(of: entry)
                } catch {
                    result.failed.append((entry.path, error.localizedDescription))
                    continue
                }
                try Data(contents).write(to: target)
                if let modified = entry.modified {
                    try? FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: target.path)
                }
                result.written += 1
            }
        }
        return result
    }

    /// A name from a disk must not be able to climb out of the target folder.
    static func safeName(_ name: String) -> String {
        let cleaned = String(name.map { "/:\0".contains($0) ? "_" : $0 })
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
    public let bytes: [UInt8]
    private let isFFS: Bool
    private var obstacle: Obstacle?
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
        obstacle = findObstacle()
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
        // The Amiga keeps local time and knows no time zones.
        var parts = DateComponents()
        parts.year = 1978
        parts.month = 1
        parts.day = 1 + days
        parts.hour = minutes / 60
        parts.minute = minutes % 60
        parts.second = ticks / 50
        return Calendar(identifier: .gregorian).date(from: parts)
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
        // The size comes from the disk and may be damaged.
        data.reserveCapacity(min(file.size, bytes.count))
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

// MARK: - AmigaDOS, changing

extension AmigaVolume: EditableVolume {
    /// Kept as a case, not as text, so that the text follows the language.
    private enum Obstacle {
        case directoryCache, longNames, damaged, bitmap
    }

    public var changeObstacle: String? {
        switch obstacle {
        case nil: nil
        case .directoryCache: L("AmigaDOS-Disketten mit Verzeichnis-Cache werden nicht verändert")
        case .longNames: L("AmigaDOS-Disketten mit langen Dateinamen werden nicht verändert")
        case .damaged: L("Das Dateisystem ist beschädigt und wird deshalb nicht verändert")
        case .bitmap: L("Die Belegungstabelle der Diskette stimmt nicht; sie wird deshalb nicht verändert")
        }
    }

    /// The largest file that still fits. Every 72 data blocks need one more
    /// block that lists them; for the first 72 that is the file header.
    public var freeBytes: Int {
        guard obstacle == nil else { return 0 }
        let editor = Editor(volume: self)
        let free = (2..<blockCount).count { editor.isFree($0) }
        return (free - (free + Self.tableSize) / (Self.tableSize + 1)) * editor.payload
    }

    /// AmigaDOS trusts the bitmap when it allocates, and so does the editor.
    /// It must therefore be right first: a block in use but marked free would
    /// be overwritten. The reverse, blocks marked used that belong to no file,
    /// is left alone; some disks keep data there on purpose.
    private func findObstacle() -> Obstacle? {
        if bytes[3] & 4 != 0 { return bytes[3] & 2 != 0 ? .longNames : .directoryCache }
        guard warnings.isEmpty else { return .damaged }
        let editor = Editor(volume: self)
        guard editor.isSealed(editor.root) else { return .damaged }

        var used: Set<Int> = [editor.root]
        guard editor.long(editor.root, 312) == 0xffff_ffff,
            editor.bitmap.allSatisfy({ (2..<blockCount).contains($0) && used.insert($0).inserted && editor.isSealed($0) })
        else { return .bitmap }
        do {
            for entry in try editor.headers(in: editor.root) { try editor.collect(entry, into: &used) }
        } catch {
            return .damaged
        }
        return used.contains(where: editor.isFree) ? .bitmap : nil
    }

    public func addingFile(
        named name: String, data: [UInt8], modified: Date, in directory: FileEntry?
    ) throws -> AmigaVolume {
        try changed { editor in
            let parent = try header(of: directory)
            let name = try editor.newName(name, in: parent)
            let header = try editor.store(data)
            editor.finish(header, type: -3, name: name, date: modified, in: parent)
        }
    }

    public func addingDirectory(named name: String, modified: Date, in directory: FileEntry?) throws -> AmigaVolume {
        try changed { editor in
            let parent = try header(of: directory)
            let name = try editor.newName(name, in: parent)
            let header = try editor.allocate(1)[0]
            editor.finish(header, type: 2, name: name, date: modified, in: parent)
        }
    }

    public func deleting(_ entry: FileEntry) throws -> AmigaVolume {
        try changed { editor in
            guard let current = self.entry(at: entry.path), current.locator == entry.locator else {
                throw FluxError(L("\(entry.path) wurde auf dem Datenträger nicht gefunden"))
            }
            // A hard link elsewhere would be left pointing at free blocks.
            guard try !editor.involvesLinks(entry.locator) else {
                throw FluxError(L("\(entry.path) ist mit Links verbunden und wird deshalb nicht gelöscht"))
            }
            var blocks: Set<Int> = []
            try editor.collect(entry.locator, into: &blocks)
            try editor.unlink(entry.locator)
            blocks.forEach { editor.setFree($0, true) }
        }
    }

    /// The header block of a directory as it is on this volume now.
    private func header(of directory: FileEntry?) throws -> Int {
        guard let directory else { return blockCount / 2 }
        guard directory.isDirectory else { throw FluxError(L("\(directory.name) ist kein Verzeichnis")) }
        guard let current = entry(at: directory.path), current.locator == directory.locator else {
            throw FluxError(L("\(directory.path) wurde auf dem Datenträger nicht gefunden"))
        }
        return current.locator
    }

    /// Applies a change to a copy of the image and reads the result afresh,
    /// so that what comes back is what a reader will see.
    private func changed(_ change: (inout Editor) throws -> Void) throws -> AmigaVolume {
        if let changeObstacle { throw FluxError(changeObstacle) }
        var editor = Editor(volume: self)
        try change(&editor)
        editor.bitmap.forEach { editor.seal($0) }
        guard let result = AmigaVolume(editor.bytes), result.obstacle == nil else {
            throw FluxError(L("Die Änderung hätte das Dateisystem unlesbar gemacht"))
        }
        return result
    }

    /// Works on a copy of the image. Layout after Laurent Clévy's "The .ADF
    /// (Amiga Disk File) format FAQ".
    private struct Editor {
        let isFFS: Bool
        let isInternational: Bool
        let blockCount: Int
        let root: Int
        /// The blocks that say which blocks are free.
        let bitmap: [Int]
        var bytes: [UInt8]

        /// Blocks one bitmap block accounts for: all but its checksum.
        private static let bitsPerBlock = 127 * 32

        /// File data in one block; OFS keeps a header in each.
        var payload: Int { isFFS ? blockSize : blockSize - 24 }

        init(volume: AmigaVolume) {
            bytes = volume.bytes
            isFFS = volume.isFFS
            isInternational = volume.bytes[3] & 2 != 0
            blockCount = volume.blockCount
            root = volume.blockCount / 2
            // The root block has room for 25, far more than a floppy needs.
            let needed = min((volume.blockCount - 2 + Self.bitsPerBlock - 1) / Self.bitsPerBlock, 25)
            let start = volume.blockCount / 2 * blockSize + 316
            bitmap = (0..<needed).map { be32(volume.bytes, start + $0 * 4) }
        }

        // MARK: Blocks

        func long(_ block: Int, _ offset: Int) -> Int { be32(bytes, block * blockSize + offset) }

        mutating func setLong(_ block: Int, _ offset: Int, _ value: Int) {
            for byte in 0..<4 {
                bytes[block * blockSize + offset + byte] = UInt8(truncatingIfNeeded: value >> (24 - 8 * byte))
            }
        }

        /// The 128 words of a block with a checksum add up to zero.
        private func sum(_ block: Int) -> UInt32 {
            stride(from: 0, to: blockSize, by: 4).reduce(0) { $0 &+ UInt32(long(block, $1)) }
        }

        func isSealed(_ block: Int) -> Bool { sum(block) == 0 }

        /// Sets the checksum, which bitmap blocks keep in another place.
        mutating func seal(_ block: Int) {
            let offset = bitmap.contains(block) ? 0 : 20
            setLong(block, offset, 0)
            setLong(block, offset, Int(0 &- sum(block)))
        }

        private func bit(_ block: Int) -> (block: Int, offset: Int, mask: Int) {
            // Counting starts after the two boot blocks.
            let (page, index) = (block - 2).quotientAndRemainder(dividingBy: Self.bitsPerBlock)
            return (bitmap[page], 4 + index / 32 * 4, 1 << (index % 32))
        }

        func isFree(_ block: Int) -> Bool {
            let bit = bit(block)
            return long(bit.block, bit.offset) & bit.mask != 0
        }

        mutating func setFree(_ block: Int, _ free: Bool) {
            let bit = bit(block)
            let old = long(bit.block, bit.offset)
            setLong(bit.block, bit.offset, free ? old | bit.mask : old & ~bit.mask)
        }

        /// Takes free blocks, emptied. Like AmigaDOS it begins behind the root
        /// block, in the middle of the disk, to keep the head's ways short.
        mutating func allocate(_ count: Int) throws -> [Int] {
            let free = (Array((root + 1)..<blockCount) + Array(2..<root)).filter(isFree)
            let blocks = Array(free.prefix(count))
            guard blocks.count == count else {
                throw FluxError(L("Auf dem Datenträger ist nicht genug Platz"))
            }
            for block in blocks {
                setFree(block, false)
                bytes.replaceSubrange(
                    (block * blockSize)..<((block + 1) * blockSize), with: repeatElement(0, count: blockSize))
            }
            return blocks
        }

        // MARK: Reading the structure

        private func damaged(_ block: Int) -> FluxError {
            FluxError(L("Beschädigter Verzeichniseintrag in Block \(block)"))
        }

        /// Signed, because files count below zero and directories above.
        private func type(_ header: Int) -> Int { Int(Int32(truncatingIfNeeded: long(header, 508))) }

        /// The headers of all entries of a directory, links included.
        func headers(in directory: Int) throws -> [Int] {
            var found: [Int] = []
            for slot in 0..<tableSize {
                var header = long(directory, 24 + slot * 4)
                while header != 0 {
                    guard (2..<blockCount).contains(header), found.count < blockCount, long(header, 0) == 2,
                        long(header, 4) == header, long(header, 500) == directory, isSealed(header)
                    else { throw damaged(header) }
                    found.append(header)
                    header = long(header, 496)
                }
            }
            return found
        }

        /// Adds every block an entry occupies, for a directory with all that
        /// is in it. A block met twice means that something is wrong.
        func collect(_ header: Int, into blocks: inout Set<Int>) throws {
            func add(_ block: Int) throws {
                guard (2..<blockCount).contains(block), blocks.insert(block).inserted else { throw damaged(header) }
            }
            try add(header)
            switch type(header) {
            case 2:
                for entry in try headers(in: header) { try collect(entry, into: &blocks) }
            case -3:
                var list = header
                while true {
                    let listed = long(list, 8)
                    guard listed <= tableSize else { throw damaged(header) }
                    for index in 0..<listed { try add(long(list, 308 - index * 4)) }
                    list = long(list, 504)
                    if list == 0 { break }
                    try add(list)
                    guard long(list, 0) == 16, isSealed(list) else { throw damaged(header) }
                }
            case 3, 4, -4:
                break  // links have no blocks of their own
            default:
                throw damaged(header)
            }
        }

        /// Whether an entry, or one below it, is a link or has links to it.
        func involvesLinks(_ header: Int) throws -> Bool {
            if [3, 4, -4].contains(type(header)) || long(header, 472) != 0 { return true }
            return try type(header) == 2 && headers(in: header).contains { try involvesLinks($0) }
        }

        // MARK: Names

        /// Upper case as the filesystem sees it. The accented letters were
        /// left out until the "international" mode came along.
        private func folded(_ name: [UInt8]) -> [UInt8] {
            name.map { char in
                let isLower = (0x61...0x7a).contains(char)
                    || isInternational && (0xe0...0xfe).contains(char) && char != 0xf7
                return isLower ? char - 32 : char
            }
        }

        private func name(of header: Int) -> [UInt8] {
            let start = header * blockSize + 432
            return Array(bytes[(start + 1)..<(start + 1 + min(Int(bytes[start]), 30))])
        }

        /// Checks a new name and returns it in Latin-1.
        func newName(_ name: String, in directory: Int) throws -> [UInt8] {
            // The Mac hands out ä as a and two dots.
            let scalars = name.precomposedStringWithCanonicalMapping.unicodeScalars
            let isPrintable = scalars.allSatisfy { (0x20...0x7e).contains($0.value) || (0xa0...0xff).contains($0.value) }
            guard (1...30).contains(scalars.count), isPrintable, !scalars.contains("/"), !scalars.contains(":") else {
                throw FluxError(
                    L("„\(name)“ passt nicht in einen AmigaDOS-Namen: höchstens 30 Zeichen aus dem westeuropäischen Zeichensatz, ohne Schrägstrich und Doppelpunkt"))
            }
            let latin = scalars.map { UInt8($0.value) }
            guard try !headers(in: directory).contains(where: { folded(self.name(of: $0)) == folded(latin) }) else {
                throw FluxError(L("„\(name)“ gibt es dort schon"))
            }
            return latin
        }

        /// Where in the hash table of a directory a name belongs.
        private func slot(for name: [UInt8]) -> Int {
            folded(name).reduce(name.count) { ($0 * 13 + Int($1)) & 0x7ff } % tableSize
        }

        // MARK: Writing the structure

        /// Writes a file's data and the blocks that list it; returns the
        /// header, which `finish` completes.
        mutating func store(_ data: [UInt8]) throws -> Int {
            let pieces = (data.count + payload - 1) / payload
            let lists = max((pieces + tableSize - 1) / tableSize, 1)
            let blocks = try allocate(pieces + lists)
            let header = blocks[0]
            // Each list block is followed by the data blocks it names.
            let dataBlocks = blocks.indices.filter { $0 % (tableSize + 1) != 0 }.map { blocks[$0] }

            for (piece, block) in dataBlocks.enumerated() {
                let content = data[(piece * payload)..<min((piece + 1) * payload, data.count)]
                let start = block * blockSize + blockSize - payload
                bytes.replaceSubrange(start..<(start + content.count), with: content)
                guard !isFFS else { continue }
                setLong(block, 0, 8)
                setLong(block, 4, header)
                setLong(block, 8, piece + 1)
                setLong(block, 12, content.count)
                setLong(block, 16, piece + 1 < pieces ? dataBlocks[piece + 1] : 0)
                seal(block)
            }
            for list in 0..<lists {
                let block = blocks[list * (tableSize + 1)]
                let listed = min(pieces - list * tableSize, tableSize)
                for index in 0..<listed {
                    setLong(block, 308 - index * 4, dataBlocks[list * tableSize + index])
                }
                setLong(block, 8, listed)
                if list + 1 < lists { setLong(block, 504, blocks[(list + 1) * (tableSize + 1)]) }
                guard list > 0 else { continue }
                setLong(block, 0, 16)
                setLong(block, 4, block)
                setLong(block, 500, header)
                setLong(block, 508, -3)
                seal(block)
            }
            setLong(header, 16, dataBlocks.first ?? 0)
            setLong(header, 324, data.count)
            return header
        }

        /// Completes a header and enters it into its directory.
        mutating func finish(_ header: Int, type: Int, name: [UInt8], date: Date, in directory: Int) {
            setLong(header, 0, 2)
            setLong(header, 4, header)
            setDate(header, 420, date)
            let start = header * blockSize + 432
            bytes[start] = UInt8(name.count)
            bytes.replaceSubrange((start + 1)..<(start + 1 + name.count), with: name)
            setLong(header, 500, directory)
            setLong(header, 508, type)

            // Names that share a slot form a chain, in the order of their blocks.
            var before = (block: directory, offset: 24 + slot(for: name) * 4)
            var next = long(before.block, before.offset)
            while next != 0, next < header {
                before = (next, 496)
                next = long(next, 496)
            }
            setLong(header, 496, next)
            seal(header)
            setLong(before.block, before.offset, header)
            seal(before.block)
            touch(directory)
        }

        /// Takes a header out of its directory; what pointed to it now points
        /// to the one behind it.
        mutating func unlink(_ header: Int) throws {
            let directory = long(header, 500)
            for slot in 0..<tableSize {
                var before = (block: directory, offset: 24 + slot * 4)
                while long(before.block, before.offset) != 0 {
                    let current = long(before.block, before.offset)
                    if current == header {
                        setLong(before.block, before.offset, long(header, 496))
                        seal(before.block)
                        touch(directory)
                        return
                    }
                    before = (current, 496)
                }
            }
            throw damaged(header)
        }

        /// Dates a directory, and the volume with it, as changed now.
        private mutating func touch(_ directory: Int) {
            let now = Date()
            setDate(directory, 420, now)
            seal(directory)
            setDate(root, 472, now)
            seal(root)
        }

        /// The reverse of `AmigaVolume.date`; local time, from 1978 on.
        private mutating func setDate(_ block: Int, _ offset: Int, _ date: Date) {
            let calendar = Calendar(identifier: .gregorian)
            let epoch = calendar.date(from: DateComponents(year: 1978, month: 1, day: 1)) ?? date
            let date = max(date, epoch)
            let days = calendar.dateComponents([.day], from: epoch, to: calendar.startOfDay(for: date)).day ?? 0
            let time = calendar.dateComponents([.hour, .minute, .second], from: date)
            setLong(block, offset, days)
            setLong(block, offset + 4, (time.hour ?? 0) * 60 + (time.minute ?? 0))
            setLong(block, offset + 8, (time.second ?? 0) * 50)
        }
    }
}

// MARK: - FAT12

/// The filesystem of PC, Atari ST and MSX floppies.
public struct FATVolume: DiskVolume {
    public let kind = "FAT12"
    public private(set) var name = ""
    public private(set) var entries: [FileEntry] = []
    public private(set) var warnings: [String] = []
    public let bytes: [UInt8]
    private let sectorSize: Int
    private let clusterSize: Int
    private let fatOffset: Int
    private let fatSize: Int
    private let fatCopies: Int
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
        fatSize = sectorsPerFAT * sectorSize
        fatCopies = fats
        rootOffset = fatOffset + fats * sectorsPerFAT * sectorSize
        dataOffset = rootOffset + rootEntries * 32
        guard dataOffset < bytes.count else { return nil }
        // Clusters the FAT has no entry for (12 bits each, two reserved)
        // can't be used; looking them up would run into what follows the FAT.
        clusterCount = min(
            (min(totalSectors * sectorSize, bytes.count) - dataOffset) / clusterSize, fatSize * 2 / 3 - 2)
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

// MARK: - FAT12, changing

extension FATVolume: EditableVolume {
    /// Allocating on top of a damaged structure could destroy what is still
    /// readable.
    public var changeObstacle: String? {
        warnings.isEmpty ? nil : L("Das Dateisystem ist beschädigt und wird deshalb nicht verändert")
    }

    public var freeBytes: Int {
        (2..<(clusterCount + 2)).count { nextCluster($0) == 0 } * clusterSize
    }

    public func addingFile(
        named name: String, data: [UInt8], modified: Date, in directory: FileEntry?
    ) throws -> FATVolume {
        try changed { editor in
            let parent = try editor.table(of: directory)
            let field = try editor.newName(name, in: parent)
            let slot = try editor.freeSlot(in: parent, extending: directory)
            let first = try editor.store(data)
            editor.writeEntry(at: slot, name: field, attributes: 0x20, cluster: first, size: data.count, date: modified)
        }
    }

    public func addingDirectory(named name: String, modified: Date, in directory: FileEntry?) throws -> FATVolume {
        try changed { editor in
            let parent = try editor.table(of: directory)
            let field = try editor.newName(name, in: parent)
            let slot = try editor.freeSlot(in: parent, extending: directory)
            // A directory starts as one cluster holding itself and its parent.
            let cluster = try editor.store([UInt8](repeating: 0, count: 1))
            let start = editor.offset(of: cluster)
            let dot = Array(".".utf8) + [UInt8](repeating: 0x20, count: 10)
            let dotDot = Array("..".utf8) + [UInt8](repeating: 0x20, count: 9)
            editor.writeEntry(at: start, name: dot, attributes: 0x10, cluster: cluster, size: 0, date: modified)
            editor.writeEntry(
                at: start + 32, name: dotDot, attributes: 0x10, cluster: directory?.locator ?? 0, size: 0,
                date: modified)
            editor.writeEntry(at: slot, name: field, attributes: 0x10, cluster: cluster, size: 0, date: modified)
        }
    }

    public func deleting(_ entry: FileEntry) throws -> FATVolume {
        try changed { editor in
            let parent = try editor.table(of: try parentDirectory(of: entry))
            guard
                let slot = editor.entries(in: parent).first(where: {
                    $0.name == entry.name && $0.cluster == entry.locator && $0.isDirectory == entry.isDirectory
                })
            else { throw FluxError(L("\(entry.path) wurde auf dem Datenträger nicht gefunden")) }
            var visited: Set<Int> = []
            try editor.free(slot, visited: &visited, depth: 0)
        }
    }

    /// The directory an entry lies in; nil for the root.
    private func parentDirectory(of entry: FileEntry) throws -> FileEntry? {
        var parts = entry.path.split(separator: "/").map(String.init)
        guard !parts.isEmpty else { throw FluxError(L("\(entry.path) wurde auf dem Datenträger nicht gefunden")) }
        parts.removeLast()
        var level = entries
        var parent: FileEntry?
        for part in parts {
            guard let next = level.first(where: { $0.isDirectory && $0.name == part }) else {
                throw FluxError(L("\(entry.path) wurde auf dem Datenträger nicht gefunden"))
            }
            parent = next
            level = next.children ?? []
        }
        return parent
    }

    /// Applies a change to a copy of the image and reads the result afresh,
    /// so that what comes back is what a reader will see.
    private func changed(_ change: (inout Editor) throws -> Void) throws -> FATVolume {
        if let changeObstacle { throw FluxError(changeObstacle) }
        var editor = Editor(volume: self, bytes: bytes)
        try change(&editor)
        guard let result = FATVolume(editor.bytes) else {
            throw FluxError(L("Die Änderung hätte das Dateisystem unlesbar gemacht"))
        }
        return result
    }

    /// One used directory entry, with the long-name entries before it.
    private struct Slot {
        var offsets: [Int]
        var name: String
        var short: String
        var cluster: Int
        var isDirectory: Bool
    }

    /// Works on a copy of the image. Layout after Microsoft's "FAT: General
    /// Overview of On-Disk Format" (the FAT12 parts).
    private struct Editor {
        let volume: FATVolume
        var bytes: [UInt8]

        func offset(of cluster: Int) -> Int { volume.dataOffset + (cluster - 2) * volume.clusterSize }

        func fat(_ cluster: Int) -> Int {
            let pair = le16(bytes, volume.fatOffset + cluster * 3 / 2)
            return cluster & 1 == 0 ? pair & 0xfff : pair >> 4
        }

        mutating func setFAT(_ cluster: Int, _ value: Int) {
            for copy in 0..<volume.fatCopies {
                let offset = volume.fatOffset + copy * volume.fatSize + cluster * 3 / 2
                let old = le16(bytes, offset)
                let new = cluster & 1 == 0 ? (old & 0xf000) | value : (old & 0x000f) | value << 4
                bytes[offset] = UInt8(new & 0xff)
                bytes[offset + 1] = UInt8(new >> 8)
            }
        }

        /// The clusters of a chain, in order.
        func chain(from first: Int) throws -> [Int] {
            var clusters: [Int] = []
            var cluster = first
            while cluster >= 2, cluster < 0xff8 {
                guard cluster < volume.clusterCount + 2, clusters.count <= volume.clusterCount else {
                    throw FluxError(L("Fehlerhafte Clusterkette"))
                }
                clusters.append(cluster)
                cluster = fat(cluster)
            }
            return clusters
        }

        /// Offsets of the 32-byte entries of a directory.
        func table(of directory: FileEntry?) throws -> [Int] {
            guard let directory else {
                return (0..<volume.rootEntries).map { volume.rootOffset + $0 * 32 }
            }
            guard directory.isDirectory else { throw FluxError(L("\(directory.name) ist kein Verzeichnis")) }
            return try chain(from: directory.locator).flatMap { cluster in
                stride(from: offset(of: cluster), to: offset(of: cluster) + volume.clusterSize, by: 32)
            }
        }

        /// The entries in use, read the way the volume reads them.
        func entries(in table: [Int]) -> [Slot] {
            var found: [Slot] = []
            var longName: [UInt16] = []
            var longOffsets: [Int] = []
            for offset in table {
                let first = bytes[offset]
                let attributes = bytes[offset + 11]
                if first == 0 { break }
                if first == 0xe5 {
                    longName = []
                    longOffsets = []
                    continue
                }
                if attributes == 0x0f {
                    let piece = [1, 3, 5, 7, 9, 14, 16, 18, 20, 22, 24, 28, 30].map { UInt16(le16(bytes, offset + $0)) }
                    if first & 0x40 != 0 {
                        longName = []
                        longOffsets = []
                    }
                    longName = piece + longName
                    longOffsets.append(offset)
                    continue
                }
                defer {
                    longName = []
                    longOffsets = []
                }
                if attributes & 0x08 != 0 { continue }
                let short = FATVolume.shortName(bytes[offset..<(offset + 32)])
                let long = String(decoding: longName.prefix { $0 != 0 && $0 != 0xffff }, as: UTF16.self)
                found.append(
                    Slot(
                        offsets: longOffsets + [offset], name: long.isEmpty ? short : long, short: short,
                        cluster: le16(bytes, offset + 26), isDirectory: attributes & 0x10 != 0))
            }
            return found
        }

        /// Checks a new name and returns it as the 11 bytes of an entry.
        /// Only plain 8.3 names are written; lower case becomes upper case,
        /// as DOS itself does, and anything else that doesn't fit is refused
        /// rather than bent into shape.
        func newName(_ name: String, in table: [Int]) throws -> [UInt8] {
            let upper = name.uppercased()
            let parts = upper.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!#$%&'()-@^_`{}~".utf8)
            guard (1...2).contains(parts.count), (1...8).contains(parts[0].utf8.count),
                parts.count == 1 || (1...3).contains(parts[1].utf8.count),
                upper.utf8.allSatisfy({ allowed.contains($0) || $0 == UInt8(ascii: ".") })
            else {
                throw FluxError(
                    L("„\(name)“ passt nicht in einen DOS-Namen: höchstens 8 Zeichen, ein Punkt und 3 Zeichen Endung, ohne Leerzeichen und Umlaute"))
            }
            let taken = entries(in: table).contains { $0.short.uppercased() == upper || $0.name.uppercased() == upper }
            guard !taken else { throw FluxError(L("„\(name)“ gibt es dort schon")) }
            func padded(_ text: String, _ length: Int) -> [UInt8] {
                Array(text.utf8) + [UInt8](repeating: 0x20, count: length - text.utf8.count)
            }
            return padded(parts[0], 8) + padded(parts.count == 2 ? parts[1] : "", 3)
        }

        /// An unused entry in a directory. A subdirectory that is full grows
        /// by a cluster; the root cannot.
        mutating func freeSlot(in table: [Int], extending directory: FileEntry?) throws -> Int {
            for (index, offset) in table.enumerated() {
                if bytes[offset] == 0xe5 { return offset }
                if bytes[offset] == 0 {
                    // This was the end mark; the entry after it takes over.
                    if index + 1 < table.count { bytes[table[index + 1]] = 0 }
                    return offset
                }
            }
            guard let directory else { throw FluxError(L("Das Hauptverzeichnis ist voll")) }
            guard let last = try chain(from: directory.locator).last else {
                throw FluxError(L("Fehlerhafte Clusterkette"))
            }
            let added = try store([UInt8](repeating: 0, count: 1))
            setFAT(last, added)
            return offset(of: added)
        }

        /// Puts data into free clusters and returns the first; 0 for no data,
        /// which is how an empty file is recorded.
        mutating func store(_ data: [UInt8]) throws -> Int {
            let needed = (data.count + volume.clusterSize - 1) / volume.clusterSize
            var clusters: [Int] = []
            for cluster in 2..<(volume.clusterCount + 2) where clusters.count < needed && fat(cluster) == 0 {
                clusters.append(cluster)
            }
            guard clusters.count == needed else {
                throw FluxError(L("Auf dem Datenträger ist nicht genug Platz"))
            }
            for (index, cluster) in clusters.enumerated() {
                let piece = data.dropFirst(index * volume.clusterSize).prefix(volume.clusterSize)
                let start = offset(of: cluster)
                bytes.replaceSubrange(
                    start..<(start + volume.clusterSize),
                    with: piece + [UInt8](repeating: 0, count: volume.clusterSize - piece.count))
                setFAT(cluster, index + 1 < clusters.count ? clusters[index + 1] : 0xfff)
            }
            return clusters.first ?? 0
        }

        mutating func writeEntry(at offset: Int, name: [UInt8], attributes: UInt8, cluster: Int, size: Int, date: Date) {
            var entry = [UInt8](repeating: 0, count: 32)
            entry.replaceSubrange(0..<11, with: name)
            entry[11] = attributes
            let parts = Calendar(identifier: .gregorian).dateComponents(
                [.year, .month, .day, .hour, .minute, .second], from: date)
            // DOS dates start in 1980 and have seven bits for the year.
            let year = min(max((parts.year ?? 1980) - 1980, 0), 127)
            let packedDate = year << 9 | (parts.month ?? 1) << 5 | (parts.day ?? 1)
            let packedTime = (parts.hour ?? 0) << 11 | (parts.minute ?? 0) << 5 | (parts.second ?? 0) / 2
            for (position, value) in [(22, packedTime), (24, packedDate), (26, cluster)] {
                entry[position] = UInt8(value & 0xff)
                entry[position + 1] = UInt8(value >> 8 & 0xff)
            }
            for byte in 0..<4 { entry[28 + byte] = UInt8(size >> (8 * byte) & 0xff) }
            bytes.replaceSubrange(offset..<(offset + 32), with: entry)
        }

        /// Releases an entry: its clusters, for a directory everything below
        /// it first, and then its place in the directory.
        mutating func free(_ slot: Slot, visited: inout Set<Int>, depth: Int) throws {
            let clusters = try chain(from: slot.cluster)
            if slot.isDirectory {
                guard depth < 32, visited.insert(slot.cluster).inserted else {
                    throw FluxError(L("Fehlerhafte Clusterkette"))
                }
                let table = clusters.flatMap { cluster in
                    stride(from: offset(of: cluster), to: offset(of: cluster) + volume.clusterSize, by: 32)
                }
                for child in entries(in: table) where child.short != "." && child.short != ".." {
                    try free(child, visited: &visited, depth: depth + 1)
                }
            }
            clusters.forEach { setFAT($0, 0) }
            slot.offsets.forEach { bytes[$0] = 0xe5 }
        }
    }
}
