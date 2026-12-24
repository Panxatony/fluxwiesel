import Foundation

// MARK: - Sector image files

/// Raw sector images (.img, .adf, .st, ...): every sector in cylinder, head,
/// sector order with nothing else.
public enum ImageFiles {
    public static func read(_ url: URL, layout: DiskLayout) throws -> DiskImage {
        let data: [UInt8]
        do {
            data = [UInt8](try Data(contentsOf: url))
        } catch {
            throw FluxError(L("Abbild '\(url.lastPathComponent)' kann nicht gelesen werden: \(error.localizedDescription)"))
        }
        return image(from: data, layout: layout)
    }

    /// Reads an image that is to be written to a disk, which has to be of
    /// exactly the format's size: anything else is the wrong file or the
    /// wrong format, and would cost the disk its contents to find out.
    public static func readComplete(_ url: URL, format: DiskFormat) throws -> DiskImage {
        let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int
        if let size, size != format.layout.totalBytes {
            throw FluxError(
                L("\(url.lastPathComponent) hat \(size) Bytes, das Format \(format.name) verlangt \(format.layout.totalBytes)"))
        }
        return try read(url, layout: format.layout)
    }

    /// The sectors of a raw image, as far as the bytes go.
    public static func image(from data: [UInt8], layout: DiskLayout) -> DiskImage {
        var image = DiskImage()
        var offset = 0
        outer: for location in layout.logicalLocations {
            for id in layout.sectorIDs {
                if offset >= data.count { break outer }
                image.put(
                    Sector(
                        id: SectorID(location.cylinder, location.head, id), status: .ok,
                        data: data.padded(from: offset, count: layout.sectorSize)))
                offset += layout.sectorSize
            }
        }
        return image
    }

    public static func bytes(of image: DiskImage, layout: DiskLayout) -> [UInt8] {
        var out = ByteWriter()
        for location in layout.logicalLocations {
            for id in layout.sectorIDs {
                if let sector = image[location.cylinder, location.head, id] {
                    out.write(sector.data.padded(from: 0, count: layout.sectorSize))
                } else {
                    out.pad(layout.sectorSize)
                }
            }
        }
        return out.data
    }

    public static func write(_ image: DiskImage, layout: DiskLayout, to url: URL) throws {
        try Data(bytes(of: image, layout: layout)).write(to: url, options: .atomic)
    }

    /// Track reports for an image that came from a file rather than a drive,
    /// so that it can be shown like a disk that was read. Sectors the file is
    /// too short for count as missing.
    public static func reports(of image: DiskImage, layout: DiskLayout) -> [TrackReport] {
        layout.logicalLocations.map { location in
            TrackReport(
                location: location, physical: location,
                sectors: layout.sectorIDs.map { id in
                    image[location.cylinder, location.head, id]
                        ?? Sector(id: SectorID(location.cylinder, location.head, id))
                })
        }
    }
}

// MARK: - Progress reporting

/// The state of one logical track after a read or write.
public struct TrackReport: Sendable, Identifiable {
    public var location: CylinderHead
    public var physical: CylinderHead
    /// One entry per expected sector, in sector ID order.
    public var sectors: [Sector]
    /// Sectors that were found but aren't part of the format.
    public var unexpected: [SectorID] = []
    public var attempts = 1
    public var clockNs = 0.0
    public var fluxDurationNs = 0.0
    public var message: String?

    public var id: CylinderHead { location }
    public var isGood: Bool { sectors.allSatisfy { $0.status == .ok } }
    public var goodSectors: Int { sectors.filter { $0.status == .ok }.count }
}

public enum OperationEvent: Sendable {
    case log(String)
    case track(TrackReport)
    /// Raw flux of a physical track, for visualisation.
    case flux(CylinderHead, Fluxmap)
    case progress(done: Int, total: Int)
}

/// Callbacks through which a long-running operation talks to its caller.
public struct OperationMonitor: Sendable {
    public var report: @Sendable (OperationEvent) -> Void
    public var isCancelled: @Sendable () -> Bool

    public init(
        report: @escaping @Sendable (OperationEvent) -> Void = { _ in },
        isCancelled: @escaping @Sendable () -> Bool = { false }
    ) {
        self.report = report
        self.isCancelled = isCancelled
    }

    func checkCancelled() throws {
        if isCancelled() { throw CancellationError() }
    }
}

