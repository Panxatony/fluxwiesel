import Foundation

/// AmigaDOS tracks: MFM, but the whole track is written as one unit, with
/// each sector's bits split into odd and even halves.
enum Amiga {
    static let sectorRecord: UInt64 = 0xaaaa_4489_4489
    static let sectorsPerTrack = 11
    static let recordSize = 0x21c
    static let sectorPattern = FluxPattern(bits: 48, pattern: sectorRecord)

    static func checksum(_ bytes: [UInt8]) -> UInt32 {
        var br = ByteReader(bytes)
        var sum: UInt32 = 0
        while !br.eof { sum ^= UInt32(truncatingIfNeeded: br.readBe32()) }
        return sum & 0x5555_5555
    }

    /// Splits each 16-bit word into its odd and even bits; all the odd halves
    /// come first, then all the even halves.
    static func interleave(_ input: [UInt8]) -> [UInt8] {
        var odds: [UInt8] = []
        var evens: [UInt8] = []
        var br = ByteReader(input)
        while !br.eof {
            let word = br.readBe16()
            var o: UInt8 = 0
            var e: UInt8 = 0
            for i in 0..<8 {
                o = (o << 1) | UInt8((word >> (15 - 2 * i)) & 1)
                e = (e << 1) | UInt8((word >> (14 - 2 * i)) & 1)
            }
            odds.append(o)
            evens.append(e)
        }
        return odds + evens
    }

    /// Reverses `interleave` for `length` bytes starting at `index`.
    static func deinterleave(_ input: [UInt8], index: inout Int, length: Int) -> [UInt8] {
        let half = length / 2
        var out: [UInt8] = []
        out.reserveCapacity(length)
        for i in 0..<half {
            let o = Int(input[index + i])
            let e = Int(input[index + half + i])
            var word = 0
            for bit in 0..<8 {
                word = (word << 2) | (((o >> (7 - bit)) & 1) << 1) | ((e >> (7 - bit)) & 1)
            }
            out.append(UInt8(word >> 8))
            out.append(UInt8(word & 0xff))
        }
        index += length
        return out
    }
}

final class AmigaDecoder: TrackDecoder {
    override func advanceToNextRecord() -> Double {
        seekToPattern(Amiga.sectorPattern)
    }

    override func decodeSectorRecord() {
        guard readRaw48() == Amiga.sectorRecord else { return }
        let rawBits = readRawBits(Amiga.recordSize * 16)
        guard rawBits.count == Amiga.recordSize * 16 else { return }

        let rawBytes = rawBits.toBytes()
        let bytes = MFM.decode(rawBits)
        var index = 0
        let header = Amiga.deinterleave(bytes, index: &index, length: 4)
        let recoveryInfo = Amiga.deinterleave(bytes, index: &index, length: 16)
        sector.id = SectorID(Int(header[1] >> 1), Int(header[1] & 1), Int(header[2]))

        func readChecksum() -> UInt32 {
            var br = ByteReader(Amiga.deinterleave(bytes, index: &index, length: 4))
            return UInt32(truncatingIfNeeded: br.readBe32())
        }
        guard readChecksum() == Amiga.checksum(Array(rawBytes[0..<40])) else { return }
        let wantDataChecksum = readChecksum()
        let gotDataChecksum = Amiga.checksum(Array(rawBytes[56..<(56 + 1024)]))

        // The 16 bytes of sector metadata go after the user data; they're
        // dropped again unless the format uses 528-byte sectors.
        sector.data = Amiga.deinterleave(bytes, index: &index, length: 512) + recoveryInfo
        sector.encodedSize = 512
        sector.status = gotDataChecksum == wantDataChecksum ? .ok : .badChecksum
    }
}

final class AmigaEncoder: TrackEncoder {
    let parameters: AmigaParameters

    init(parameters: AmigaParameters, diskRotationNs: Double) {
        self.parameters = parameters
        super.init(diskRotationNs: diskRotationNs)
    }

    override func encode(layout: TrackLayout, sectors: [Sector]) throws -> Fluxmap {
        // Number of bits in one nominal revolution of a real 200 ms Amiga disk.
        var buffer = BitBuffer(count: Int(200e3 / parameters.clockRateUs))

        func fill(to end: Int) {
            var phase = true
            while buffer.cursor < end {
                buffer.writeRaw([phase])
                phase.toggle()
            }
        }
        func writeInterleaved(_ bytes: [UInt8], checksum: inout UInt32) {
            let mfm = MFM.encode(Amiga.interleave(bytes), lastBit: &buffer.lastBit)
            checksum ^= Amiga.checksum(mfm)
            buffer.writeRaw(mfm.toBits())
        }
        func writeInterleaved(word: UInt32, checksum: inout UInt32) {
            var w = ByteWriter()
            w.writeBe32(Int(word))
            writeInterleaved(w.data, checksum: &checksum)
        }

        fill(to: Int(parameters.postIndexGapMs * 1000 / parameters.clockRateUs))
        buffer.lastBit = false

        for sector in sectors {
            guard sector.data.count == 512 || sector.data.count == 528 else {
                throw FluxError(L("Amiga-Sektoren müssen 512 oder 528 Byte groß sein"))
            }
            var checksum: UInt32 = 0
            buffer.writeRaw(0xaaaa, width: 16)
            buffer.writeRaw(Amiga.sectorRecord, width: 48)

            let header: [UInt8] = [
                0xff,  // Amiga 1.0 format byte
                UInt8(truncatingIfNeeded: (sector.id.cylinder << 1) | sector.id.head),
                UInt8(truncatingIfNeeded: sector.id.sector),
                UInt8(truncatingIfNeeded: Amiga.sectorsPerTrack - sector.id.sector),
            ]
            writeInterleaved(header, checksum: &checksum)
            let recoveryInfo =
                sector.data.count == 528 ? Array(sector.data[512...]) : [UInt8](repeating: 0, count: 16)
            writeInterleaved(recoveryInfo, checksum: &checksum)
            writeInterleaved(word: checksum, checksum: &checksum)

            let data = Array(sector.data[0..<512])
            var scratch = buffer.lastBit
            let dataChecksum = Amiga.checksum(MFM.encode(Amiga.interleave(data), lastBit: &scratch))
            writeInterleaved(word: dataChecksum, checksum: &checksum)
            writeInterleaved(data, checksum: &checksum)
        }

        if buffer.isFull {
            throw FluxError(
                L("Spur \(layout.logical.cylinder).\(layout.logical.head): Daten passen nicht auf die Spur"))
        }
        fill(to: buffer.bits.count)

        var fluxmap = Fluxmap()
        let physical = physicalClockNs(targetClockNs: parameters.clockRateUs * 1e3, targetRotationNs: 200e6)
        fluxmap.appendBits(buffer.bits, clockNs: physical.rounded(.towardZero))
        return fluxmap
    }
}
