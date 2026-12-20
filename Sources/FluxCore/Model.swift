import Foundation

public struct CylinderHead: Sendable, Hashable, Comparable, Codable {
    public var cylinder: Int
    public var head: Int

    public init(_ cylinder: Int, _ head: Int) {
        self.cylinder = cylinder
        self.head = head
    }

    public static func < (a: Self, b: Self) -> Bool {
        (a.cylinder, a.head) < (b.cylinder, b.head)
    }
}

public struct SectorID: Sendable, Hashable, Comparable {
    public var cylinder: Int
    public var head: Int
    public var sector: Int

    public init(_ cylinder: Int, _ head: Int, _ sector: Int) {
        self.cylinder = cylinder
        self.head = head
        self.sector = sector
    }

    public static func < (a: Self, b: Self) -> Bool {
        (a.cylinder, a.head, a.sector) < (b.cylinder, b.head, b.sector)
    }
}

public enum SectorStatus: Int, Sendable, Codable {
    case ok
    case badChecksum
    case missing
    case dataMissing
    case conflict

    public var label: String {
        switch self {
        case .ok: "OK"
        case .badChecksum: L("Prüfsummenfehler")
        case .missing: L("nicht gefunden")
        case .dataMissing: L("Kopf ohne Daten")
        case .conflict: L("widersprüchliche Daten")
        }
    }
}

/// A decoded sector.
public struct Sector: Sendable {
    public var id: SectorID
    public var status: SectorStatus = .missing
    public var physical = CylinderHead(0, 0)
    public var clockNs = 0.0
    public var headerStartNs = 0.0
    public var headerEndNs = 0.0
    public var dataStartNs = 0.0
    public var dataEndNs = 0.0
    public var data: [UInt8] = []
    /// Size of the sector as recorded on the disk, which can differ from the
    /// size the format expects. 0 if unknown.
    public var encodedSize = 0

    public init(id: SectorID, status: SectorStatus = .missing, data: [UInt8] = []) {
        self.id = id
        self.status = status
        self.data = data
    }
}

/// A sector image: the logical contents of a disk.
public struct DiskImage: Sendable {
    public private(set) var sectors: [SectorID: Sector] = [:]

    public init() {}

    public subscript(_ c: Int, _ h: Int, _ s: Int) -> Sector? {
        get { sectors[SectorID(c, h, s)] }
        set { sectors[SectorID(c, h, s)] = newValue }
    }

    public mutating func put(_ sector: Sector) { sectors[sector.id] = sector }

    public var isEmpty: Bool { sectors.isEmpty }
    public var totalBytes: Int { sectors.values.reduce(0) { $0 + $1.data.count } }
}

public enum TrackDensity: String, Sendable, Codable, CaseIterable {
    case fortyTrack
    case eightyTrack
}

/// The geometry of one logical track and where it lives on the physical disk.
public struct TrackLayout: Sendable, Hashable {
    public var logical: CylinderHead
    public var physical: CylinderHead
    /// Number of physical tracks covered by this logical track (2 when a
    /// 40-track format is used in an 80-track drive).
    public var groupSize: Int
    public var sectorSize: Int
    public var sectorIDs: [Int]
}

/// The geometry of a whole disk.
public struct DiskLayout: Sendable, Hashable {
    public var tracks: Int
    public var sides: Int
    public var sectorSize: Int
    public var sectorIDs: [Int]
    public var density: TrackDensity
    public var swapSides: Bool

    public init(
        tracks: Int, sides: Int, sectorSize: Int = 512, firstSector: Int, sectorCount: Int,
        density: TrackDensity = .eightyTrack, swapSides: Bool = false
    ) {
        self.tracks = tracks
        self.sides = sides
        self.sectorSize = sectorSize
        sectorIDs = Array(firstSector..<(firstSector + sectorCount))
        self.density = density
        self.swapSides = swapSides
    }

    public var totalBytes: Int { tracks * sides * sectorIDs.count * sectorSize }

    /// Logical track locations in image (cylinder, head) order.
    public var logicalLocations: [CylinderHead] {
        (0..<tracks).flatMap { c in (0..<sides).map { CylinderHead(c, $0) } }
    }