public struct WriteResult: Sendable {
    /// Logical tracks that still didn't verify after all retries.
    public var failedTracks: [CylinderHead] = []

    /// A description of the failure with the usual remedy, or nil if every
    /// track verified.
    public var failureDescription: String? {
        guard !failedTracks.isEmpty else { return nil }
        return L("\(failedTracks.count) Spuren ließen sich nicht fehlerfrei schreiben. "
            + "Oft ist die Diskettenoberfläche verschmutzt oder beschädigt; tritt es bei mehreren Disketten auf, die Köpfe des Laufwerks reinigen.")
    }
}

extension DiskFormat {
    /// The format an image file most likely holds, going by its size and
    /// extension. `preferred` wins if the file fits it, since several
    /// formats share a size.
    public static func guess(
        fileSize: Int, fileExtension: String, preferred: DiskFormat? = nil, among formats: [DiskFormat] = all
    ) -> DiskFormat? {
        let fitting = formats.filter { $0.layout.totalBytes == fileSize }
        if let preferred, fitting.contains(where: { $0.id == preferred.id }) { return preferred }
        return fitting.first { $0.imageExtension == fileExtension.lowercased() } ?? fitting.first
    }

    /// A caution to show before writing this format in the given drive, if
    /// the combination is known to be unreliable.
    public func writeWarning(drive: TrackDensity) -> String? {
        guard layout.density == .fortyTrack, drive == .eightyTrack else { return nil }
        return L("Ein 80-Spur-Laufwerk schreibt nur halb so breite Spuren wie ein 40-Spur-Laufwerk. "
            + "Wurde die Diskette früher in einem 40-Spur-Laufwerk beschrieben, bleiben Reste der alten Spuren stehen, ")
            + L("und das Originalgerät kann sie dann oft nicht lesen. Am sichersten ist eine fabrikneue oder vollständig "
            + "gelöschte Diskette – oder das Schreiben in einem 40-Spur-Laufwerk.")
    }
}

public struct ReadResult: Sendable {
    public var image = DiskImage()
    public var tracks: [TrackReport] = []
    public var badSectors: Int { tracks.reduce(0) { $0 + $1.sectors.count - $1.goodSectors } }

    /// Takes over the state of one track after it was read again.
    public mutating func update(with report: TrackReport) {
        for sector in report.sectors where sector.status != .missing { image.put(sector) }
        if let index = tracks.firstIndex(where: { $0.location == report.location }) {
            tracks[index] = report
        } else {
            tracks.append(report)
        }
    }
}

// MARK: - Reading

public enum DiskOperations {
    /// Reads flux for every track of the format, decodes it and assembles a
    /// sector image. Bad tracks are retried when the source is a real drive.
    public static func read(
        from source: FluxSource, format: DiskFormat,
        driveDensity: TrackDensity = .eightyTrack,
        settings: DecoderSettings = DecoderSettings(),
        copyFluxTo sink: FluxSink? = nil,
        monitor: OperationMonitor = OperationMonitor()
    ) throws -> ReadResult {
        var result = ReadResult()
        let drive = source.driveDensity ?? driveDensity
        let locations = format.layout.logicalLocations

        for (index, location) in locations.enumerated() {
            let report = try readTrack(
                location, from: source, format: format, drive: drive, settings: settings,
                attempts: source.canRetry ? settings.retries + 1 : 1, previous: nil,
                copyFluxTo: sink, monitor: monitor)
            result.update(with: report)
            monitor.report(.track(report))
            monitor.report(.progress(done: index + 1, total: locations.count))
        }
        return result
    }

    /// Goes back over the tracks of an earlier read that still have bad
    /// sectors, and only those. Each pass reads every such track once more
    /// and keeps whatever sectors come out good, so a sector only has to read
    /// cleanly once across all passes. Stops early when nothing is left.
    public static func reread(
        _ previous: ReadResult, from source: FluxSource, format: DiskFormat,
        driveDensity: TrackDensity = .eightyTrack,
        settings: DecoderSettings = DecoderSettings(),
        passes: Int = 3,
        monitor: OperationMonitor = OperationMonitor()
    ) throws -> ReadResult {
        var result = previous
        let drive = source.driveDensity ?? driveDensity

        for pass in 1...max(passes, 1) {
            let bad = result.tracks.indices.filter { !result.tracks[$0].isGood }
            if bad.isEmpty { break }
            monitor.report(
                .log(L("Nachlesen, Durchgang \(pass) von \(passes): \(bad.count) Spuren, \(result.badSectors) fehlerhafte Sektoren")))

            for (done, index) in bad.enumerated() {
                let report = try readTrack(
                    result.tracks[index].location, from: source, format: format, drive: drive,
                    settings: settings, attempts: 1, previous: result.tracks[index],
                    copyFluxTo: nil, monitor: monitor)
                result.update(with: report)
                monitor.report(.track(report))
                monitor.report(.progress(done: done + 1, total: bad.count))
            }
        }
        return result
    }

