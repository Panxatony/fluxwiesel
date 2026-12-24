import Foundation

/// Somewhere flux can be read from: a file or a drive.
public protocol FluxSource: AnyObject {
    /// True for real drives, where re-reading a track may give a better result.
    var canRetry: Bool { get }
    /// The drive type the flux was (or is being) captured with, if known.
    var driveDensity: TrackDensity? { get }
    /// Tracks present in the source, if it's a file.
    var availableTracks: [CylinderHead]? { get }
    /// Reads one physical track. Returns an empty fluxmap if there is none.
    func readFlux(_ location: CylinderHead) throws -> Fluxmap
    /// How many reads of a track the source has on file. A flux file made
    /// with retries holds the failed attempts as well as the good one.
    func storedReads(of location: CylinderHead) -> Int
    /// One of those reads, counted from 0.
    func readFlux(_ location: CylinderHead, attempt: Int) throws -> Fluxmap
    /// Length of one revolution as recorded in a flux file, for captures
    /// whose tracks don't carry two index marks to measure it from.
    var recordedRotationNs: Double? { get }
    /// Called before a track is read again after a failed read, so a drive
    /// can reposition its head.
    func prepareRetry(_ location: CylinderHead) throws
    func close()
}

extension FluxSource {
    public func prepareRetry(_ location: CylinderHead) throws {}
    public func storedReads(of location: CylinderHead) -> Int { 1 }
    public func readFlux(_ location: CylinderHead, attempt: Int) throws -> Fluxmap { try readFlux(location) }
    public var recordedRotationNs: Double? { nil }
    public var canRetry: Bool { false }
    public var driveDensity: TrackDensity? { nil }
    public func close() {}
}

/// Somewhere flux can be written to: a file or a drive.
public protocol FluxSink: AnyObject {
    /// Rotation period of the destination, if it's a real drive.
    var rotationNs: Double? { get }
    func writeFlux(_ location: CylinderHead, _ fluxmap: Fluxmap) throws
    /// Erases a physical track (a no-op for files).
    func erase(_ location: CylinderHead) throws
    func close() throws
}

extension FluxSink {
    public var rotationNs: Double? { nil }
    public func erase(_ location: CylinderHead) throws {}
}

public enum FluxFileType: String, CaseIterable, Sendable {
    case scp
    case fl2 = "flux"
    case kryoflux = "raw"

    public init?(url: URL) {
        switch url.pathExtension.lowercased() {
        case "scp": self = .scp
        case "flux", "fl2": self = .fl2
        case "raw": self = .kryoflux
        default: return nil
        }
    }
}

public enum FluxFiles {
    public static func openSource(_ url: URL) throws -> FluxSource {
        guard let type = FluxFileType(url: url) else {
            throw FluxError(L("Unbekanntes Flux-Dateiformat: \(url.lastPathComponent)"))
        }
        switch type {
        case .scp: return try SCPFluxSource(url: url)
        case .fl2: return try FL2FluxSource(url: url)
        case .kryoflux: return try KryofluxFluxSource(url: url)
        }
    }

    public static func openSink(_ url: URL, density: TrackDensity, rotationNs: Double) throws -> FluxSink {
        switch FluxFileType(url: url) {
        case .scp: return SCPFluxSink(url: url, density: density)
        case .fl2: return FL2FluxSink(url: url, density: density, rotationNs: rotationNs)
        default:
            throw FluxError(L("In dieses Flux-Dateiformat kann nicht geschrieben werden: \(url.lastPathComponent)"))
        }
    }
}

private func readFile(_ url: URL) throws -> [UInt8] {
    do {
        return [UInt8](try Data(contentsOf: url))
    } catch {
        throw FluxError(L("Datei '\(url.lastPathComponent)' kann nicht gelesen werden: \(error.localizedDescription)"))
    }
}

// MARK: - SuperCard Pro (.scp)

/// SuperCard Pro flux images. This is the main interchange format with the
/// Greaseweazle host tools (`gw read disk.scp` / `gw write disk.scp`).
public enum SCP {
    static let flagIndexed = 1 << 0
    static let flag96TPI = 1 << 1
    static let headerSize = 16 + 168 * 4
    static let trackHeaderSize = 4 + 5 * 12
    static let maxTracks = 168
    /// SCP samples are 25 ns.
    static let sampleNs = 25.0
}

public final class SCPFluxSource: FluxSource {
    private let data: [UInt8]
    private let revolutions: Int
    private let resolutionNs: Double
    private var trackOffsets: [Int] = []
    public let driveDensity: TrackDensity?
    public let availableTracks: [CylinderHead]?

