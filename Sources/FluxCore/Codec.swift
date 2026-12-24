import Foundation

/// A span of flux that the decoder recognised as a record.
public struct FluxRecord: Sendable {
    public var startNs: Double
    public var endNs: Double
    public var clockNs: Double
}

/// The result of decoding one physical track read.
public struct DecodedTrack: Sendable {
    public var layout: TrackLayout
    public var sectors: [Sector] = []
    public var records: [FluxRecord] = []
}

/// Base class for track decoders. Subclasses find records in the flux and
/// turn them into sectors; this class drives the loop and owns the PLL.
///
/// The PLL is a port of the one in SAMdisk (via FluxEngine).
public class TrackDecoder {
    public let settings: DecoderSettings
    public private(set) var layout: TrackLayout!
    /// The sector currently being assembled.
    public var sector = Sector(id: SectorID(0, 0, 0))

    private var reader = FluxmapReader(Fluxmap())

    // PLL state.
    private var clockNs = 0.0
    private var clockCentreNs = 0.0
    private var fluxNs = 0.0
    private var clockedZeroes = 0
    private var goodBits = 0
    private var leadingZeroes = -1

    public init(settings: DecoderSettings) {
        self.settings = settings
    }

    // MARK: Subclass interface

    /// Seeks to the next record and returns its clock in ns (0 if none).
    func advanceToNextRecord() -> Double { 0 }
    /// Decodes a sector header (or a complete sector). Must set
    /// `sector.status` to `.dataMissing` if a separate data record follows.
    func decodeSectorRecord() {}
    func decodeDataRecord() {}

    // MARK: Driver

    /// Lets a format drop records that are known not to be real sectors.
    func shouldKeep(_ sector: Sector) -> Bool { true }

    public func decode(_ fluxmap: Fluxmap, layout: TrackLayout) -> DecodedTrack {
        self.layout = layout
        reader = FluxmapReader(fluxmap, settings: settings)
        var track = DecodedTrack(layout: layout)

        while true {
            sector = Sector(id: SectorID(0, 0, 0))
            sector.physical = layout.physical
            sector.clockNs = advanceToNextRecord()
            if reader.eof || sector.clockNs == 0 { break }

            var before = reader.position
            decodeSectorRecord()
            var after = reader.position
            track.records.append(FluxRecord(startNs: before.ns, endNs: after.ns, clockNs: sector.clockNs))

            if sector.status != .dataMissing {
                sector.dataStartNs = before.ns
                sector.dataEndNs = after.ns
            } else {
                // The data is in a separate record.
                sector.headerStartNs = before.ns
                sector.headerEndNs = after.ns
                sector.clockNs = advanceToNextRecord()
                if reader.eof || sector.clockNs == 0 { break }

                before = reader.position
                decodeDataRecord()
                sector.data = sector.data.padded(from: 0, count: layout.sectorSize)
                after = reader.position

                if sector.status != .dataMissing {
                    sector.dataStartNs = before.ns
                    sector.dataEndNs = after.ns
                    track.records.append(
                        FluxRecord(startNs: before.ns, endNs: after.ns, clockNs: sector.clockNs))
                }
                // What followed the header may not have been this sector's
                // data at all: with a damaged data mark the search finds the
                // next header, or something in the data that looks like a
                // mark. Go over that stretch again for headers, so that one
                // damaged sector doesn't take its neighbour along. The record
                // at this position is read as a header next, so this advances.
                if sector.status != .ok { reader.seek(before) }
            }

            if sector.status != .missing, shouldKeep(sector) { track.sectors.append(sector) }
        }
        return track
    }

    // MARK: Helpers for subclasses

    func seekToPattern(_ pattern: FluxMatcher) -> Double {
        let clock = reader.seekToPattern(pattern)
        resetPLL(clockNs: clock)
        return clock
    }

    func readRawBits(_ count: Int) -> [Bool] {
        var bits: [Bool] = []
        bits.reserveCapacity(count)
        var remaining = count
        while !reader.eof, remaining > 0 {
            bits.append(readBit())
            remaining -= 1
        }
        return bits
    }

    func readRaw48() -> UInt64 { readRawBits(48).toUInt64() }

    // MARK: PLL

    private func resetPLL(clockNs: Double) {
        self.clockNs = clockNs
        clockCentreNs = clockNs
        fluxNs = 0
        clockedZeroes = 0
        goodBits = 0
        leadingZeroes = reader.position.zeroes
    }