    /// Reads and decodes one logical track up to `attempts` times, starting
    /// from the sectors an earlier read already recovered.
    private static func readTrack(
        _ location: CylinderHead, from source: FluxSource, format: DiskFormat, drive: TrackDensity,
        settings: DecoderSettings, attempts maxAttempts: Int, previous: TrackReport?,
        copyFluxTo sink: FluxSink?, monitor: OperationMonitor
    ) throws -> TrackReport {
        let layout = try format.layout.trackLayout(location, drive: drive)
        let stored = source.storedReads(of: layout.physical)
        let maxAttempts = max(maxAttempts, stored)
        var report = previous ?? TrackReport(location: location, physical: layout.physical, sectors: [])
        var unexpected = Set(report.unexpected)
        var best: [Int: Sector] = [:]
        for sector in report.sectors where sector.status != .missing {
            best[sector.id.sector] = sector
        }
        var attempt = 0

        while attempt < maxAttempts {
            attempt += 1
            try monitor.checkCancelled()
            // After a failure, approach the track afresh: the head rarely
            // lands in exactly the same place twice.
            if attempt > 1 || previous != nil { try source.prepareRetry(layout.physical) }
            let fluxmap =
                stored > 1
                ? try source.readFlux(layout.physical, attempt: attempt - 1) : try source.readFlux(layout.physical)
            try sink?.writeFlux(layout.physical, fluxmap)
            monitor.report(.flux(layout.physical, fluxmap))
            report.fluxDurationNs = fluxmap.durationNs

            let decoded = format.makeDecoder(settings: settings).decode(fluxmap, layout: layout)
            merge(decoded, into: &best, unexpected: &unexpected, layout: layout)
            if let clock = decoded.sectors.first?.clockNs { report.clockNs = clock }

            if layout.sectorIDs.allSatisfy({ best[$0]?.status == .ok }) { break }
            if attempt < maxAttempts {
                monitor.report(
                    .log(L("Spur \(location.cylinder).\(location.head): Lesefehler, neuer Versuch (\(maxAttempts - attempt) übrig)")))
            }
        }

        report.attempts = (previous?.attempts ?? 0) + attempt
        report.unexpected = unexpected.sorted()
        report.sectors = layout.sectorIDs.map { id in
            best[id] ?? Sector(id: SectorID(location.cylinder, location.head, id))
        }
        return report
    }

    /// Folds the sectors of one read into the best copies seen so far.
    private static func merge(
        _ decoded: DecodedTrack, into best: inout [Int: Sector], unexpected: inout Set<SectorID>,
        layout: TrackLayout
    ) {
        for sector in decoded.sectors {
            guard sector.id.cylinder == layout.logical.cylinder, sector.id.head == layout.logical.head,
                layout.sectorIDs.contains(sector.id.sector),
                // A sector of another size is not one of this format, however
                // well it reads; cut to size it would pass for good data.
                sector.encodedSize == 0 || sector.encodedSize == layout.sectorSize
            else {
                unexpected.insert(sector.id)
                continue
            }
            let id = sector.id.sector
            guard let existing = best[id] else {
                best[id] = sector
                continue
            }
            switch (existing.status, sector.status) {
            case (.ok, .ok), (.conflict, .ok):
                // Two good copies must agree.
                if existing.data != sector.data { best[id]?.status = .conflict }
            case (.ok, _), (.conflict, _): break
            case (_, .ok): best[id] = sector
            case (.dataMissing, .badChecksum): best[id] = sector
            default: break
            }
        }
    }

    // MARK: - Writing