    public init(url: URL) throws {
        data = try readFile(url)
        guard data.count >= SCP.headerSize, Array(data[0..<3]) == Array("SCP".utf8) else {
            throw FluxError(L("'\(url.lastPathComponent)' ist keine SCP-Datei"))
        }
        var br = ByteReader(data, at: 5)
        revolutions = br.read8()
        br.skip(2)  // start and end track
        let flags = br.read8()
        let cellWidth = br.read8()
        br.skip(1)  // heads
        resolutionNs = SCP.sampleNs * Double(br.read8() + 1)
        br.skip(4)  // checksum
        guard cellWidth == 0 || cellWidth == 16 else {
            throw FluxError(L("SCP: nur 16-Bit-Zellen werden unterstützt"))
        }
        var present: [CylinderHead] = []
        for strack in 0..<SCP.maxTracks {
            let offset = br.readLe32()
            trackOffsets.append(offset)
            if offset != 0 { present.append(CylinderHead(strack >> 1, strack & 1)) }
        }
        availableTracks = present
        // Not every tool that writes SCP sets the 96 TPI flag. A 48 TPI drive
        // stops a little past cylinder 40, so tracks beyond that say more
        // than a flag left clear.
        let beyondFortyTracks = present.contains { $0.cylinder > 43 }
        driveDensity = flags & SCP.flag96TPI != 0 || beyondFortyTracks ? .eightyTrack : .fortyTrack
    }

    public func readFlux(_ location: CylinderHead) throws -> Fluxmap {
        let strack = (location.cylinder << 1) | location.head
        guard strack < SCP.maxTracks, trackOffsets[strack] != 0 else { return Fluxmap() }
        let offset = trackOffsets[strack]
        guard offset + SCP.trackHeaderSize <= data.count,
            Array(data[offset..<(offset + 3)]) == Array("TRK".utf8)
        else { throw FluxError(L("SCP: beschädigte Datei")) }

        var br = ByteReader(data, at: offset + 4)
        var fluxmap = Fluxmap()
        // Converted on absolute time, so that rounding doesn't add up over
        // the tens of thousands of intervals of a track.
        var samples = 0
        for _ in 0..<revolutions {
            br.skip(4)  // index time
            let length = br.readLe32()
            let dataOffset = br.readLe32()
            guard length > 0 else { continue }
            // Revolutions run from index to index: the first mark is at the
            // very start, and each revolution ends with one.
            if fluxmap.isEmpty { fluxmap.appendIndex() }

            var cells = ByteReader(data, at: offset + dataOffset)
            for _ in 0..<length {
                if cells.eof { break }
                let interval = cells.readBe16()
                if interval != 0 {
                    samples += interval
                    let now = Int((Double(samples) * resolutionNs / Flux.nsPerTick).rounded())
                    fluxmap.appendInterval(now - fluxmap.ticks)
                    fluxmap.appendPulse()
                } else {
                    samples += 0x10000
                }
            }
            fluxmap.appendIndex()
        }
        return fluxmap
    }
}

public final class SCPFluxSink: FluxSink {
    private let url: URL
    private let density: TrackDensity
    private var trackOffsets = [Int](repeating: 0, count: SCP.maxTracks)
    private var trackData = ByteWriter()
    private var revolutionCount = 0
    private var heads: Set<Int> = []

    public init(url: URL, density: TrackDensity) {
        self.url = url
        self.density = density
    }

