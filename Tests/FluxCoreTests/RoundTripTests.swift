import Foundation
import Testing

@testable import FluxCore
@testable import FluxHardware

/// Deterministic pseudo-random bytes, so failures are reproducible.
private func pseudoRandomBytes(_ count: Int, seed: UInt64) -> [UInt8] {
    var state = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
    return (0..<count).map { _ in
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return UInt8(truncatingIfNeeded: state >> 33)
    }
}

private func makeImage(_ format: DiskFormat) -> DiskImage {
    var image = DiskImage()
    for location in format.layout.logicalLocations {
        for id in format.layout.sectorIDs {
            let seed = UInt64(location.cylinder * 1000 + location.head * 100 + id)
            image.put(
                Sector(
                    id: SectorID(location.cylinder, location.head, id), status: .ok,
                    data: pseudoRandomBytes(format.layout.sectorSize, seed: seed)))
        }
    }
    return image
}

/// An in-memory flux container.
private final class MemoryFlux: FluxSource, FluxSink {
    var tracks: [CylinderHead: Fluxmap] = [:]
    var erased: [CylinderHead] = []
    var availableTracks: [CylinderHead]? { tracks.keys.sorted() }
    func readFlux(_ location: CylinderHead) throws -> Fluxmap { tracks[location] ?? Fluxmap() }
    func writeFlux(_ location: CylinderHead, _ fluxmap: Fluxmap) throws { tracks[location] = fluxmap }
    func erase(_ location: CylinderHead) throws { erased.append(location) }
    func close() {}
}

private func temporaryURL(_ name: String) -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("fluxtest-\(UUID().uuidString)-\(name)")
}

@Test func crcMatchesKnownValue() {
    #expect(Checksum.crc16(Array("123456789".utf8)) == 0x29B1)
}

@Test func mfmSyncPatternIsParsedIntoIntervals() {
    // 0x4489 = 0100 0100 1000 1001: gaps of 4, 3, 4 and 3 cells.
    let pattern = FluxPattern(bits: 16, pattern: 0x4489)
    #expect(pattern.highZeroes == 1)
    #expect(pattern.gaps == [4, 3, 4, 3])
}

@Test func amigaInterleaveRoundTrips() {
    let data = pseudoRandomBytes(512, seed: 7)
    var index = 0
    #expect(Amiga.deinterleave(Amiga.interleave(data), index: &index, length: 512) == data)
    #expect(index == 512)
}

@Test(arguments: DiskFormat.all)
func encodeThenDecodeReproducesImage(format: DiskFormat) throws {
    let image = makeImage(format)
    let flux = MemoryFlux()
    try DiskOperations.write(image, to: flux, format: format)

    let result = try DiskOperations.read(from: flux, format: format)
    #expect(result.badSectors == 0)
    #expect(result.tracks.count == format.layout.tracks * format.layout.sides)
    #expect(
        ImageFiles.bytes(of: result.image, layout: format.layout)
            == ImageFiles.bytes(of: image, layout: format.layout))
    #expect(result.tracks.allSatisfy { $0.unexpected.isEmpty })

    // 40-track formats in an 80-track drive use every other cylinder and
    // erase the ones in between.
    if format.layout.density == .fortyTrack {
        #expect(flux.tracks.keys.allSatisfy { $0.cylinder % 2 == 0 })
        #expect(flux.erased.count == flux.tracks.count)
    }
}

@Test func decodingToleratesDriveSpeedVariation() throws {
    // A disk written in a drive running 3 % slow must still decode.
    let format = DiskFormat.named("ibm.1440")!
    let image = makeImage(format)
    let layout = try format.layout.trackLayout(CylinderHead(3, 1), drive: .eightyTrack)
    let sectors = layout.sectorIDs.map { image[3, 1, $0]! }
    let fluxmap = try format.makeEncoder(diskRotationNs: 206e6).encode(layout: layout, sectors: sectors)
    let decoded = format.makeDecoder().decode(fluxmap, layout: layout)
    #expect(decoded.sectors.filter { $0.status == .ok }.count == 18)
}

@Test func corruptedSectorIsReportedAsBadChecksum() throws {
    let format = DiskFormat.named("ibm.720_135")!
    let image = makeImage(format)
    let layout = try format.layout.trackLayout(CylinderHead(0, 0), drive: .eightyTrack)
    let sectors = layout.sectorIDs.map { image[0, 0, $0]! }
    let good = try format.makeEncoder(diskRotationNs: 200e6).encode(layout: layout, sectors: sectors)

    // Drop a handful of flux transitions in the middle of the track.
    var bytes = good.bytes
    let middle = bytes.count / 2
    for i in middle..<(middle + 40) { bytes[i] &= ~Flux.pulse }
    let decoded = format.makeDecoder().decode(Fluxmap(bytes: bytes), layout: layout)
    let ok = decoded.sectors.filter { $0.status == .ok }.count
    #expect(ok == 8)
    #expect(decoded.sectors.contains { $0.status == .badChecksum })
}

@Test(arguments: ["scp", "flux"])
func fluxFilesRoundTrip(fileExtension: String) throws {
    let format = DiskFormat.named("amiga")!
    let image = makeImage(format)
    let url = temporaryURL("disk.\(fileExtension)")
    defer { try? FileManager.default.removeItem(at: url) }

    let sink = try FluxFiles.openSink(url, density: .eightyTrack, rotationNs: 200e6)
    try DiskOperations.write(image, to: sink, format: format)
    try sink.close()

    let source = try FluxFiles.openSource(url)
    #expect(source.availableTracks?.count == 160)
    let result = try DiskOperations.read(from: source, format: format)
    #expect(result.badSectors == 0)
    #expect(
        ImageFiles.bytes(of: result.image, layout: format.layout)
            == ImageFiles.bytes(of: image, layout: format.layout))
}

@Test func scpHeaderIsWellFormed() throws {
    let url = temporaryURL("header.scp")
    defer { try? FileManager.default.removeItem(at: url) }
    let sink = SCPFluxSink(url: url, density: .eightyTrack)
    var fluxmap = Fluxmap()
    fluxmap.appendBits([Bool](repeating: true, count: 1000), clockNs: 2000)
    try sink.writeFlux(CylinderHead(2, 1), fluxmap)
    try sink.close()

    let data = [UInt8](try Data(contentsOf: url))
    #expect(Array(data[0..<3]) == Array("SCP".utf8))
    #expect(data[5] == 1)  // one revolution
    #expect(data[6] == 5 && data[7] == 5)  // track 2, side 1
    // The checksum covers everything after the 16-byte header.
    var br = ByteReader(data, at: 12)
    #expect(br.readLe32() == data[16...].reduce(0) { ($0 + Int($1)) & 0xffff_ffff })
    // The track header sits where the offset table says it does.
    var offsets = ByteReader(data, at: 16 + 5 * 4)
    let offset = offsets.readLe32()
    #expect(Array(data[offset..<(offset + 3)]) == Array("TRK".utf8))
}

@Test func imageFilesRoundTrip() throws {
    let format = DiskFormat.named("ibm.360")!
    let image = makeImage(format)
    let url = temporaryURL("disk.img")
    defer { try? FileManager.default.removeItem(at: url) }
    try ImageFiles.write(image, layout: format.layout, to: url)
    #expect(try Data(contentsOf: url).count == 368_640)
    let reread = try ImageFiles.read(url, layout: format.layout)
    #expect(reread[39, 1, 9]?.data == image[39, 1, 9]?.data)
}

@Test(arguments: [72_000_000.0, 84_000_000.0])
func greaseweazleStreamRoundTrips(sampleFrequency: Double) throws {
    let format = DiskFormat.named("ibm.1440")!
    let image = makeImage(format)
    let layout = try format.layout.trackLayout(CylinderHead(40, 0), drive: .eightyTrack)
    let sectors = layout.sectorIDs.map { image[40, 0, $0]! }
    let fluxmap = try format.makeEncoder(diskRotationNs: 200e6).encode(layout: layout, sectors: sectors)

    let stream = GW.encodeStream(fluxmap, sampleFrequency: sampleFrequency)
    #expect(stream.last == 0)
    #expect(!stream.dropLast().contains(0))

    let decoded = format.makeDecoder().decode(
        try GW.decodeStream(stream, sampleFrequency: sampleFrequency), layout: layout)
    #expect(decoded.sectors.filter { $0.status == .ok }.count == 18)
}

@Test func greaseweazleStreamCarriesIndexAndLongGaps() throws {
    // 100 ticks, an index 5000 ticks into a long gap, then two more pulses.
    var stream: [UInt8] = [100]
    stream += [255, 1, 0x11, 0x4f, 1, 1]  // index: 28-bit value 5000
    stream += [255, 2, 0x21, 0x9d, 1, 1, 249]  // space 10000, then a pulse after 249
    stream += [250, 1, 0]  // a 250-tick interval
    let fluxmap = try GW.decodeStream(stream, sampleFrequency: 12_000_000)
    #expect(fluxmap.pulseIntervals() == [100, 10249, 250])
    #expect(fluxmap.indexMarksNs().count == 1)
    #expect(abs(fluxmap.indexMarksNs()[0] - 5100 * Flux.nsPerTick) < 1)
}