    public func trackLayout(_ location: CylinderHead, drive: TrackDensity) throws -> TrackLayout {
        let step: Int
        switch (density, drive) {
        case (.fortyTrack, .eightyTrack): step = 2
        case (.eightyTrack, .fortyTrack):
            throw FluxError(L("Ein 80-Spur-Format kann nicht in einem 40-Spur-Laufwerk verarbeitet werden"))
        default: step = 1
        }
        let head = swapSides ? 1 - location.head : location.head
        return TrackLayout(
            logical: location,
            physical: CylinderHead(location.cylinder * step, head),
            groupSize: step,
            sectorSize: sectorSize,
            sectorIDs: sectorIDs)
    }
}

/// Parameters for the IBM (FM/MFM) scheme. Defaults match FluxEngine's.
public struct IBMParameters: Sendable, Hashable {
    // Decoder.
    public var ignoreSideByte = false
    public var ignoreTrackByte = false
    public var invertSideByte = false
    /// Sector numbers that are dropped wherever they turn up. Some Atari ST
    /// formatters leave a stray header numbered 66 on the track.
    public var ignoreSectors: Set<Int> = []
    // Encoder.
    public var emitIAM = true
    public var targetClockPeriodUs = 4.0
    public var useFM = false
    public var idamByte = 0x5554
    public var damByte = 0x5545
    public var gap0 = 80
    public var gap1 = 50
    public var gap2 = 22
    public var gap3 = 80
    public var gapFillByte = 0x9254
    public var targetRotationalPeriodMs = 200.0

    public init() {}
}

public struct AmigaParameters: Sendable, Hashable {
    public var clockRateUs = 2.0
    public var postIndexGapMs = 0.5
    public init() {}
}

public enum Encoding: Sendable, Hashable {
    case ibm(IBMParameters)
    case amiga(AmigaParameters)
}

/// A disk format profile: geometry plus on-disk encoding.
public struct DiskFormat: Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var summary: String
    public var layout: DiskLayout
    public var encoding: Encoding
    public var imageExtension: String

    /// Nominal rotation period of a disk in this format.
    public var nominalRotationNs: Double {
        switch encoding {
        case .ibm(let p): p.targetRotationalPeriodMs * 1e6
        case .amiga: 200e6
        }
    }
}

extension DiskFormat {
    private static func ibm(
        _ id: String, _ summary: String, tracks: Int, sides: Int, sectors: Int,
        sectorSize: Int = 512, density: TrackDensity = .eightyTrack,
        rotationMs: Double, clockUs: Double, gap0: Int? = nil, gap3: Int? = nil
    ) -> DiskFormat {
        var p = IBMParameters()
        p.targetRotationalPeriodMs = rotationMs
        p.targetClockPeriodUs = clockUs
        if let gap0 { p.gap0 = gap0 }
        if let gap3 { p.gap3 = gap3 }
        return DiskFormat(
            id: "ibm.\(id)", name: L("IBM PC \(id)"), summary: summary,
            layout: DiskLayout(
                tracks: tracks, sides: sides, sectorSize: sectorSize, firstSector: 1,
                sectorCount: sectors, density: density),
            encoding: .ibm(p), imageExtension: "img")
    }

    /// An Atari ST format: the IBM scheme without an index address mark and
    /// with tighter gaps, so that ten sectors fit on a track.
    private static func atariST(_ id: String, _ summary: String, tracks: Int, sides: Int, sectors: Int) -> DiskFormat {
        var p = IBMParameters()
        p.emitIAM = false
        p.gap0 = 80
        p.gap2 = 22
        p.gap3 = 34
        p.ignoreSectors = [66]
        return DiskFormat(
            id: "atarist.\(id)", name: "Atari ST \(id)", summary: summary,
            layout: DiskLayout(tracks: tracks, sides: sides, firstSector: 1, sectorCount: sectors),
            encoding: .ibm(p), imageExtension: "st")
    }