    public func writeFlux(_ location: CylinderHead, _ fluxmap: Fluxmap) throws {
        let strack = (location.cylinder << 1) | location.head
        guard strack < SCP.maxTracks else { return }

        // Each revolution record: index time, number of cells, data offset.
        var revolutionRecords: [(time: Int, cells: Int, offset: Int)] = []
        var flux = ByteWriter()
        var reader = FluxmapReader(fluxmap)

        // -1 means we're before the first index pulse.
        var revolution = -1
        var revTicks = 0
        var startOffset = 0
        // Converted on absolute time, so that rounding doesn't add up.
        var ticks = 0
        var samplesWritten = 0

        while revolution < 5 {
            let event = reader.nextEvent()
            ticks += event.ticks
            revTicks += event.ticks

            // A pulse at the very moment of an index mark still belongs to
            // the revolution that ends there.
            if event.event & Int(Flux.pulse) != 0 {
                let now = Int((Double(ticks) * Flux.nsPerTick / SCP.sampleNs).rounded())
                var t = max(now - samplesWritten, 1)
                samplesWritten += t
                while t > 0x10000 {
                    flux.writeBe16(0)
                    t -= 0x10000
                }
                // 0 means "add 65536", so that value itself can't be stored.
                flux.writeBe16(min(t, 0xffff))
            }

            // If we reach the end without having seen a complete revolution,
            // assume the whole track is one revolution. Duplicate index
            // pulses are discarded.
            let isIndex = event.event != Flux.eof && event.event & Int(Flux.index) != 0
            if (reader.eof && revolution <= 0) || (isIndex && (revTicks > 0 || revolution == -1)) {
                if reader.eof && revolution == -1 { revolution = 0 }
                if revolution >= 0 {
                    revolutionRecords.append(
                        (
                            Int((Double(revTicks) * Flux.nsPerTick / SCP.sampleNs).rounded()),
                            (flux.pos - startOffset) / 2,
                            startOffset + SCP.trackHeaderSize
                        ))
                }
                revolution += 1
                revTicks = 0
                startOffset = flux.pos
            }
            if reader.eof { break }
        }

        revolutionCount = max(revolutionCount, revolutionRecords.count)
        heads.insert(location.head)
        trackOffsets[strack] = trackData.pos + SCP.headerSize
        trackData.write(Array("TRK".utf8))
        trackData.write8(strack)
        for i in 0..<5 {
            let r = i < revolutionRecords.count ? revolutionRecords[i] : (0, 0, 0)
            trackData.writeLe32(r.0)
            trackData.writeLe32(r.1)
            trackData.writeLe32(r.2)
        }
        trackData.write(flux.data)
    }

    public func close() throws {
        let used = trackOffsets.indices.filter { trackOffsets[$0] != 0 }
        var body = ByteWriter()
        for offset in trackOffsets { body.writeLe32(offset) }
        body.write(trackData.data)
        let checksum = body.data.reduce(0) { ($0 + Int($1)) & 0xffff_ffff }

        var header = ByteWriter()
        header.write(Array("SCP".utf8))
        header.write8(0x18)  // version 1.8 of the specification
        header.write8(0x80)  // disk type: other
        header.write8(revolutionCount)
        header.write8(used.first ?? 0)
        header.write8(used.last ?? 0)
        header.write8(SCP.flagIndexed | (density == .eightyTrack ? SCP.flag96TPI : 0))
        header.write8(0)  // 16-bit cells
        header.write8(heads == [0] ? 1 : heads == [1] ? 2 : 0)
        header.write8(0)  // 25 ns resolution
        header.writeLe32(checksum)
        try Data(header.data + body.data).write(to: url, options: .atomic)
    }
}

// MARK: - FluxEngine native (.flux)

/// FluxEngine's own flux format: a protobuf message holding the raw
/// FluxEngine byte stream for each track.
enum FL2 {
    static let magic = 0x466c_7578
    static let version = 2
}

public final class FL2FluxSource: FluxSource {
    private var tracks: [CylinderHead: [[UInt8]]] = [:]
    public private(set) var driveDensity: TrackDensity?
    public private(set) var rotationalPeriodMs = 0.0
    public var recordedRotationNs: Double? { rotationalPeriodMs > 0 ? rotationalPeriodMs * 1e6 : nil }

    public var availableTracks: [CylinderHead]? { tracks.keys.sorted() }

    public init(url: URL) throws {
        let data = try readFile(url)
        if data.starts(with: Array("SQLite format 3".utf8)) {
            throw FluxError(L("Diese Flux-Datei ist zu alt (SQLite-Format) und muss zuerst konvertiert werden"))
        }
        var version = 1
        do {
            for field in try Protobuf.parse(data) {
                switch (field.number, field.value) {
                case (2, .varint(let v)): version = Int(clamping: v)
                case (3, .bytes(let trackBytes)):
                    var location = CylinderHead(0, 0)
                    var flux: [[UInt8]] = []
                    for sub in try Protobuf.parse(trackBytes) {
                        switch (sub.number, sub.value) {
                        case (1, .varint(let v)) where v < 256: location.cylinder = Int(v)
                        case (2, .varint(let v)) where v < 2: location.head = Int(v)
                        case (1, _), (2, _): throw FluxError(L("protobuf: truncated"))
                        case (3, .bytes(let b)): flux.append(b)
                        default: break
                        }
                    }
                    tracks[location, default: []] += flux
                case (4, .fixed64(let bits)): rotationalPeriodMs = Double(bitPattern: bits)
                case (6, .varint(1)): driveDensity = .fortyTrack
                case (6, .varint(2)): driveDensity = .eightyTrack
                default: break
                }
            }
        } catch {
            throw FluxError(L("'\(url.lastPathComponent)' ist keine gültige Flux-Datei"))
        }
        guard version <= FL2.version else {
            throw FluxError(L("Flux-Datei der Version \(version) wird noch nicht unterstützt"))
        }
        if version == 1 {
            // Version 1 stored several reads in one stream, separated by
            // desync markers.
            tracks = tracks.mapValues { reads in
                reads.flatMap { Fluxmap(bytes: $0).split().map(\.bytes) }
            }
        }
    }

