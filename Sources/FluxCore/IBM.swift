import Foundation

/// The IBM scheme (ordinary PC floppies and their many relatives), FM or MFM,
/// with separate sector header and data records.
enum IBM {
    static let iam = 0xFC
    static let idam = 0xFE
    static let dam1 = 0xF8
    static let dam2 = 0xFB
    static let trs80dam1 = 0xF9
    static let trs80dam2 = 0xFA
    static let idamLength = 7

    // The markers at the beginning of records have missing clock pulses,
    // which is what lets us find them.
    //
    // MFM: 0xA1 is normally 0x44a9 when encoded; the sync version is 0x4489,
    // which can't be produced by user data. It's repeated three times.
    static let mfmPattern = FluxPattern(bits: 48, pattern: 0x4489_4489_4489)
    // FM: data byte with clock 0xc7.
    static let fmIDAM = FluxPattern(bits: 16, pattern: 0xf57e)
    static let fmDAM1 = FluxPattern(bits: 16, pattern: 0xf56a)
    static let fmDAM2 = FluxPattern(bits: 16, pattern: 0xf56f)
    static let fmTRS80DAM1 = FluxPattern(bits: 16, pattern: 0xf56b)
    static let fmTRS80DAM2 = FluxPattern(bits: 16, pattern: 0xf56e)

    static let anyRecord = FluxMatchers([mfmPattern, fmIDAM, fmDAM1, fmDAM2, fmTRS80DAM1, fmTRS80DAM2])

    static let mfmRecordSeparator: UInt64 = 0x4489
    static let mfmIAMSeparator: UInt64 = 0x5224
    static let fmIAMRecord: UInt64 = 0xf77a
    static let mfmIAMRecord: UInt64 = 0x5552
}

final class IBMDecoder: TrackDecoder {
    let parameters: IBMParameters
    private var currentSectorSize = 512

    init(parameters: IBMParameters, settings: DecoderSettings) {
        self.parameters = parameters
        super.init(settings: settings)
    }

    override func advanceToNextRecord() -> Double {
        seekToPattern(IBM.anyRecord)
    }

    private func readByte(_ bytes: inout [UInt8]) -> Int {
        let b = MFM.decode(readRawBits(16)).first ?? 0
        bytes.append(b)
        return Int(b)
    }

    /// Reads the record marker, skipping the MFM sync bytes if present.
    private func readMark(_ bytes: inout [UInt8]) -> Int {
        var id = readByte(&bytes)
        if id == 0xa1 {
            _ = readByte(&bytes)
            _ = readByte(&bytes)
            id = readByte(&bytes)
        }
        return id
    }

    override func decodeSectorRecord() {
        // The checksum covers the variable-sized prologue too, so we collect
        // everything from the start of the record.
        var bytes: [UInt8] = []
        guard readMark(&bytes) == IBM.idam else { return }

        let start = bytes.count
        bytes += MFM.decode(readRawBits(IBM.idamLength * 16)).padded(from: 0, count: IBM.idamLength)
        var br = ByteReader(bytes, at: start)
        var cylinder = br.read8()
        var head = br.read8()
        let sectorNumber = br.read8()
        currentSectorSize = 1 << ((br.read8() & 7) + 7)
        let gotCrc = Checksum.crc16(bytes[0..<br.pos])
        let wantCrc = br.readBe16()
        if wantCrc == gotCrc { sector.status = .dataMissing }

        if parameters.ignoreSideByte { head = layout.logical.head }
        if parameters.invertSideByte { head ^= 1 }
        if parameters.ignoreTrackByte { cylinder = layout.logical.cylinder }
        sector.id = SectorID(cylinder, head, sectorNumber)
    }

    override func shouldKeep(_ sector: Sector) -> Bool {
        !parameters.ignoreSectors.contains(sector.id.sector)
    }