// MARK: - Format detection

@Test(arguments: DiskFormat.all)
func formatIsDetected(format: DiskFormat) throws {
    let flux = MemoryFlux()
    try DiskOperations.write(makeImage(format), to: flux, format: format)

    let result = try FormatDetector.detect(from: flux)
    let best = try #require(result.best)
    // Some formats are physically identical (720 kB from a 3.5" or a 5.25"
    // drive), so compare what matters: the geometry.
    #expect(best.layout == format.layout)
    #expect(best.encoding == format.encoding || best.layout == format.layout)
    #expect(result.candidates.contains { $0.format.id == format.id })
    #expect(result.diskDensity == format.layout.density)
    #expect(result.candidates[0].clockError < 0.02)
}

@Test func blankDiskHasNoCandidates() throws {
    // Flux with no structure at all.
    let flux = MemoryFlux()
    var noise = Fluxmap()
    for interval in pseudoRandomBytes(50_000, seed: 3) {
        noise.appendInterval(20 + Int(interval % 40))
        noise.appendPulse()
    }
    flux.tracks[CylinderHead(0, 0)] = noise
    flux.tracks[CylinderHead(0, 1)] = noise
    #expect(try FormatDetector.detect(from: flux).candidates.isEmpty)
    #expect(throws: FluxError.self) { try FormatDetector.detect(from: MemoryFlux()) }
}

// MARK: - Verify after write

/// A drive that damages chosen tracks the first few times they are written.
private final class FlakyDrive: FluxSource, FluxSink {
    var tracks: [CylinderHead: Fluxmap] = [:]
    var failuresLeft: [CylinderHead: Int] = [:]
    var writes: [CylinderHead: Int] = [:]
    var availableTracks: [CylinderHead]? { nil }

    func writeFlux(_ location: CylinderHead, _ fluxmap: Fluxmap) throws {
        writes[location, default: 0] += 1
        var bytes = fluxmap.bytes
        if let left = failuresLeft[location], left > 0 {
            failuresLeft[location] = left - 1
            let middle = bytes.count / 2
            for i in middle..<(middle + 40) { bytes[i] &= ~Flux.pulse }
        }
        tracks[location] = Fluxmap(bytes: bytes)
    }

    func readFlux(_ location: CylinderHead) throws -> Fluxmap { tracks[location] ?? Fluxmap() }
    func close() {}
}

@Test func verifyRewritesBadTracksAndReportsHopelessOnes() throws {
    let format = DiskFormat.named("ibm.720_135")!
    let image = makeImage(format)
    let drive = FlakyDrive()
    drive.failuresLeft[CylinderHead(5, 0)] = 1  // fine on the second attempt
    drive.failuresLeft[CylinderHead(7, 1)] = 100  // never works
    var settings = DecoderSettings()
    settings.retries = 2

    let result = try DiskOperations.write(
        image, to: drive, format: format, verifyWith: drive, settings: settings)
    #expect(result.failedTracks == [CylinderHead(7, 1)])
    #expect(drive.writes[CylinderHead(5, 0)] == 2)
    #expect(drive.writes[CylinderHead(7, 1)] == 3)
    #expect(drive.writes[CylinderHead(6, 0)] == 1)

    // Without verification the damage goes unnoticed.
    let blind = FlakyDrive()
    blind.failuresLeft[CylinderHead(5, 0)] = 1
    #expect(try DiskOperations.write(image, to: blind, format: format).failedTracks.isEmpty)
    #expect(blind.writes[CylinderHead(5, 0)] == 1)
}

@Test func verifyCatchesTrackThatKeepsOldData() throws {
    // A drive that silently ignores writes (think: write-protect sensor
    // broken) still holds valid, but different, data.
    final class DeafDrive: FluxSource, FluxSink {
        var old: [CylinderHead: Fluxmap] = [:]
        var availableTracks: [CylinderHead]? { nil }
        func writeFlux(_ location: CylinderHead, _ fluxmap: Fluxmap) throws {}
        func readFlux(_ location: CylinderHead) throws -> Fluxmap { old[location] ?? Fluxmap() }
        func close() {}
    }
    let format = DiskFormat.named("amiga")!
    let before = MemoryFlux()
    var oldImage = DiskImage()
    for location in format.layout.logicalLocations {
        for id in format.layout.sectorIDs {
            oldImage.put(
                Sector(
                    id: SectorID(location.cylinder, location.head, id), status: .ok,
                    data: [UInt8](repeating: 0xe5, count: 512)))
        }
    }
    try DiskOperations.write(oldImage, to: before, format: format)
    let drive = DeafDrive()
    drive.old = before.tracks
    var settings = DecoderSettings()
    settings.retries = 0

    let result = try DiskOperations.write(
        makeImage(format), to: drive, format: format, verifyWith: drive, settings: settings)
    #expect(result.failedTracks.count == 160)
}

// MARK: - Re-reading bad tracks

/// A drive in which chosen tracks only read cleanly after a number of tries.
private final class StubbornDrive: FluxSource {
    var tracks: [CylinderHead: Fluxmap] = [:]
    /// Number of damaged reads each track gives before a good one.
    var badReads: [CylinderHead: Int] = [:]
    /// Where the damage goes, as a fraction of the track; varying it per read
    /// makes different sectors fail each time.
    var damageAt: [Double] = [0.5]
    var reads: [CylinderHead: Int] = [:]
    var repositioned: [CylinderHead] = []

    var canRetry: Bool { true }
    var availableTracks: [CylinderHead]? { nil }

    func readFlux(_ location: CylinderHead) throws -> Fluxmap {
        let count = reads[location, default: 0]
        reads[location] = count + 1
        guard var bytes = tracks[location]?.bytes else { return Fluxmap() }
        if count < badReads[location, default: 0] {
            let start = Int(Double(bytes.count) * damageAt[count % damageAt.count])
            for i in start..<(start + 40) { bytes[i] &= ~Flux.pulse }
        }
        return Fluxmap(bytes: bytes)
    }

    func prepareRetry(_ location: CylinderHead) throws { repositioned.append(location) }
    func close() {}
}

private func makeStubbornDrive(_ format: DiskFormat, image: DiskImage) throws -> StubbornDrive {
    let flux = MemoryFlux()
    try DiskOperations.write(image, to: flux, format: format)
    let drive = StubbornDrive()
    drive.tracks = flux.tracks
    return drive
}

@Test func rereadOnlyTouchesBadTracksAndStopsWhenClean() throws {
    let format = DiskFormat.named("ibm.720_135")!
    let image = makeImage(format)
    let drive = try makeStubbornDrive(format, image: image)
    drive.badReads[CylinderHead(12, 1)] = 3
    drive.badReads[CylinderHead(40, 0)] = 1
    var settings = DecoderSettings()
    settings.retries = 0

    let first = try DiskOperations.read(from: drive, format: format, settings: settings)
    #expect(first.tracks.filter { !$0.isGood }.map(\.location) == [CylinderHead(12, 1), CylinderHead(40, 0)])
    #expect(drive.repositioned.isEmpty)

    let second = try DiskOperations.reread(first, from: drive, format: format, settings: settings, passes: 10)
    #expect(second.badSectors == 0)
    #expect(
        ImageFiles.bytes(of: second.image, layout: format.layout)
            == ImageFiles.bytes(of: image, layout: format.layout))
    // 12.1 needed three more reads, 40.0 one; nothing else was read again,
    // and the passes stopped as soon as the disk was clean.
    #expect(drive.reads[CylinderHead(12, 1)] == 4)
    #expect(drive.reads[CylinderHead(40, 0)] == 2)
    #expect(drive.reads[CylinderHead(13, 1)] == 1)
    #expect(drive.reads.values.reduce(0, +) == 160 + 4)
    #expect(second.tracks.first { $0.location == CylinderHead(12, 1) }?.attempts == 4)
    // Every re-read approached the track afresh.
    #expect(drive.repositioned.count == 4)
}

@Test func rereadCombinesSectorsFromDifferentPasses() throws {
    // The track never reads cleanly in one go, but a different sector fails
    // each time, so between two reads every sector has been seen good.
    let format = DiskFormat.named("ibm.720_135")!
    let image = makeImage(format)
    let drive = try makeStubbornDrive(format, image: image)
    drive.badReads[CylinderHead(3, 0)] = 1000
    drive.damageAt = [0.3, 0.7]
    var settings = DecoderSettings()
    settings.retries = 0

    let first = try DiskOperations.read(from: drive, format: format, settings: settings)
    #expect(first.badSectors == 1)
    let second = try DiskOperations.reread(first, from: drive, format: format, settings: settings, passes: 1)
    #expect(second.badSectors == 0)
    #expect(second.image[3, 0, 5]?.data == image[3, 0, 5]?.data)
}