    /// All the reads stored for a track; FL2 files can hold several.
    public func readAll(_ location: CylinderHead) -> [Fluxmap] {
        (tracks[location] ?? []).map { Fluxmap(bytes: $0) }
    }

    public func storedReads(of location: CylinderHead) -> Int { max(tracks[location]?.count ?? 0, 1) }

    public func readFlux(_ location: CylinderHead, attempt: Int) throws -> Fluxmap {
        let reads = tracks[location] ?? []
        return reads.indices.contains(attempt) ? Fluxmap(bytes: reads[attempt]) : Fluxmap()
    }

    /// The last read, since reading stops at the one that worked. Fragments,
    /// as old files can have at the end, don't count.
    public func readFlux(_ location: CylinderHead) throws -> Fluxmap {
        let reads = readAll(location)
        let longest = reads.map(\.ticks).max() ?? 0
        return reads.last { $0.ticks * 10 >= longest * 9 } ?? Fluxmap()
    }
}

public final class FL2FluxSink: FluxSink {
    private let url: URL
    private let density: TrackDensity
    private let rotationMs: Double
    private var tracks: [CylinderHead: [[UInt8]]] = [:]

    public init(url: URL, density: TrackDensity, rotationNs: Double) {
        self.url = url
        self.density = density
        rotationMs = rotationNs / 1e6
    }

    public func writeFlux(_ location: CylinderHead, _ fluxmap: Fluxmap) throws {
        tracks[location, default: []].append(fluxmap.bytes)
    }

    public func close() throws {
        var out = Protobuf.Writer()
        out.varint(1, UInt64(FL2.magic))
        out.varint(2, UInt64(FL2.version))
        for location in tracks.keys.sorted() {
            var track = Protobuf.Writer()
            track.varint(1, UInt64(location.cylinder))
            track.varint(2, UInt64(location.head))
            for flux in tracks[location] ?? [] { track.bytes(3, flux) }
            out.bytes(3, track.data)
        }
        out.double(4, rotationMs)
        out.varint(6, density == .fortyTrack ? 1 : 2)
        try Data(out.data).write(to: url, options: .atomic)
    }
}

/// Just enough of the protobuf wire format for FL2 files.
enum Protobuf {
    enum Value {
        case varint(UInt64)
        case fixed64(UInt64)
        case bytes([UInt8])
        case fixed32(UInt32)
    }

    static func parse(_ data: [UInt8]) throws -> [(number: Int, value: Value)] {
        var fields: [(Int, Value)] = []
        var pos = 0

        func varint() throws -> UInt64 {
            var result: UInt64 = 0
            var shift: UInt64 = 0
            while true {
                guard pos < data.count, shift < 64 else { throw FluxError(L("protobuf: bad varint")) }
                let b = data[pos]
                pos += 1
                result |= UInt64(b & 0x7f) << shift
                if b & 0x80 == 0 { return result }
                shift += 7
            }
        }
        func fixed(_ count: Int) throws -> UInt64 {
            guard pos + count <= data.count else { throw FluxError(L("protobuf: truncated")) }
            var v: UInt64 = 0
            for i in 0..<count { v |= UInt64(data[pos + i]) << UInt64(8 * i) }
            pos += count
            return v
        }

        while pos < data.count {
            let key = try varint()
            let number = Int(key >> 3)
            switch key & 7 {
            case 0: fields.append((number, .varint(try varint())))
            case 1: fields.append((number, .fixed64(try fixed(8))))
            case 2:
                guard let length = Int(exactly: try varint()), length <= data.count - pos else {
                    throw FluxError(L("protobuf: truncated"))
                }
                fields.append((number, .bytes(Array(data[pos..<(pos + length)]))))
                pos += length
            case 5: fields.append((number, .fixed32(UInt32(try fixed(4)))))
            default: throw FluxError(L("protobuf: unsupported wire type"))
            }
        }
        return fields
    }

    struct Writer {
        var data: [UInt8] = []