    private func readBit() -> Bool {
        if leadingZeroes > 0 {
            leadingZeroes -= 1
            return false
        } else if leadingZeroes == 0 {
            leadingZeroes -= 1
            return true
        }

        while !reader.eof, fluxNs < clockNs / 2 {
            let ticks = reader.readInterval(clockTicks: Int(clockCentreNs / Flux.nsPerTick))
            fluxNs += Double(ticks) * Flux.nsPerTick * settings.fluxScale
            clockedZeroes = 0
        }

        fluxNs -= clockNs
        if fluxNs >= clockNs / 2 {
            clockedZeroes += 1
            goodBits += 1
            return false
        }

        // PLL adjustment: change the clock frequency according to the phase
        // mismatch.
        if clockedZeroes <= 3 {
            // In sync: adjust the base clock.
            clockNs += fluxNs * settings.pllAdjust
        } else {
            // Out of sync: pull the clock back towards the centre.
            clockNs += (clockCentreNs - clockNs) * settings.pllAdjust
            goodBits = 0
        }
        let lo = clockCentreNs * (1 - settings.pllAdjust)
        let hi = clockCentreNs * (1 + settings.pllAdjust)
        clockNs = min(max(clockNs, lo), hi)

        // Authentic PLL: do not snap the timing window to each flux transition.
        fluxNs *= 1 - settings.pllPhase
        goodBits += 1
        return true
    }
}

/// Base class for track encoders.
public class TrackEncoder {
    /// Rotation period of the disk the flux is going to be written to.
    public let diskRotationNs: Double

    public init(diskRotationNs: Double) {
        self.diskRotationNs = diskRotationNs
    }

    /// Encodes the given sectors (already in on-disk order) as one track.
    public func encode(layout: TrackLayout, sectors: [Sector]) throws -> Fluxmap {
        throw FluxError(L("Encoder nicht implementiert"))
    }

    /// Scales a clock period so that the data fits a drive spinning at a
    /// different speed than the target system's.
    func physicalClockNs(targetClockNs: Double, targetRotationNs: Double) -> Double {
        targetClockNs * (diskRotationNs / targetRotationNs)
    }
}

extension DiskFormat {
    public func makeDecoder(settings: DecoderSettings = DecoderSettings()) -> TrackDecoder {
        switch encoding {
        case .ibm(let p): IBMDecoder(parameters: p, settings: settings)
        case .amiga: AmigaDecoder(settings: settings)
        }
    }

    public func makeEncoder(diskRotationNs: Double) -> TrackEncoder {
        switch encoding {
        case .ibm(let p): IBMEncoder(parameters: p, diskRotationNs: diskRotationNs)
        case .amiga(let p): AmigaEncoder(parameters: p, diskRotationNs: diskRotationNs)
        }
    }
}

// MARK: - FM/MFM and checksums

public enum MFM {
    /// Decodes FM or MFM by dropping the clock bits.
    public static func decode(_ bits: [Bool]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(bits.count / 16 + 1)
        var fifo: UInt8 = 0
        var count = 0
        var i = 1
        while i < bits.count {
            fifo = (fifo << 1) | (bits[i] ? 1 : 0)
            count += 1
            if count == 8 {
                out.append(fifo)
                count = 0
            }
            i += 2
        }
        if count != 0 { out.append(fifo << UInt8(8 - count)) }
        return out
    }

    /// MFM-encodes bytes into a packed bitstream, twice as long as the input.
    public static func encode(_ data: [UInt8], lastBit: inout Bool) -> [UInt8] {
        var bits: [Bool] = []
        bits.reserveCapacity(data.count * 16)
        for bit in data.toBits() {
            bits.append(!lastBit && !bit)
            bits.append(bit)
            lastBit = bit
        }
        return bits.toBytes()
    }
}

public enum Checksum {
    public static let ccittPoly = 0x1021

    public static func crc16(_ bytes: some Sequence<UInt8>, poly: Int = ccittPoly, initial: Int = 0xffff) -> Int {
        var crc = initial
        for b in bytes {
            crc ^= Int(b) << 8
            for _ in 0..<8 {
                crc = crc & 0x8000 != 0 ? (crc << 1) ^ poly : crc << 1
            }
            crc &= 0xffff
        }
        return crc
    }
}

/// A fixed-size bit buffer with a write cursor, used by the encoders. Writes
/// past the end are dropped but still advance the cursor, so overruns can be
/// detected afterwards.
struct BitBuffer {
    var bits: [Bool]
    var cursor = 0
    var lastBit = false

    init(count: Int) {
        bits = [Bool](repeating: false, count: count)
    }

    var isFull: Bool { cursor >= bits.count }

    /// Writes the low `width` bits of `value`, most significant first.
    mutating func writeRaw(_ value: UInt64, width: Int) {
        for i in 0..<width {
            let bit = (value >> UInt64(width - 1 - i)) & 1 != 0
            if cursor < bits.count { bits[cursor] = bit }
            cursor += 1
        }
        lastBit = value & 1 != 0
    }

    mutating func writeRaw(_ raw: [Bool]) {
        for bit in raw {
            if cursor < bits.count { bits[cursor] = bit }
            cursor += 1
        }
        if let last = raw.last { lastBit = last }
    }

    mutating func writeMFM(_ data: [UInt8]) {
        for bit in data.toBits() {
            writeRaw([!lastBit && !bit, bit])
        }
    }

    mutating func writeFM(_ data: [UInt8]) {
        for bit in data.toBits() {
            writeRaw([true, bit])
        }
    }
}