@Test func rereadGivesUpAfterItsPasses() throws {
    let format = DiskFormat.named("amiga")!
    let drive = try makeStubbornDrive(format, image: makeImage(format))
    drive.badReads[CylinderHead(0, 0)] = 1000
    var settings = DecoderSettings()
    settings.retries = 0

    let first = try DiskOperations.read(from: drive, format: format, settings: settings)
    let second = try DiskOperations.reread(first, from: drive, format: format, settings: settings, passes: 3)
    #expect(second.badSectors == first.badSectors)
    #expect(second.badSectors > 0)
    #expect(drive.reads[CylinderHead(0, 0)] == 4)
}

// MARK: - Drive selection, hints and warnings

@Test func driveSelectionFollowsHostToolNaming() {
    typealias S = DriveSettings.Selection
    // Letters mean a PC cable with a twist, digits a straight Shugart cable.
    #expect(S.a.busType == .ibmPC && S.a.unit == 0)
    #expect(S.b.busType == .ibmPC && S.b.unit == 1)
    #expect(S.ds0.busType == .shugart && S.ds0.unit == 0)
    #expect(S.ds2.busType == .shugart && S.ds2.unit == 2)
    #expect(S(rawValue: "1") == .ds1)
    #expect(S(rawValue: "c") == nil)
    #expect(DriveSettings().selection == .a)
}

@Test func commonDeviceErrorsCarryAHint() {
    L10n.with(.german) {
    let noIndex = GW.CommandError(command: 7, code: 2).localizedDescription
    #expect(noIndex.contains("Kein Indexsignal"))
    #expect(noIndex.contains("Laufwerk gewählt"))
    #expect(GW.CommandError(command: 2, code: 3).localizedDescription.contains("Strom"))
    #expect(GW.CommandError(command: 7, code: 4).localizedDescription.contains("USB"))
    // Errors without a known cause stay short.
    #expect(GW.CommandError(command: 0, code: 1).localizedDescription == "Greaseweazle: Unbekanntes Kommando")
    }
}

@Test func writingFortyTrackDisksInEightyTrackDrivesIsFlagged() {
    L10n.with(.german) {
    #expect(DiskFormat.named("ibm.360")!.writeWarning(drive: .eightyTrack) != nil)
    #expect(DiskFormat.named("ibm.360")!.writeWarning(drive: .fortyTrack) == nil)
    #expect(DiskFormat.named("ibm.1440")!.writeWarning(drive: .eightyTrack) == nil)
    #expect(WriteResult().failureDescription == nil)
    #expect(WriteResult(failedTracks: [CylinderHead(1, 0)]).failureDescription?.contains("1 Spuren") == true)
    }
}

// MARK: - Captures with a single index mark

/// Wraps a clean one-revolution track into what FluxEngine's files hold:
/// `lead` of the track's end, an index mark, then the track and a bit more,
/// 1.2 revolutions in all.
private func overlongCapture(of track: Fluxmap, leadBytes: Int, totalBytes: Int) -> Fluxmap {
    let bytes = track.bytes
    var capture = Array(bytes[(bytes.count - leadBytes)...])
    capture[capture.count - 1] |= Flux.index
    var i = 0
    while capture.count < totalBytes {
        capture.append(bytes[i % bytes.count])
        i += 1
    }
    return Fluxmap(bytes: capture)
}

@Test(arguments: [0, 3000, 12000])
func oneRevolutionIsCutFromCaptureWithSingleIndexMark(leadBytes: Int) throws {
    let format = DiskFormat.named("amiga")!
    let clean = MemoryFlux()
    try DiskOperations.write(makeImage(format), to: clean, format: format)
    let track = try #require(clean.tracks[CylinderHead(0, 0)])
    let capture = overlongCapture(
        of: track, leadBytes: max(leadBytes, 1), totalBytes: track.bytes.count * 12 / 10)
    #expect(capture.indexMarksNs().count == 1)

    // Without the period there is nothing to go by.
    #expect(capture.firstRevolution().bytes.count == capture.bytes.count)

    let cut = capture.firstRevolution(periodNs: track.durationNs)
    #expect(abs(cut.durationNs - track.durationNs) < 20_000)
    #expect(cut.indexMarksNs().isEmpty)
    // It starts at the index mark, so it is the original track again,
    // give or take the byte the cut fell on.
    #expect(Array(cut.bytes[10..<5000]) == Array(track.bytes[10..<5000]))
    let layout = try format.layout.trackLayout(CylinderHead(0, 0), drive: .eightyTrack)
    let sectors = format.makeDecoder(settings: DecoderSettings()).decode(cut, layout: layout).sectors
    #expect(Set(sectors.filter { $0.status == .ok }.map(\.id.sector)).count >= 10)
}

@Test func detectionUsesRecordedRotationForSingleIndexCaptures() throws {
    final class RecordedFlux: FluxSource {
        var tracks: [CylinderHead: Fluxmap] = [:]
        var recordedRotationNs: Double?
        var availableTracks: [CylinderHead]? { nil }
        func readFlux(_ location: CylinderHead) throws -> Fluxmap { tracks[location] ?? Fluxmap() }
        func close() {}
    }
    let format = DiskFormat.named("amiga")!
    let clean = MemoryFlux()
    try DiskOperations.write(makeImage(format), to: clean, format: format)
    let source = RecordedFlux()
    for (location, track) in clean.tracks where location.cylinder <= 2 {
        source.tracks[location] = overlongCapture(
            of: track, leadBytes: 3000, totalBytes: track.bytes.count * 12 / 10)
    }

    // FluxEngine's files may record no period at all; then it is measured
    // from where the flux starts to repeat.
    let track = try #require(source.tracks[CylinderHead(0, 0)])
    let measured = try #require(track.revolutionNs())
    #expect(abs(measured - 200e6) < 0.2e6)
    let estimated = try #require(FormatDetector.detect(from: source).candidates.first)
    #expect(estimated.format.id == "amiga")
    #expect(estimated.clockError < 0.02)

    // A period stored in the file takes precedence.
    source.recordedRotationNs = 200e6
    #expect(track.revolutionNs(recorded: 150e6) == 150e6)
    let candidate = try #require(FormatDetector.detect(from: source).candidates.first)
    #expect(candidate.clockError < 0.02)

    // A single revolution never repeats, so there is nothing to measure.
    #expect(clean.tracks[CylinderHead(0, 0)]?.revolutionNs() == nil)
}

// MARK: - Firmware updates

@Test func firmwareVersionsParseAndCompare() {
    #expect(FirmwareVersion(tag: "v1.6") == FirmwareVersion(major: 1, minor: 6))
    #expect(FirmwareVersion(tag: "1.10")! > FirmwareVersion(tag: "v1.9")!)
    #expect(FirmwareVersion(tag: "v2.0")! > FirmwareVersion(tag: "v1.22")!)
    #expect(FirmwareVersion(tag: "latest") == nil)
    #expect(FirmwareVersion(major: 1, minor: 6).description == "1.6")
}