    /// The built-in profiles. Geometry and timings are taken from FluxEngine's
    /// `ibm`, `amiga` and `atarist` profiles.
    public static var all: [DiskFormat] { [
        ibm("1440", L("1440 kB 3,5\" 80 Spuren, 18 Sektoren, DSHD"), tracks: 80, sides: 2, sectors: 18, rotationMs: 200, clockUs: 2),
        ibm("720_135", L("720 kB 3,5\" 80 Spuren, 9 Sektoren, DSDD"), tracks: 80, sides: 2, sectors: 9, rotationMs: 200, clockUs: 4),
        ibm("1680", L("1680 kB 3,5\" 80 Spuren, 21 Sektoren, DSHD (DMF)"), tracks: 80, sides: 2, sectors: 21, rotationMs: 200, clockUs: 2, gap0: 20, gap3: 12),
        ibm("1200", L("1200 kB 5,25\" 80 Spuren, 15 Sektoren, DSHD"), tracks: 80, sides: 2, sectors: 15, rotationMs: 167, clockUs: 2),
        ibm("1232", L("1232 kB 5,25\" 77 Spuren, 8 Sektoren, DSHD"), tracks: 77, sides: 2, sectors: 8, sectorSize: 1024, rotationMs: 167, clockUs: 2),
        ibm("720_96", L("720 kB 5,25\" 80 Spuren, 9 Sektoren, DSDD"), tracks: 80, sides: 2, sectors: 9, rotationMs: 166, clockUs: 3.33),
        ibm("360", L("360 kB 5,25\" 40 Spuren, 9 Sektoren, DSDD"), tracks: 40, sides: 2, sectors: 9, density: .fortyTrack, rotationMs: 167, clockUs: 3.333),
        ibm("320", L("320 kB 5,25\" 40 Spuren, 8 Sektoren, DSDD"), tracks: 40, sides: 2, sectors: 8, density: .fortyTrack, rotationMs: 167, clockUs: 3.333),
        ibm("180", L("180 kB 5,25\" 40 Spuren, 9 Sektoren, SSDD"), tracks: 40, sides: 1, sectors: 9, density: .fortyTrack, rotationMs: 167, clockUs: 3.333),
        ibm("160", L("160 kB 5,25\" 40 Spuren, 8 Sektoren, SSDD"), tracks: 40, sides: 1, sectors: 8, density: .fortyTrack, rotationMs: 167, clockUs: 3.333),
        DiskFormat(
            id: "amiga", name: "Amiga", summary: L("880 kB 3,5\" DSDD, 11 Sektoren"),
            layout: DiskLayout(tracks: 80, sides: 2, firstSector: 0, sectorCount: 11),
            encoding: .amiga(AmigaParameters()), imageExtension: "adf"),
        atariST("360", L("360 kB 3,5\" 80 Spuren, 9 Sektoren, SSDD"), tracks: 80, sides: 1, sectors: 9),
        atariST("370", L("370 kB 3,5\" 82 Spuren, 9 Sektoren, SSDD"), tracks: 82, sides: 1, sectors: 9),
        atariST("400", L("400 kB 3,5\" 80 Spuren, 10 Sektoren, SSDD"), tracks: 80, sides: 1, sectors: 10),
        atariST("410", L("410 kB 3,5\" 82 Spuren, 10 Sektoren, SSDD"), tracks: 82, sides: 1, sectors: 10),
        atariST("720", L("720 kB 3,5\" 80 Spuren, 9 Sektoren, DSDD"), tracks: 80, sides: 2, sectors: 9),
        atariST("740", L("740 kB 3,5\" 82 Spuren, 9 Sektoren, DSDD"), tracks: 82, sides: 2, sectors: 9),
        atariST("800", L("800 kB 3,5\" 80 Spuren, 10 Sektoren, DSDD"), tracks: 80, sides: 2, sectors: 10),
        atariST("820", L("820 kB 3,5\" 82 Spuren, 10 Sektoren, DSDD"), tracks: 82, sides: 2, sectors: 10),
    ] }

    public static func named(_ id: String) -> DiskFormat? {
        all.first { $0.id == id }
    }
}