        private mutating func raw(_ value: UInt64) {
            var v = value
            while v >= 0x80 {
                data.append(UInt8(v & 0x7f) | 0x80)
                v >>= 7
            }
            data.append(UInt8(v))
        }

        mutating func varint(_ number: Int, _ value: UInt64) {
            raw(UInt64(number << 3))
            raw(value)
        }

        mutating func bytes(_ number: Int, _ value: [UInt8]) {
            raw(UInt64(number << 3 | 2))
            raw(UInt64(value.count))
            data += value
        }

        mutating func double(_ number: Int, _ value: Double) {
            raw(UInt64(number << 3 | 1))
            let bits = value.bitPattern
            for i in 0..<8 { data.append(UInt8((bits >> UInt64(8 * i)) & 0xff)) }
        }
    }
}

// MARK: - KryoFlux stream files

/// A directory of KryoFlux stream files (`track00.0.raw` and friends), which
/// the Greaseweazle host tools can also produce and consume.
public final class KryofluxFluxSource: FluxSource {
    private var files: [CylinderHead: URL] = [:]

    public var availableTracks: [CylinderHead]? { files.keys.sorted() }

    /// `url` may be the directory or any one of the stream files in it.
    public init(url: URL) throws {
        var isDirectory: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
        let directory = isDirectory.boolValue ? url : url.deletingLastPathComponent()
        let contents = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil)
        for file in contents where file.pathExtension.lowercased() == "raw" {
            // Names end in NN.S.raw.
            let parts = file.deletingPathExtension().lastPathComponent.split(separator: ".")
            guard parts.count >= 2, let head = Int(parts[parts.count - 1]), (0...1).contains(head),
                let cylinder = Int(parts[parts.count - 2].suffix(2))
            else { continue }
            files[CylinderHead(cylinder, head)] = file
        }
        if files.isEmpty {
            throw FluxError(L("Keine KryoFlux-Stream-Dateien in '\(directory.lastPathComponent)' gefunden"))
        }
    }

    public func readFlux(_ location: CylinderHead) throws -> Fluxmap {
        guard let file = files[location] else { return Fluxmap() }
        return try Kryoflux.readStream(try readFile(file))
    }
}

public enum Kryoflux {
    static let mclkHz = ((18_432_000.0 * 73.0) / 14.0) / 2.0
    static let sclkHz = mclkHz / 2
    static let ticksPerSclk = Flux.tickFrequency / sclkHz

    public static func readStream(_ bytes: [UInt8]) throws -> Fluxmap {
        // Pass 1: find the index marks, which are sent out of band.
        var indexMarks: [Int] = []
        var br = ByteReader(bytes)
        scan: while !br.eof {
            let b = br.read8()
            var skip = 0
            switch b {
            case 0x0d:
                let type = br.read8()
                skip = br.readLe16()
                if br.eof { break scan }
                if type == 0x02 {
                    indexMarks.append(br.readLe32())
                    skip -= 4
                }
            case 0x00...0x07, 0x09: skip = 1
            case 0x0a, 0x0c: skip = 2
            default: skip = 0
            }
            br.skip(skip)
        }
        indexMarks.sort()

        // Pass 2: read the flux.
        var fluxmap = Fluxmap()
        // Absolute time, so that rounding doesn't add up.
        var sclks = 0
        var streamDelta = 0
        var nextIndex = 0
        br = ByteReader(bytes)

        func emit(_ interval: Int) {
            if nextIndex < indexMarks.count, br.pos >= indexMarks[nextIndex] + streamDelta {
                fluxmap.appendIndex()
                nextIndex += 1
            }
            sclks += interval
            fluxmap.appendInterval(Int((Double(sclks) * ticksPerSclk).rounded()) - fluxmap.ticks)
            fluxmap.appendPulse()
        }

        read: while !br.eof {
            let b = br.read8()
            switch b {
            case 0x0d:
                let type = br.read8()
                var length = br.readLe16()
                if br.eof { break read }
                if type == 0x01 {
                    let blockPos = br.pos - 3
                    streamDelta = blockPos - br.readLe32()
                    length -= 4
                }
                br.skip(length)
            case 0x00...0x07: emit((b << 8) | br.read8())  // Flux2
            case 0x08: break  // Nop1
            case 0x09: br.skip(1)  // Nop2
            case 0x0a: br.skip(2)  // Nop3
            case 0x0b: sclks += 0x10000  // Ovl16
            case 0x0c: emit(br.readBe16())  // Flux3
            default: emit(b)  // Flux1
            }
        }
        return fluxmap
    }
}