@Test func firmwareStatusSaysWhenToUpdate() throws {
    try L10n.with(.german) {
    let installed = FirmwareVersion(major: 1, minor: 6)
    let json = Data(
        #"{"tag_name":"v1.7","html_url":"https://github.com/keirf/greaseweazle-firmware/releases/tag/v1.7","body":"x"}"#.utf8)
    let release = try FirmwareCheck.parseRelease(json)
    #expect(release.version == FirmwareVersion(major: 1, minor: 7))
    #expect(release.page.absoluteString.hasSuffix("/tag/v1.7"))

    let newer = FirmwareStatus(installed: installed, latest: release.version, releasePage: release.page)
    #expect(newer.updateAvailable)
    #expect(newer.summary.contains("1.7") && newer.summary.contains("1.6"))
    #expect(!FirmwareStatus(installed: installed, latest: installed).updateAvailable)
    // A newer firmware than the last release (self-built) is no reason to nag.
    #expect(!FirmwareStatus(installed: FirmwareVersion(major: 1, minor: 8), latest: installed).updateAvailable)
    // Offline: no claim either way.
    #expect(!FirmwareStatus(installed: installed).updateAvailable)
    #expect(FirmwareStatus(installed: installed).summary.contains("nicht möglich"))

    // Links never leave the project's release pages, and junk is rejected.
    let odd = Data(#"{"tag_name":"v1.7","html_url":"https://example.com/get"}"#.utf8)
    #expect(try FirmwareCheck.parseRelease(odd).page == FirmwareCheck.releasesPage)
    #expect(throws: FluxError.self) { try FirmwareCheck.parseRelease(Data("<html>".utf8)) }
    }
}

// MARK: - Filesystems

/// Builds just enough of an AmigaDOS disk to hold a directory and files.
private struct AmigaDiskBuilder {
    var bytes = [UInt8](repeating: 0, count: 1760 * 512)
    let ffs: Bool
    var nextFree = 882

    init(ffs: Bool, name: String) {
        self.ffs = ffs
        bytes.replaceSubrange(0..<4, with: [0x44, 0x4f, 0x53, ffs ? 1 : 0])
        put(880, 0, 2)
        put(880, 12, 72)
        put(880, 508, 1)
        putName(880, name)
    }

    mutating func put(_ block: Int, _ offset: Int, _ value: Int) {
        let v = UInt32(truncatingIfNeeded: value)
        bytes.replaceSubrange(
            (block * 512 + offset)..<(block * 512 + offset + 4),
            with: [UInt8(v >> 24), UInt8(v >> 16 & 0xff), UInt8(v >> 8 & 0xff), UInt8(v & 0xff)])
    }

    mutating func putName(_ block: Int, _ name: String) {
        let text = Array(name.utf8)
        bytes[block * 512 + 432] = UInt8(text.count)
        bytes.replaceSubrange((block * 512 + 433)..<(block * 512 + 433 + text.count), with: text)
    }

    mutating func allocate() -> Int {
        nextFree += 1
        return nextFree - 1
    }

    /// Hooks a header into a directory's hash table; the slot doesn't matter
    /// to a reader, so each entry simply takes the next free one.
    mutating func link(_ header: Int, into parent: Int) {
        var slot = 0
        while bytes[(parent * 512 + 24 + slot * 4)..<(parent * 512 + 28 + slot * 4)].contains(where: { $0 != 0 }) {
            slot += 1
        }
        put(parent, 24 + slot * 4, header)
        put(header, 500, parent)
    }

    mutating func addDirectory(_ name: String, in parent: Int = 880) -> Int {
        let header = allocate()
        put(header, 0, 2)
        put(header, 508, 2)
        putName(header, name)
        link(header, into: parent)
        return header
    }

    mutating func addFile(_ name: String, _ data: [UInt8], in parent: Int = 880) {
        let header = allocate()
        put(header, 0, 2)
        put(header, 508, -3)
        put(header, 324, data.count)
        put(header, 420, 5000)  // days since 1978
        putName(header, name)
        link(header, into: parent)

        let payload = ffs ? 512 : 488
        var listBlock = header
        var listed = 0
        var sequence = 1
        for start in stride(from: 0, to: data.count, by: payload) {
            if listed == 72 {
                let next = allocate()
                put(next, 0, 16)
                put(next, 508, -3)
                put(listBlock, 504, next)
                listBlock = next
                listed = 0
            }
            let block = allocate()
            let chunk = Array(data[start..<min(start + payload, data.count)])
            if ffs {
                bytes.replaceSubrange((block * 512)..<(block * 512 + chunk.count), with: chunk)
            } else {
                put(block, 0, 8)
                put(block, 4, header)
                put(block, 8, sequence)
                put(block, 12, chunk.count)
                bytes.replaceSubrange((block * 512 + 24)..<(block * 512 + 24 + chunk.count), with: chunk)
            }
            put(listBlock, 308 - listed * 4, block)
            listed += 1
            put(listBlock, 8, listed)
            sequence += 1
        }
    }
}

@Test(arguments: [false, true])
func amigaFilesAreListedAndRead(ffs: Bool) throws {
    var disk = AmigaDiskBuilder(ffs: ffs, name: "Workbench")
    let small = Array("Hallo Amiga\n".utf8)
    let large = pseudoRandomBytes(45_000, seed: 21)  // needs an extension block
    disk.addFile("Startup-Sequence", small)
    let tools = disk.addDirectory("Tools")
    disk.addFile("BigTool", large, in: tools)

    let volume = try #require(Filesystems.open(disk.bytes))
    #expect(volume.kind.contains(ffs ? "FFS" : "OFS"))
    #expect(volume.name == "Workbench")
    #expect(volume.entries.map(\.name) == ["Startup-Sequence", "Tools"])
    #expect(volume.warnings.isEmpty)
    let files = volume.allFiles
    #expect(files.map(\.path) == ["Startup-Sequence", "Tools/BigTool"])
    #expect(try volume.contents(of: files[0]) == small)
    #expect(try volume.contents(of: files[1]) == large)
    // 5000 days after 1 January 1978.
    #expect(files[0].modified == DateComponents(calendar: Calendar(identifier: .gregorian), year: 1978, month: 1, day: 5001).date)
}

// MARK: - Changing an AmigaDOS volume

/// An empty disk as "Format" leaves it; `flags` is the last byte of "DOS".
private func blankAmigaDisk(flags: UInt8) -> [UInt8] {
    var disk = AmigaDiskBuilder(ffs: flags & 1 != 0, name: "Leer")
    disk.bytes[3] = flags
    disk.put(880, 312, -1)  // bitmap valid
    disk.put(880, 316, 881)
    for block in 2..<1760 where block != 880 && block != 881 {
        disk.bytes[881 * 512 + 4 + (block - 2) / 32 * 4 + 3 - (block - 2) % 32 / 8] |= 1 << ((block - 2) % 8)
    }
    disk.seal(880, at: 20)
    disk.seal(881, at: 0)
    return disk.bytes
}

extension AmigaDiskBuilder {
    func get(_ block: Int, _ offset: Int) -> Int {
        bytes[(block * 512 + offset)..<(block * 512 + offset + 4)].reduce(0) { $0 << 8 | Int($1) }
    }

    func sum(_ block: Int) -> Int { stride(from: 0, to: 512, by: 4).reduce(0) { $0 + get(block, $1) } & 0xffff_ffff }

    mutating func seal(_ block: Int, at offset: Int) {
        put(block, offset, 0)
        put(block, offset, -sum(block))
    }
}

/// What the Amiga would object to, looked for without the code under test:
/// checksums, back pointers, hash slots, OFS data headers, and a bitmap that
/// marks exactly the blocks in use.
private func amigaProblems(_ bytes: [UInt8]) -> [String] {
    var disk = AmigaDiskBuilder(ffs: bytes[3] & 1 != 0, name: "")
    disk.bytes = bytes
    var problems: [String] = []
    var used: Set<Int> = [880, 881]
    func check(_ condition: Bool, _ text: String) { if !condition { problems.append(text) } }
    func use(_ block: Int) { check(block > 1 && block < 1760 && used.insert(block).inserted, "block \(block) used twice") }

    func directory(_ parent: Int) {
        for slot in 0..<72 {
            var header = disk.get(parent, 24 + slot * 4)
            while header != 0 {
                use(header)
                guard problems.isEmpty else { return }
                check(disk.sum(header) == 0, "checksum of \(header)")
                check(disk.get(header, 0) == 2 && disk.get(header, 4) == header, "header \(header)")
                check(disk.get(header, 500) == parent, "parent of \(header)")
                let length = Int(bytes[header * 512 + 432])
                var hash = length
                for char in bytes[(header * 512 + 433)..<(header * 512 + 433 + length)] {
                    let accented = bytes[3] & 2 != 0 && char >= 224 && char != 247 && char != 255
                    hash = (hash * 13 + Int((97...122).contains(char) || accented ? char - 32 : char)) & 0x7ff
                }
                check(hash % 72 == slot, "slot of \(header)")
                if disk.get(header, 508) == 2 { directory(header) } else { file(header) }
                header = disk.get(header, 496)
            }
        }
    }
    func file(_ header: Int) {
        var data: [Int] = []
        var list = header
        while list != 0 {
            let count = disk.get(list, 8)
            for index in 0..<72 {
                let block = disk.get(list, 308 - index * 4)
                check((block != 0) == (index < count), "list \(list)")
                if block != 0 { use(block); data.append(block) }
            }
            list = disk.get(list, 504)
            guard list != 0 else { break }
            use(list)
            check(disk.get(list, 0) == 16 && disk.get(list, 4) == list && disk.get(list, 500) == header, "extension \(list)")
            check(disk.get(list, 508) == 0xffff_fffd && disk.sum(list) == 0, "extension \(list)")
        }
        check(disk.get(header, 508) == 0xffff_fffd, "type of \(header)")
        check(disk.get(header, 16) == data.first ?? 0, "first data block of \(header)")
        let payload = disk.ffs ? 512 : 488
        let size = disk.get(header, 324)
        check(data.count == (size + payload - 1) / payload, "size of \(header)")
        guard !disk.ffs else { return }
        for (index, block) in data.enumerated() {
            let expected = [8, header, index + 1, min(size - index * 488, 488), index + 1 < data.count ? data[index + 1] : 0]
            check((0..<5).map { disk.get(block, $0 * 4) } == expected && disk.sum(block) == 0, "data block \(block)")
        }
    }
    check(disk.sum(880) == 0 && disk.sum(881) == 0 && disk.get(880, 312) == 0xffff_ffff, "root or bitmap")
    directory(880)
    for block in 2..<1760 {
        let free = disk.get(881, 4 + (block - 2) / 32 * 4) >> ((block - 2) % 32) & 1 == 1
        check(free != used.contains(block), "bitmap at \(block)")
    }
    return problems
}

@Test(arguments: [0, 1, 2, 3] as [UInt8])
func amigaFilesAndDirectoriesAreAddedAndDeleted(flags: UInt8) throws {
    let blank = blankAmigaDisk(flags: flags)
    let original = try #require(Filesystems.open(blank) as? any EditableVolume)
    #expect(original.changeObstacle == nil)
    let room = original.freeBytes
    let date = try #require(
        Calendar(identifier: .gregorian).date(
            from: DateComponents(year: 2026, month: 7, day: 20, hour: 21, minute: 30, second: 15)))

    // The sizes around which the number of blocks changes: a full data block,
    // and a full list of 72.
    let payload = flags & 1 != 0 ? 512 : 488
    let sizes = [0, 1, payload, payload + 1, 72 * payload, 72 * payload + 1, 200 * payload + 7]
    var volume = try original.addingDirectory(named: "Größe", modified: date, in: nil)
    for size in sizes {
        let folder = try #require(volume.entry(at: "Größe"))
        volume = try volume.addingFile(
            named: "Datei mit \(size)", data: pseudoRandomBytes(size, seed: UInt64(size)), modified: date, in: folder)
    }
    // Enough names for several to share a slot.
    for index in 0..<100 { volume = try volume.addingFile(named: "n\(index)", data: [], modified: date, in: nil) }
    #expect(amigaProblems(volume.bytes) == [])
    #expect(volume.allFiles.count == 100 + sizes.count)
    for size in sizes {
        let file = try #require(volume.entry(at: "Größe/Datei mit \(size)"))
        #expect(try volume.contents(of: file) == pseudoRandomBytes(size, seed: UInt64(size)))
        #expect(file.modified == date)
    }

    // Every third name goes, from the heads, middles and ends of the chains.
    for index in stride(from: 0, to: 100, by: 3) {
        volume = try volume.deleting(try #require(volume.entry(at: "n\(index)")))
    }
    #expect(amigaProblems(volume.bytes) == [])
    #expect(volume.entries.count == 1 + 66)
    for entry in volume.entries { volume = try volume.deleting(entry) }
    #expect(amigaProblems(volume.bytes) == [])
    #expect(volume.entries.isEmpty)
    #expect(volume.freeBytes == room)
    // The volume we started from has not changed.
    #expect(original.bytes == blank)
}

@Test(arguments: [0, 1] as [UInt8])
func amigaDisksFillUpToTheLastBlock(flags: UInt8) throws {
    let volume = try #require(Filesystems.open(blankAmigaDisk(flags: flags)) as? any EditableVolume)
    let date = Date(timeIntervalSince1970: 1_000_000_000)
    let data = pseudoRandomBytes(volume.freeBytes, seed: 3)
    #expect(throws: FluxError.self) { try volume.addingFile(named: "Voll", data: data + [0], modified: date, in: nil) }
    let full = try volume.addingFile(named: "Voll", data: data, modified: date, in: nil)
    #expect(full.freeBytes == 0)
    #expect(amigaProblems(full.bytes) == [])
    #expect(try full.contents(of: full.entries[0]) == data)
}

@Test func amigaNamesAreChecked() throws {
    let date = Date(timeIntervalSince1970: 1_000_000_000)
    func disk(_ flags: UInt8) throws -> any EditableVolume {
        try #require(Filesystems.open(blankAmigaDisk(flags: flags)) as? any EditableVolume)
    }
    let old = try disk(0)
    for name in ["", "a/b", "a:b", "Preis in €", "Zeile\n", String(repeating: "x", count: 31)] {
        #expect(throws: FluxError.self, "\(name)") { try old.addingFile(named: name, data: [], modified: date, in: nil) }
    }
    _ = try old.addingFile(named: String(repeating: "x", count: 30), data: [], modified: date, in: nil)
    // The Mac takes accented letters apart; the Amiga has one byte for them.
    let umlaut = try old.addingFile(named: "a\u{308}", data: [], modified: date, in: nil)
    #expect(umlaut.entries[0].name.unicodeScalars.map(\.value) == [0xe4])
    #expect(throws: FluxError.self) {
        try old.addingFile(named: "Test", data: [], modified: date, in: nil)
            .addingDirectory(named: "tEST", modified: date, in: nil)
    }
    // Only the international mode knows that ä and Ä are the same letter.
    let both = try umlaut.addingFile(named: "Ä", data: [1], modified: date, in: nil)
    #expect(both.entry(at: "Ä")?.size == 1 && both.entry(at: "ä")?.size == 0)
    let international = try disk(2).addingFile(named: "ä", data: [], modified: date, in: nil)
    #expect(throws: FluxError.self) { try international.addingFile(named: "Ä", data: [], modified: date, in: nil) }
}

@Test func amigaDisksInDoubtAreLeftAlone() throws {
    func volume(_ change: (inout AmigaDiskBuilder) -> Void) throws -> any EditableVolume {
        let date = Date(timeIntervalSince1970: 1_000_000_000)
        let blank = try #require(Filesystems.open(blankAmigaDisk(flags: 1)) as? any EditableVolume)
        var disk = AmigaDiskBuilder(ffs: true, name: "")
        disk.bytes = try blank.addingFile(named: "a", data: [1], modified: date, in: nil).bytes  // blocks 882, 883
        change(&disk)
        return try #require(Filesystems.open(disk.bytes) as? any EditableVolume)
    }
    #expect(try volume { _ in }.changeObstacle == nil)
    // Directory cache, long names.
    #expect(try volume { $0.bytes[3] = 5 }.changeObstacle != nil)
    #expect(try volume { $0.bytes[3] = 7 }.changeObstacle != nil)
    // Not validated; a block in use marked free; a bad checksum in a header.
    #expect(try volume { $0.put(880, 312, 0); $0.seal(880, at: 20) }.changeObstacle != nil)
    let used = try volume { $0.put(881, 4 + 27 * 4, -1); $0.seal(881, at: 0) }
    #expect(used.changeObstacle != nil)
    #expect(throws: FluxError.self) { try used.deleting(used.entries[0]) }
    #expect(try volume { $0.put(882, 320, 1) }.changeObstacle != nil)
    // Blocks marked used that belong to no file are no obstacle.
    #expect(try volume { $0.put(881, 4, 0); $0.seal(881, at: 0) }.changeObstacle == nil)
    // A file with a hard link to it stays; so does an entry that is gone.
    let linked = try volume { $0.put(882, 472, 900); $0.seal(882, at: 20) }
    #expect(throws: FluxError.self) { try linked.deleting(linked.entries[0]) }
    let plain = try volume { _ in }
    #expect(throws: FluxError.self) { try plain.deleting(plain.entries[0]).deleting(plain.entries[0]) }
}

/// A 720 kB FAT12 disk with a file, a directory, and a long file name.
private func makeFATDisk(file: [UInt8], nested: [UInt8]) -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: 1440 * 512)
    func put16(_ offset: Int, _ value: Int) {
        bytes[offset] = UInt8(value & 0xff)
        bytes[offset + 1] = UInt8(value >> 8 & 0xff)
    }
    put16(11, 512)
    bytes[13] = 2  // sectors per cluster
    put16(14, 1)
    bytes[16] = 2
    put16(17, 112)
    put16(19, 1440)
    bytes[21] = 0xf9
    put16(22, 3)
    let fat = 512
    let root = 512 * 7
    let data = root + 112 * 32

    func setFAT(_ cluster: Int, _ value: Int) {
        let offset = fat + cluster * 3 / 2
        let old = Int(bytes[offset]) | Int(bytes[offset + 1]) << 8
        put16(offset, cluster & 1 == 0 ? (old & 0xf000) | value : (old & 0x000f) | value << 4)
    }
    var nextCluster = 2
    func store(_ content: [UInt8]) -> Int {
        let first = nextCluster
        let count = max((content.count + 1023) / 1024, 1)
        for i in 0..<count { setFAT(first + i, i == count - 1 ? 0xfff : first + i + 1) }
        bytes.replaceSubrange((data + (first - 2) * 1024)..<(data + (first - 2) * 1024 + content.count), with: content)
        nextCluster += count
        return first
    }
    func entry(_ name: String, attributes: UInt8, cluster: Int, size: Int) -> [UInt8] {
        var e = [UInt8](repeating: 0, count: 32)
        e.replaceSubrange(0..<11, with: Array(name.utf8))
        e[11] = attributes
        e[24] = 0x21  // 1 January 1990
        e[25] = 0x14
        e[26] = UInt8(cluster & 0xff)
        e[27] = UInt8(cluster >> 8)
        e[28] = UInt8(size & 0xff)
        e[29] = UInt8(size >> 8 & 0xff)
        e[30] = UInt8(size >> 16 & 0xff)
        return e
    }
    func longEntry(_ name: String) -> [UInt8] {
        var units = Array(name.utf16) + [0]
        while units.count < 13 { units.append(0xffff) }
        var e = [UInt8](repeating: 0, count: 32)
        e[0] = 0x41
        e[11] = 0x0f
        for (unit, position) in zip(units, [1, 3, 5, 7, 9, 14, 16, 18, 20, 22, 24, 28, 30]) {
            e[position] = UInt8(unit & 0xff)
            e[position + 1] = UInt8(unit >> 8)
        }
        return e
    }

    let nestedCluster = store(nested)
    var sub = entry(".          ", attributes: 0x10, cluster: 0, size: 0)
    sub += entry("..         ", attributes: 0x10, cluster: 0, size: 0)
    sub += longEntry("Liesmich.txt")
    sub += entry("LIESMI~1TXT", attributes: 0x20, cluster: nestedCluster, size: nested.count)
    let subCluster = store(sub)
    let fileCluster = store(file)

    var table = entry("SPIELE     ", attributes: 0x08, cluster: 0, size: 0)
    table += [0xe5] + entry("GELOESCHT  ", attributes: 0x20, cluster: 0, size: 5).dropFirst()
    table += entry("COMMAND COM", attributes: 0x20, cluster: fileCluster, size: file.count)
    table += entry("DOKU       ", attributes: 0x10, cluster: subCluster, size: 0)
    bytes.replaceSubrange(root..<(root + table.count), with: table)
    // The second copy of the FAT.
    bytes.replaceSubrange((fat + 3 * 512)..<root, with: bytes[fat..<(fat + 3 * 512)])
    return bytes
}