    /// Encodes a sector image and writes it to a flux sink.
    ///
    /// If `verifier` is given (normally the same drive), every track is read
    /// back after writing and compared with the image; tracks that don't
    /// match are rewritten up to `settings.retries` times.
    @discardableResult
    public static func write(
        _ image: DiskImage, to sink: FluxSink, format: DiskFormat,
        driveDensity: TrackDensity = .eightyTrack,
        verifyWith verifier: FluxSource? = nil,
        settings: DecoderSettings = DecoderSettings(),
        monitor: OperationMonitor = OperationMonitor()
    ) throws -> WriteResult {
        let rotationNs = sink.rotationNs ?? format.nominalRotationNs
        let encoder = format.makeEncoder(diskRotationNs: rotationNs)
        let locations = format.layout.logicalLocations
        var result = WriteResult()

        // Look for gaps before the first track is touched, not halfway through.
        for location in locations {
            for id in format.layout.sectorIDs where image[location.cylinder, location.head, id] == nil {
                throw FluxError(L("Sektor \(location.cylinder).\(location.head).\(id) fehlt im Abbild"))
            }
        }

        for (index, location) in locations.enumerated() {
            try monitor.checkCancelled()
            let layout = try format.layout.trackLayout(location, drive: driveDensity)
            let sectors = layout.sectorIDs.compactMap { image[location.cylinder, location.head, $0] }
            let fluxmap = try encoder.encode(layout: layout, sectors: sectors)
            var report = TrackReport(location: location, physical: layout.physical, sectors: sectors)
            report.fluxDurationNs = fluxmap.durationNs
            report.attempts = 0
            var shownFlux = fluxmap

            while true {
                try monitor.checkCancelled()
                report.attempts += 1
                try sink.writeFlux(layout.physical, fluxmap)
                // A narrow head leaves the neighbouring half-track untouched,
                // so wipe it to keep 40-track drives from picking up old data.
                for offset in 1..<max(layout.groupSize, 1) {
                    try sink.erase(CylinderHead(layout.physical.cylinder + offset, layout.physical.head))
                }
                guard let verifier else { break }

                shownFlux = try verifier.readFlux(layout.physical)
                let decoded = format.makeDecoder(settings: settings).decode(shownFlux, layout: layout)
                report.sectors = compare(decoded, with: sectors, layout: layout)
                if report.isGood { break }
                if report.attempts > settings.retries {
                    result.failedTracks.append(location)
                    report.message = L("Verifizieren fehlgeschlagen")
                    monitor.report(
                        .log(L("Spur \(location.cylinder).\(location.head): Verifizieren fehlgeschlagen, gebe nach \(report.attempts) Versuchen auf")))
                    break
                }
                monitor.report(
                    .log(L("Spur \(location.cylinder).\(location.head): Verifizieren fehlgeschlagen, schreibe erneut")))
            }

            monitor.report(.flux(layout.physical, shownFlux))
            monitor.report(.track(report))
            monitor.report(.progress(done: index + 1, total: locations.count))
        }
        return result
    }

    /// Checks what was read back from a freshly written track against what
    /// should be there. A sector that reads cleanly but holds different data
    /// is marked as a conflict.
    private static func compare(_ decoded: DecodedTrack, with expected: [Sector], layout: TrackLayout) -> [Sector] {
        expected.map { want in
            let copies = decoded.sectors.filter { $0.id == want.id }
            let wanted = want.data.padded(from: 0, count: layout.sectorSize)
            var result = want
            if copies.contains(where: { $0.status == .ok && $0.data.padded(from: 0, count: layout.sectorSize) == wanted }) {
                result.status = .ok
            } else if copies.contains(where: { $0.status == .ok }) {
                result.status = .conflict
            } else {
                result.status = copies.first?.status ?? .missing
            }
            return result
        }
    }

    /// Copies raw flux between a source and a sink without decoding it.
    public static func copyFlux(
        from source: FluxSource, to sink: FluxSink, tracks: [CylinderHead],
        monitor: OperationMonitor = OperationMonitor()
    ) throws {
        for (index, location) in tracks.enumerated() {
            try monitor.checkCancelled()
            let fluxmap = try source.readFlux(location)
            if !fluxmap.isEmpty {
                try sink.writeFlux(location, fluxmap)
                monitor.report(.flux(location, fluxmap))
            }
            monitor.report(.progress(done: index + 1, total: tracks.count))
        }
    }
}
