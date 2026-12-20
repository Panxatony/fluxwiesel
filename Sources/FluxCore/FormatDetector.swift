import Foundation

/// A format that fits the disk being examined.
public struct FormatCandidate: Sendable, Identifiable {
    public var format: DiskFormat
    /// Relative difference between the bit cell found on the disk and the one
    /// the format calls for (0 = exact).
    public var clockError: Double

    public var id: String { format.id }
}

public struct DetectionResult: Sendable {
    /// Formats that fit, best first. Several can be equally good: a 720 kB
    /// disk looks the same whether it came from a 3.5" or a 5.25" drive.
    public var candidates: [FormatCandidate] = []
    /// Track spacing of the disk itself, if it could be told apart.
    public var diskDensity: TrackDensity?

    public var best: DiskFormat? { candidates.first?.format }
}

/// Works out which of the known formats a disk is in by trying them all on a
/// few tracks.
///
/// A format fits if cylinder 0 decodes to exactly the sectors the format
/// expects, on every side the format has. Track spacing is settled by looking
/// at which cylinder number the sector headers on physical cylinder 2 claim.
/// The remaining candidates are ranked by how well their bit rate matches.
public enum FormatDetector {
    public static func detect(
        from source: FluxSource, formats: [DiskFormat] = DiskFormat.all,
        driveDensity: TrackDensity = .eightyTrack,
        settings: DecoderSettings = DecoderSettings(),
        monitor: OperationMonitor = OperationMonitor()
    ) throws -> DetectionResult {
        let drive = source.driveDensity ?? driveDensity

        func read(_ location: CylinderHead) throws -> Fluxmap {
            try monitor.checkCancelled()
            let fluxmap = try source.readFlux(location)
            monitor.report(.flux(location, fluxmap))
            return fluxmap
        }
        let side0 = try read(CylinderHead(0, 0))
        guard !side0.isEmpty else {
            throw FluxError(L("Formaterkennung: auf Spur 0 wurde kein Flux gefunden"))
        }
        let side1 = try read(CylinderHead(0, 1))
        // In a 40-track drive every physical cylinder is a logical one, so
        // there is nothing to tell apart.
        let probe = drive == .eightyTrack ? try read(CylinderHead(2, 0)) : Fluxmap()
        let rotationNs = revolutionNs(of: side0, recorded: source.recordedRotationNs)

        var result = DetectionResult()
        var ranked: [(bucket: Int, extra: Int, order: Int, candidate: FormatCandidate)] = []
        // Cylinder 80 is only looked at for formats that go beyond it, and
        // then once. A drive that cannot step that far counts as "nothing there".
        var beyond: Fluxmap?

        for (order, format) in formats.enumerated() {
            try monitor.checkCancelled()
            guard let layout0 = try? format.layout.trackLayout(CylinderHead(0, 0), drive: drive),
                let layout1 = try? format.layout.trackLayout(CylinderHead(0, 1), drive: drive)
            else { continue }
            func decode(_ fluxmap: Fluxmap, _ layout: TrackLayout) -> [Sector] {
                format.makeDecoder(settings: settings).decode(fluxmap, layout: layout)
                    .sectors.filter { $0.status == .ok }
            }

            let sectors0 = decode(side0, layout0)
            guard fits(sectors0, layout0) else { continue }

            let sectors1 = decode(side1, layout1)
            if format.layout.sides == 2 {
                guard fits(sectors1, layout1) else { continue }
            } else if !sectors1.isEmpty {
                // Readable data on the back means it isn't a single-sided disk.
                continue
            }

            // Sector headers carry their cylinder number: on a 40-track disk
            // physical cylinder 2 holds logical cylinder 1.
            let cylinders = decode(probe, layout0).map(\.id.cylinder)
            let ones = cylinders.filter { $0 == 1 }.count
            let twos = cylinders.filter { $0 == 2 }.count
            if ones + twos > 0 {
                let density: TrackDensity = ones > twos ? .fortyTrack : .eightyTrack
                result.diskDensity = density
                if density != format.layout.density { continue }
            }

            // Formats with more than 80 tracks look like their 80-track
            // siblings on the first cylinders; only cylinder 80 tells them apart.
            var extra = 1
            if format.layout.tracks > 80 {
                guard let layout80 = try? format.layout.trackLayout(CylinderHead(80, 0), drive: drive) else { continue }
                if beyond == nil { beyond = (try? read(layout80.physical)) ?? Fluxmap() }
                guard fits(decode(beyond ?? Fluxmap(), layout80), layout80) else { continue }
                extra = 0
            }

            let clocks = sectors0.map(\.clockNs).sorted()
            let measured = clocks[clocks.count / 2]
            let expected = format.bitCellNs * (rotationNs / format.nominalRotationNs)
            let error = abs(measured - expected) / expected
            // Formats within a couple of percent of each other count as
            // equally good and keep their catalogue order.
            // A confirmed extra cylinder outranks the catalogue order.
            ranked.append((Int(error * 50), extra, order, FormatCandidate(format: format, clockError: error)))
        }

        result.candidates =
            ranked
            .sorted { ($0.bucket, $0.extra, $0.order) < ($1.bucket, $1.extra, $1.order) }
            .map(\.candidate)
        if result.candidates.isEmpty {
            monitor.report(.log(L("Formaterkennung: kein bekanntes Format passt zu dieser Diskette.")))
        }
        return result
    }

    /// True if the good sectors are exactly the ones the layout calls for.
    private static func fits(_ sectors: [Sector], _ layout: TrackLayout) -> Bool {
        guard !sectors.isEmpty else { return false }
        let onTrack = sectors.allSatisfy {
            $0.id.cylinder == layout.logical.cylinder && $0.id.head == layout.logical.head
                && $0.encodedSize == layout.sectorSize
        }
        return onTrack && Set(sectors.map(\.id.sector)) == Set(layout.sectorIDs)
    }

    /// Length of one revolution, or the whole fluxmap if that can't be told
    /// (freshly encoded tracks are exactly one revolution long and carry no
    /// marks).
    static func revolutionNs(of fluxmap: Fluxmap, recorded: Double?) -> Double {
        fluxmap.revolutionNs(recorded: recorded) ?? fluxmap.durationNs
    }
}

extension DiskFormat {
    /// Length of one raw bit cell on a disk spinning at the nominal speed.
    public var bitCellNs: Double {
        switch encoding {
        case .ibm(let p): p.targetClockPeriodUs * 1000 / (p.useFM ? 1 : 2)
        case .amiga(let p): p.clockRateUs * 1000
        }
    }
}