@Test func fatFilesAreListedReadAndExported() throws {
    let file = pseudoRandomBytes(5000, seed: 8)  // spans several clusters
    let nested = Array("Bitte lesen.\r\n".utf8)
    let volume = try #require(Filesystems.open(makeFATDisk(file: file, nested: nested)))

    #expect(volume.kind == "FAT12")
    #expect(volume.name == "SPIELE")
    #expect(volume.entries.map(\.name) == ["COMMAND.COM", "DOKU"])
    #expect(volume.allFiles.map(\.path) == ["COMMAND.COM", "DOKU/Liesmich.txt"])
    #expect(try volume.contents(of: volume.allFiles[0]) == file)
    #expect(try volume.contents(of: volume.allFiles[1]) == nested)
    #expect(Calendar(identifier: .gregorian).component(.year, from: try #require(volume.allFiles[0].modified)) == 1990)

    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fluxwiesel-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    #expect(try Filesystems.export(volume.entries, of: volume, to: folder).written == 2)
    #expect([UInt8](try Data(contentsOf: folder.appendingPathComponent("DOKU/Liesmich.txt"))) == nested)
}

// MARK: - Changing a FAT12 volume

private func editableFATDisk() throws -> any EditableVolume {
    let bytes = makeFATDisk(file: pseudoRandomBytes(5000, seed: 8), nested: Array("Bitte lesen.\r\n".utf8))
    return try #require(Filesystems.open(bytes) as? any EditableVolume)
}