    override func decodeDataRecord() {
        var bytes: [UInt8] = []
        let id = readMark(&bytes)
        guard [IBM.dam1, IBM.dam2, IBM.trs80dam1, IBM.trs80dam2].contains(id) else { return }

        let start = bytes.count
        let length = currentSectorSize + 2
        bytes += MFM.decode(readRawBits(length * 16)).padded(from: 0, count: length)
        var br = ByteReader(bytes, at: start)
        sector.data = br.read(currentSectorSize)
        sector.encodedSize = currentSectorSize
        let gotCrc = Checksum.crc16(bytes[0..<br.pos])
        let wantCrc = br.readBe16()
        sector.status = wantCrc == gotCrc ? .ok : .badChecksum
    }
}

final class IBMEncoder: TrackEncoder {
    let parameters: IBMParameters

    init(parameters: IBMParameters, diskRotationNs: Double) {
        self.parameters = parameters
        super.init(diskRotationNs: diskRotationNs)
    }

    override func encode(layout: TrackLayout, sectors: [Sector]) throws -> Fluxmap {
        let p = parameters
        var clockNs = p.targetClockPeriodUs * 1000
        if !p.useFM { clockNs /= 2 }
        var buffer = BitBuffer(count: Int(p.targetRotationalPeriodMs * 1e6 / clockNs))

        func decodeMark(_ raw: Int) -> Int {
            var w = ByteWriter()
            w.writeBe16(raw)
            return Int(MFM.decode(w.data.toBits())[0])
        }
        func writeBytes(_ bytes: [UInt8]) {
            if p.useFM { buffer.writeFM(bytes) } else { buffer.writeMFM(bytes) }
        }
        func writeGap(_ count: Int) {
            for _ in 0..<count { buffer.writeRaw(UInt64(p.gapFillByte), width: 16) }
        }
        /// Writes a record. The CRC covers the sync bytes and the marker,
        /// which need special encoding, so the record is built unencoded
        /// first and the prologue is then emitted as raw bits.
        func writeRecord(markRaw: Int, payload: [UInt8]) {
            writeBytes([UInt8](repeating: 0, count: p.useFM ? 6 : 12))
            var record = ByteWriter()
            if !p.useFM { record.write([0xa1, 0xa1, 0xa1]) }
            record.write8(decodeMark(markRaw))
            record.write(payload)
            record.writeBe16(Checksum.crc16(record.data))

            var prologue = 1
            if !p.useFM {
                for _ in 0..<3 { buffer.writeRaw(IBM.mfmRecordSeparator, width: 16) }
                prologue += 3
            }
            buffer.writeRaw(UInt64(markRaw), width: 16)
            writeBytes(Array(record.data[prologue...]))
        }

        var sizeCode = 0
        var s = layout.sectorSize >> 7
        while s > 1 {
            s >>= 1
            sizeCode += 1
        }

        writeGap(p.gap0)
        if p.emitIAM {
            writeBytes([UInt8](repeating: 0, count: p.useFM ? 6 : 12))
            if !p.useFM {
                for _ in 0..<3 { buffer.writeRaw(IBM.mfmIAMSeparator, width: 16) }
            }
            buffer.writeRaw(p.useFM ? IBM.fmIAMRecord : IBM.mfmIAMRecord, width: 16)
            writeGap(p.gap1)
        }

        for (i, sector) in sectors.enumerated() {
            if i != 0 { writeGap(p.gap3) }
            writeRecord(
                markRaw: p.idamByte,
                payload: [
                    UInt8(truncatingIfNeeded: sector.id.cylinder),
                    UInt8(truncatingIfNeeded: sector.id.head ^ (p.invertSideByte ? 1 : 0)),
                    UInt8(truncatingIfNeeded: sector.id.sector),
                    UInt8(sizeCode),
                ])
            writeGap(p.gap2)
            writeRecord(markRaw: p.damByte, payload: sector.data.padded(from: 0, count: layout.sectorSize))
        }

        if buffer.isFull {
            throw FluxError(
                L("Spur \(layout.logical.cylinder).\(layout.logical.head): Daten passen nicht auf die Spur"))
        }
        while !buffer.isFull { writeGap(1) }

        var fluxmap = Fluxmap()
        let physical = physicalClockNs(
            targetClockNs: clockNs, targetRotationNs: p.targetRotationalPeriodMs * 1e6)
        fluxmap.appendBits(buffer.bits, clockNs: physical.rounded(.towardZero))
        return fluxmap
    }
}