/// Both copies of the FAT of the test disk must stay alike.
private func fatCopiesAgree(_ volume: any EditableVolume) -> Bool {
    Array(volume.bytes[512..<(512 * 4)]) == Array(volume.bytes[(512 * 4)..<(512 * 7)])
}

@Test func fatFilesAndDirectoriesAreAddedAndDeleted() throws {
    let original = try editableFATDisk()
    let before = original.allFiles.map(\.path)
    let room = original.freeBytes
    let date = try #require(
        Calendar(identifier: .gregorian).date(
            from: DateComponents(year: 2026, month: 12, day: 20, hour: 21, minute: 30, second: 14)))
    let big = pseudoRandomBytes(3000, seed: 21)  // three clusters
    let small = Array("hallo".utf8)

    var volume = try original.addingFile(named: "spiel.prg", data: big, modified: date, in: nil)
    let docs = try #require(volume.entries.first { $0.name == "DOKU" })
    volume = try volume.addingFile(named: "NOTIZ.TXT", data: small, modified: date, in: docs)
    volume = try volume.addingFile(named: "LEER", data: [], modified: date, in: nil)
    volume = try volume.addingDirectory(named: "Neu", modified: date, in: nil)
    let fresh = try #require(volume.entries.first { $0.name == "NEU" })
    volume = try volume.addingFile(named: "A.B", data: small, modified: date, in: fresh)

    #expect(
        volume.allFiles.map(\.path) == ["COMMAND.COM", "DOKU/Liesmich.txt", "DOKU/NOTIZ.TXT", "LEER", "NEU/A.B", "SPIEL.PRG"])
    let files = Dictionary(uniqueKeysWithValues: volume.allFiles.map { ($0.path, $0) })
    #expect(try volume.contents(of: try #require(files["SPIEL.PRG"])) == big)
    #expect(try volume.contents(of: try #require(files["DOKU/NOTIZ.TXT"])) == small)
    #expect(try volume.contents(of: try #require(files["LEER"])).isEmpty)
    #expect(try volume.contents(of: try #require(files["NEU/A.B"])) == small)
    // What was there before is untouched, and so is the volume we started from.
    #expect(try volume.contents(of: try #require(files["COMMAND.COM"])) == pseudoRandomBytes(5000, seed: 8))
    #expect(original.allFiles.map(\.path) == before)
    // DOS keeps seconds in steps of two.
    #expect(files["SPIEL.PRG"]?.modified == date)
    #expect(volume.name == "SPIELE")
    #expect(volume.warnings.isEmpty)
    // 3000 bytes, two files of 5 bytes and the new directory, in clusters of 1024.
    #expect(volume.freeBytes == room - 6 * 1024)
    #expect(fatCopiesAgree(volume))

    // Deleting a directory takes its contents along and gives the room back.
    volume = try volume.deleting(try #require(volume.entries.first { $0.name == "NEU" }))
    volume = try volume.deleting(try #require(volume.allFiles.first { $0.path == "SPIEL.PRG" }))
    volume = try volume.deleting(try #require(volume.allFiles.first { $0.path == "DOKU/NOTIZ.TXT" }))
    volume = try volume.deleting(try #require(volume.allFiles.first { $0.path == "LEER" }))
    #expect(volume.allFiles.map(\.path) == before)
    #expect(volume.freeBytes == room)
    #expect(fatCopiesAgree(volume))

    // A file with a long name goes together with the entries holding the name.
    volume = try volume.deleting(try #require(volume.allFiles.first { $0.path == "DOKU/Liesmich.txt" }))
    volume = try volume.deleting(try #require(volume.entries.first { $0.name == "DOKU" }))
    #expect(volume.allFiles.map(\.path) == ["COMMAND.COM"])
    #expect(volume.freeBytes == room + 2 * 1024)
}

@Test func entriesAreFoundByPath() throws {
    let volume = try editableFATDisk()
    #expect(volume.entry(at: "DOKU")?.isDirectory == true)
    #expect(volume.entry(at: "doku/liesmich.TXT")?.path == "DOKU/Liesmich.txt")
    #expect(volume.entry(at: "DOKU/FEHLT.TXT") == nil)
    #expect(volume.entry(at: "COMMAND.COM/DOKU") == nil)
    #expect(volume.entry(at: "") == nil)
}

@Test func fatChangesThatCannotBeMadeAreRefused() throws {
    let volume = try editableFATDisk()
    let date = Date(timeIntervalSince1970: 1_000_000_000)
    for name in ["", "ZULANGERNAME.TXT", "A.TEXT", "A.B.C", "MIT LEER.TXT", "GRÖSSE.TXT", ".", "..", ".TXT"] {
        #expect(throws: FluxError.self, "\(name)") { try volume.addingFile(named: name, data: [], modified: date, in: nil) }
    }
    // Names are compared as DOS does, without regard to case.
    #expect(throws: FluxError.self) { try volume.addingFile(named: "command.com", data: [], modified: date, in: nil) }
    #expect(throws: FluxError.self) { try volume.addingDirectory(named: "DOKU", modified: date, in: nil) }
    let docs = try #require(volume.entries.first { $0.name == "DOKU" })
    #expect(throws: FluxError.self) { try volume.addingFile(named: "LIESMICH.TXT", data: [], modified: date, in: docs) }
    // More than fits, by one byte.
    let tooMuch = [UInt8](repeating: 1, count: volume.freeBytes + 1)
    #expect(throws: FluxError.self) { try volume.addingFile(named: "VOLL", data: tooMuch, modified: date, in: nil) }
    let full = try volume.addingFile(named: "VOLL", data: Array(tooMuch.dropLast()), modified: date, in: nil)
    #expect(full.freeBytes == 0)
    #expect(throws: FluxError.self) { try full.addingDirectory(named: "NEU", modified: date, in: nil) }
}

@Test func fatDirectoriesFillUpAndGrow() throws {
    var volume = try editableFATDisk()
    let date = Date(timeIntervalSince1970: 1_000_000_000)
    // A subdirectory starts with one cluster of 32 entries and takes another.
    for index in 0..<40 {
        let docs = try #require(volume.entries.first { $0.name == "DOKU" })
        volume = try volume.addingFile(named: "D\(index).TXT", data: [UInt8(index)], modified: date, in: docs)
    }
    let docs = try #require(volume.entries.first { $0.name == "DOKU" })
    #expect(docs.children?.count == 41)
    #expect(try volume.contents(of: try #require(docs.children?.first { $0.name == "D39.TXT" })) == [39])

    // The root has 112 entries and no way to get more; three are in use
    // and one is free again after a deletion.
    for index in 0..<109 {
        volume = try volume.addingFile(named: "R\(index)", data: [], modified: date, in: nil)
    }
    #expect(volume.entries.count == 111)
    #expect(throws: FluxError.self) { try volume.addingFile(named: "ZUVIEL", data: [], modified: date, in: nil) }
    #expect(volume.name == "SPIELE")
}

@Test func unknownAndHostileDisksAreHandled() {
    // Neither filesystem: random data, and an all-zero disk.
    #expect(Filesystems.open(pseudoRandomBytes(901_120, seed: 4)) == nil)
    #expect(Filesystems.open([UInt8](repeating: 0, count: 737_280)) == nil)
    // Names from a disk can't point outside the export folder.
    #expect(Filesystems.safeName("..") == "_")
    #expect(Filesystems.safeName("a/b") == "a_b")
    #expect(Filesystems.safeName("") == "_")

    // A directory whose hash chain loops back on itself must not hang.
    var disk = AmigaDiskBuilder(ffs: true, name: "Loop")
    let directory = disk.addDirectory("A")
    disk.put(directory, 496, directory)
    disk.put(directory, 24, 880)
    let volume = Filesystems.open(disk.bytes)
    #expect(volume?.entries.map(\.name) == ["A"])
    #expect(volume?.warnings.isEmpty == false)
}

@Test func imageFormatIsGuessedFromFile() {
    #expect(DiskFormat.guess(fileSize: 901_120, fileExtension: "ADF")?.id == "amiga")
    #expect(DiskFormat.guess(fileSize: 1_474_560, fileExtension: "img")?.id == "ibm.1440")
    // Two formats are 720 kB; the one already chosen stays.
    let fiveInch = DiskFormat.named("ibm.720_96")!
    #expect(DiskFormat.guess(fileSize: 737_280, fileExtension: "img", preferred: fiveInch)?.id == "ibm.720_96")
    #expect(DiskFormat.guess(fileSize: 737_280, fileExtension: "img", preferred: .named("amiga"))?.id == "ibm.720_135")
    #expect(DiskFormat.guess(fileSize: 12_345, fileExtension: "adf") == nil)
    // An Atari image is told from a PC one of the same size by its extension.
    #expect(DiskFormat.guess(fileSize: 737_280, fileExtension: "st")?.id == "atarist.720")
    #expect(DiskFormat.guess(fileSize: 819_200, fileExtension: "st")?.id == "atarist.800")
}

@Test func scpWithoutDensityFlagIsJudgedByItsTracks() throws {
    // Some tools leave the 96 TPI flag clear on 80-track dumps.
    func density(lastCylinder: Int) throws -> TrackDensity? {
        let url = temporaryURL("density\(lastCylinder).scp")
        defer { try? FileManager.default.removeItem(at: url) }
        let sink = SCPFluxSink(url: url, density: .fortyTrack)
        var fluxmap = Fluxmap()
        fluxmap.appendBits([Bool](repeating: true, count: 1000), clockNs: 2000)
        try sink.writeFlux(CylinderHead(lastCylinder, 0), fluxmap)
        try sink.close()
        return try FluxFiles.openSource(url).driveDensity
    }
    #expect(try density(lastCylinder: 41) == .fortyTrack)
    #expect(try density(lastCylinder: 79) == .eightyTrack)
}

@Test func imageFileIsShownLikeADiskThatWasRead() throws {
    let layout = try #require(DiskFormat.named("amiga")).layout
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).adf")
    defer { try? FileManager.default.removeItem(at: url) }

    // A file cut off in the middle of the last track.
    let bytes = (0..<layout.totalBytes - 3 * layout.sectorSize).map { UInt8(truncatingIfNeeded: $0 / 512) }
    try Data(bytes).write(to: url)
    let reports = ImageFiles.reports(of: try ImageFiles.read(url, layout: layout), layout: layout)

    #expect(reports.map(\.location) == layout.logicalLocations)
    #expect(reports.dropLast().allSatisfy { $0.isGood })
    #expect(reports[1].sectors.map(\.id.sector) == layout.sectorIDs)
    #expect(reports[1].sectors[0].data.first == UInt8(layout.sectorIDs.count))
    let last = try #require(reports.last)
    #expect(last.goodSectors == layout.sectorIDs.count - 3)
    #expect(last.sectors.suffix(3).allSatisfy { $0.status == .missing })
}

// MARK: - Atari ST

@Test func atariSTDisksWithExtraTracksAreDetected() throws {
    let format = try #require(DiskFormat.named("atarist.820"))
    let flux = MemoryFlux()
    try DiskOperations.write(makeImage(format), to: flux, format: format)
    #expect(try FormatDetector.detect(from: flux).best?.id == "atarist.820")

    // Without the two extra cylinders it is the 80-track format.
    for head in 0...1 { for cylinder in 80...81 { flux.tracks[CylinderHead(cylinder, head)] = nil } }
    #expect(try FormatDetector.detect(from: flux).best?.id == "atarist.800")
}

@Test func atariSTStraySector66IsIgnored() throws {
    let format = try #require(DiskFormat.named("atarist.720"))
    let layout = try format.layout.trackLayout(CylinderHead(0, 0), drive: .eightyTrack)
    // Encode a track that carries sector 66 in place of nothing: ten sectors,
    // the tenth renumbered.
    var odd = layout
    odd.sectorIDs = layout.sectorIDs + [66]
    let sectors = odd.sectorIDs.map {
        Sector(id: SectorID(0, 0, $0), status: .ok, data: pseudoRandomBytes(512, seed: UInt64($0)))
    }
    let fluxmap = try format.makeEncoder(diskRotationNs: 200e6).encode(layout: odd, sectors: sectors)
    let decoded = format.makeDecoder(settings: DecoderSettings()).decode(fluxmap, layout: layout)
    #expect(Set(decoded.sectors.map(\.id.sector)) == Set(1...9))

    // The PC profile keeps it, so the difference is the profile's doing.
    let pc = try #require(DiskFormat.named("ibm.720_135"))
    let kept = pc.makeDecoder(settings: DecoderSettings()).decode(fluxmap, layout: layout)
    #expect(kept.sectors.contains { $0.id.sector == 66 })
}

@Test func archiveSettingsReadWholeRevolutions() {
    var settings = DriveSettings()
    #expect(settings.revolutions == 1.25)
    #expect(settings.forArchive.revolutions == 2)
    settings.revolutions = 3
    #expect(settings.forArchive.revolutions == 3)

    var quick = Fluxmap()
    quick.appendInterval(100)
    quick.appendIndex()
    quick.appendInterval(100)
    #expect(!quick.isIndexAligned)
    quick.appendIndex()
    #expect(quick.isIndexAligned)
}

// MARK: - Languages

struct LanguageTests {
    @Test func textIsTranslatedAndValuesAreFilledIn() {
        L10n.with(.german) {
            #expect(L("Kein Indexsignal") == "Kein Indexsignal")
            #expect(L("Spur \(3).\(1) geschrieben") == "Spur 3.1 geschrieben")
            #expect(SectorStatus.badChecksum.label == "Prüfsummenfehler")
        }
        L10n.with(.english) {
        #expect(L("Kein Indexsignal") == "No index signal")
        #expect(L("Spur \(3).\(1) geschrieben") == "Track 3.1 written")
        #expect(L("Umdrehungen: \(1.25, specifier: "%.2f")") == "Revolutions: 1.25")
        #expect(SectorStatus.badChecksum.label == "checksum error")
        #expect(DiskFormat.named("amiga")?.summary == "880 kB 3.5\" DSDD, 11 sectors")
        #expect(GW.CommandError(command: 7, code: 2).localizedDescription.hasPrefix("Greaseweazle: No index signal. Usually"))
        #expect(FirmwareStatus(installed: FirmwareVersion(major: 1, minor: 6)).summary.contains("could not check"))
        // Text without a translation falls back to the German source.
        #expect(L("Das gibt es nur auf Deutsch: \(7)") == "Das gibt es nur auf Deutsch: 7")
        // Parts joined with + are looked up as one text.
        #expect(L("Kein " + "Indexsignal") == "No index signal")
        }
    }

    @Test func placeholdersCanBeReordered() {
        let text: LText = "\(1) von \(2)"
        #expect(L10n.render(text, in: .german) == "1 von 2")
        var swapped = text
        swapped.key = "%2$@ / %1$@ – 100 %"
        #expect(L10n.render(swapped, in: .german) == "2 / 1 – 100 %")
    }

    @Test func everyTranslationKeepsItsPlaceholders() {
        for (german, english) in L10n.english {
            func placeholders(_ text: String) -> [String] {
                // "%@", "%1$@", "%.2f", "%02x", "%d" and a literal "%%".
                text.matches(of: /%(?:\d+\$)?(@|[0-9.]*[dfx]|%)/).map { String($0.output.0).replacing(/\d+\$/, with: "") }
                    .sorted()
            }
            #expect(placeholders(german) == placeholders(english), "\(german)")
            #expect(german.hasSuffix(" ") == english.hasSuffix(" "), "\(german)")
        }
        #expect(L10n.english.count > 200)
    }
}

// MARK: - Nothing lost, nothing passed off as good

/// Track 0.0 of a format, with sectors of `size` bytes.
private func encodedTrack(_ format: DiskFormat, size: Int = 512, ids: [Int]? = nil) throws -> (TrackLayout, Fluxmap) {
    var disk = format.layout
    disk.sectorSize = size
    if let ids { disk.sectorIDs = ids }
    let layout = try disk.trackLayout(CylinderHead(0, 0), drive: .eightyTrack)
    let sectors = layout.sectorIDs.map {
        Sector(id: SectorID(0, 0, $0), status: .ok, data: pseudoRandomBytes(size, seed: UInt64($0)))
    }
    return (layout, try format.makeEncoder(diskRotationNs: 200e6).encode(layout: layout, sectors: sectors))
}

@Test func imageOfWrongSizeTouchesNoTrack() throws {
    let format = DiskFormat.named("ibm.1440")!
    let url = temporaryURL("amiga.adf")
    defer { try? FileManager.default.removeItem(at: url) }
    try Data(count: 901_120).write(to: url)
    #expect(throws: FluxError.self) { try ImageFiles.readComplete(url, format: format) }

    // And an image with gaps is refused before the first track, not after 97.
    let sink = MemoryFlux()
    let short = try ImageFiles.read(url, layout: format.layout)
    #expect(throws: FluxError.self) { try DiskOperations.write(short, to: sink, format: format) }
    #expect(sink.tracks.isEmpty)
}

@Test func sectorsOfAnotherSizeAreNotGood() throws {
    let format = DiskFormat.named("ibm.720_135")!
    let source = MemoryFlux()
    source.tracks[CylinderHead(0, 0)] = try encodedTrack(format, size: 1024, ids: [1, 2, 3, 4, 5]).1
    let track = try DiskOperations.read(from: source, format: format).tracks[0]
    #expect(track.goodSectors == 0)
}

@Test func damagedDataMarkCostsOnlyItsOwnSector() throws {
    let format = DiskFormat.named("ibm.720_135")!
    let (layout, flux) = try encodedTrack(format)
    let start = format.makeDecoder().decode(flux, layout: layout).sectors[3].dataStartNs
    var bytes = flux.bytes
    var ticks = 0
    for i in bytes.indices {
        ticks += Int(bytes[i] & 0x3f)
        let ns = Double(ticks) * Flux.nsPerTick
        if ns > start, ns < start + 40_000 { bytes[i] &= ~Flux.pulse }
    }
    let decoded = format.makeDecoder().decode(Fluxmap(bytes: bytes), layout: layout)
    #expect(Set(decoded.sectors.filter { $0.status == .ok }.map(\.id.sector)) == [1, 2, 3, 5, 6, 7, 8, 9])
}

@Test func scpKeepsTimeAndRevolutions() throws {
    var random = pseudoRandomBytes(200_000, seed: 3).makeIterator()
    var flux = Fluxmap()
    flux.appendInterval(5000)
    flux.appendPulse()
    flux.appendIndex()
    for _ in 0..<2 {
        let start = flux.ticks
        while flux.ticks - start < 2_400_000 {
            flux.appendInterval([48, 72, 96][Int(random.next() ?? 7) % 3] + Int(random.next() ?? 3) % 5 - 2)
            flux.appendPulse()
        }
        flux.appendIndex()
    }
    let marks = flux.indexMarksNs()
    let length = marks[2] - marks[0]

    // Saved and opened several times over, it must stay the same.
    for _ in 0..<3 {
        let url = temporaryURL("again.scp")
        defer { try? FileManager.default.removeItem(at: url) }
        let sink = SCPFluxSink(url: url, density: .eightyTrack)
        try sink.writeFlux(CylinderHead(0, 0), flux)
        try sink.close()
        flux = try SCPFluxSource(url: url).readFlux(CylinderHead(0, 0))
        #expect(flux.isIndexAligned)
        #expect(flux.indexMarksNs().count == 3)
        #expect(abs(flux.durationNs - length) < 1000)
    }
}

@Test func laterReadsInFluxFileAreUsed() throws {
    let format = DiskFormat.named("ibm.720_135")!
    let good = try encodedTrack(format).1
    let bad = Fluxmap(bytes: Array(good.bytes.prefix(good.bytes.count / 2)))
    let url = temporaryURL("retries.flux")
    defer { try? FileManager.default.removeItem(at: url) }
    let sink = FL2FluxSink(url: url, density: .eightyTrack, rotationNs: 200e6)
    try sink.writeFlux(CylinderHead(0, 0), bad)
    try sink.writeFlux(CylinderHead(0, 0), good)
    try sink.close()
    let source = try FL2FluxSource(url: url)
    #expect(try DiskOperations.read(from: source, format: format).tracks[0].isGood)
    #expect(try source.readFlux(CylinderHead(0, 0)).bytes == good.bytes)
}

@Test(arguments: [(26, .max), (26, UInt64(Int.max)), (16, .max)] as [(UInt64, UInt64)])
func craftedFluxFileDoesNotCrash(key: UInt64, value: UInt64) {
    func varint(_ value: UInt64) -> [UInt8] {
        value < 128 ? [UInt8(value)] : [UInt8(value & 127) | 128] + varint(value >> 7)
    }
    let url = temporaryURL("crafted.flux")
    defer { try? FileManager.default.removeItem(at: url) }
    try? Data(varint(8) + varint(0x466c_7578) + varint(key) + varint(value)).write(to: url)
    _ = try? FL2FluxSource(url: url)
}

@Test func indexMarksCountWithoutPulses() throws {
    let index: [UInt8] = [255, 1, 1, 1, 1, 1]
    let space: [UInt8] = [255, 2, 1, 1, 201, 1]
    // A blank disk: two index pulses and not a single flux change.
    let blank = try GW.decodeStream(index + space + index + [0], sampleFrequency: 72e6)
    #expect(blank.indexMarksNs().count == 2)
    // The mark that ends a read comes after the last pulse.
    let pulses = [UInt8](repeating: 200, count: 100)
    #expect(try GW.decodeStream(index + pulses + [255, 1, 101, 1, 1, 1, 0], sampleFrequency: 72e6)
        .indexMarksNs().count == 2)
}

@Test func exportGoesOnAfterDamagedFile() throws {
    var bytes = makeFATDisk(file: pseudoRandomBytes(5000, seed: 8), nested: Array("ok".utf8))
    let volume = try #require(Filesystems.open(bytes))
    let whole = temporaryURL("whole")
    let folder = temporaryURL("export")
    defer { for url in [whole, folder] { try? FileManager.default.removeItem(at: url) } }
    for url in [whole, folder] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    #expect(try Filesystems.export(volume.entries, of: volume, to: whole).failureDescription == nil)

    // COMMAND.COM starts at a cluster beyond the end of the disk.
    let name = try #require((0..<112).first { bytes[(512 * 7 + $0 * 32)...].starts(with: Array("COMMAND ".utf8)) })
    bytes.replaceSubrange((512 * 7 + name * 32 + 26)..<(512 * 7 + name * 32 + 28), with: [0xf0, 0x0f])
    let damaged = try #require(Filesystems.open(bytes))
    let result = try Filesystems.export(damaged.entries, of: damaged, to: folder)
    #expect(result.written == 1)
    #expect(result.failed.map(\.path) == ["COMMAND.COM"])
}

@Test func clustersBeyondTheFATAreNotOffered() throws {
    let whole = try editableFATDisk()
    var bytes = whole.bytes
    bytes[22] = 1  // sectors per FAT; one has room for 339 clusters
    let small = try #require(FATVolume(bytes))
    #expect(small.freeBytes <= 339 * 1024)
}
