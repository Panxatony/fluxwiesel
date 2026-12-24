import FluxCore
import Foundation

/// How the drive is wired up and what kind of drive it is.
public struct DriveSettings: Sendable, Hashable {
    public enum BusType: Int, Sendable, CaseIterable {
        case ibmPC = 1
        case shugart = 2
    }

    /// Which drive on the cable, named as the Greaseweazle host tools do:
    /// letters for a PC cable with a twist, numbers for a straight Shugart
    /// cable.
    public enum Selection: String, Sendable, CaseIterable, Identifiable {
        case a, b
        case ds0 = "0"
        case ds1 = "1"
        case ds2 = "2"

        public var id: String { rawValue }

        public var busType: BusType {
            switch self {
            case .a, .b: .ibmPC
            case .ds0, .ds1, .ds2: .shugart
            }
        }

        public var unit: Int {
            switch self {
            case .a, .ds0: 0
            case .b, .ds1: 1
            case .ds2: 2
            }
        }

        public var label: String {
            switch self {
            case .a: L("A – PC-Kabel mit Dreher, Laufwerk am Kabelende")
            case .b: L("B – PC-Kabel mit Dreher, Laufwerk in der Mitte")
            case .ds0: L("0 – gerades Kabel, Jumper DS0")
            case .ds1: L("1 – gerades Kabel, Jumper DS1 (PC-Laufwerk ohne Jumper)")
            case .ds2: L("2 – gerades Kabel, Jumper DS2")
            }
        }
    }

    public var selection = Selection.a
    public var unit: Int { selection.unit }
    public var busType: BusType { selection.busType }
    public var highDensity = false
    public var density = TrackDensity.eightyTrack
    /// How much of a track to capture when reading. Up to 1.5 revolutions
    /// are read by the clock, starting wherever the disk happens to be, which
    /// is quickest and enough for decoding. More than that is read from
    /// index pulse to index pulse, as flux archives want it.
    public var revolutions = 1.25

    /// Revolutions to capture for a flux archive.
    public static let archiveRevolutions = 2.0

    /// These settings, changed if need be to read whole revolutions.
    public var forArchive: DriveSettings {
        var copy = self
        copy.revolutions = max(revolutions, Self.archiveRevolutions)
        return copy
    }

    public init() {}
}

/// A floppy controller we can drive directly.
public protocol FloppyDevice: AnyObject {
    var summary: String { get }
    func rotationalPeriodNs() throws -> Double
    func seek(cylinder: Int) throws
    func readFlux(_ location: CylinderHead, revolutions: Double) throws -> Fluxmap
    func writeFlux(_ location: CylinderHead, _ fluxmap: Fluxmap) throws
    func erase(_ location: CylinderHead) throws
    func close()
}

/// The Greaseweazle wire protocol. Command numbers, packet layouts and the
/// flux stream encoding follow `usb.py` of the Greaseweazle host tools.
public enum GW {
    enum Cmd: UInt8 {
        case getInfo = 0
        case seek = 2
        case head = 3
        case motor = 6
        case readFlux = 7
        case writeFlux = 8
        case getFluxStatus = 9
        case select = 12
        case deselect = 13
        case setBusType = 14
        case setPin = 15
        case reset = 16
        case eraseFlux = 17
    }

    enum Ack {
        static let fluxOverflow: UInt8 = 4
        static let fluxUnderflow: UInt8 = 5
        static var names: [UInt8: String] { [
            0: "OK", 1: L("Unbekanntes Kommando"), 2: L("Kein Indexsignal"),
            3: L("Spur 0 nicht gefunden"), 4: L("Flux-Überlauf"), 5: L("Flux-Unterlauf"),
            6: L("Diskette ist schreibgeschützt"), 7: L("Kein Laufwerk ausgewählt"),
            8: L("Kein Bustyp (Shugart, IBM PC) festgelegt"), 9: L("Ungültige Laufwerksnummer"),
            10: L("Ungültiger Pin"), 11: L("Ungültiger Zylinder"), 12: L("SRAM erschöpft"), 13: L("Flash erschöpft"),
        ] }
    }

    static let fluxOpIndex = 1
    static let fluxOpSpace = 2
    static let fluxOpAstable = 3
    static let baudNormal: speed_t = 9600
    static let baudClearComms: speed_t = 10000

    /// The oldest firmware the host tools still talk to.
    public static let earliestSupportedFirmware = (major: 0, minor: 31)

    /// What usually lies behind an error, for the ones beginners run into.
    static var hints: [UInt8: String] { [
        2: L("Meist ist das falsche Laufwerk gewählt (A/B bei Kabel mit Dreher, 0–2 bei geradem Kabel). "
            + "Sonst: Stromversorgung des Laufwerks, verdreht aufgestecktes Flachbandkabel oder keine Diskette eingelegt."),
        3: L("Meist bekommt das Laufwerk zu wenig Strom: anderen USB-Port oder ein eigenes Netzteil verwenden. "
            + "Bei mehreren Laufwerken am Kabel auch die Laufwerksauswahl prüfen."),
        4: L("Die USB-Verbindung ist gestört: anderen USB-Port oder ein anderes Kabel verwenden."),
        5: L("Die USB-Verbindung ist gestört: anderen USB-Port oder ein anderes Kabel verwenden."),
        6: L("Schreibschutz der Diskette aufheben."),
        7: L("Bitte ein Laufwerk auswählen."),
    ] }

    public struct CommandError: Error, LocalizedError {
        public var command: UInt8
        public var code: UInt8
        public var errorDescription: String? {
            let text = "Greaseweazle: " + (Ack.names[code] ?? L("Unbekannter Fehler \(code)"))
            return GW.hints[code].map { "\(text). \($0)" } ?? text
        }
    }

    private static func read28(_ br: inout ByteReader) -> Int {
        var v = (br.read8() & 0xfe) >> 1
        v += (br.read8() & 0xfe) << 6
        v += (br.read8() & 0xfe) << 13
        v += (br.read8() & 0xfe) << 20
        return v
    }

    private static func write28(_ w: inout ByteWriter, _ v: Int) {
        w.write8(1 | (v << 1) & 0xff)
        w.write8(1 | (v >> 6) & 0xff)
        w.write8(1 | (v >> 13) & 0xff)
        w.write8(1 | (v >> 20) & 0xff)
    }

    /// Converts a flux stream as sent by the device into a fluxmap.
    public static func decodeStream(_ stream: [UInt8], sampleFrequency: Double) throws -> Fluxmap {
        let scale = Flux.tickFrequency / sampleFrequency
        var br = ByteReader(stream)
        var bytes: [UInt8] = []
        bytes.reserveCapacity(stream.count * 2)
        var ticksGw = 0
        var lastEventFl = 0
        var indexGw = -1

        func emit(upTo ticksFl: Int, flags: UInt8) {
            var delta = max(ticksFl - lastEventFl, 0)
            while delta > 0x3f {
                bytes.append(0x3f)
                delta -= 0x3f
            }
            bytes.append(UInt8(delta) | flags)
            lastEventFl = max(ticksFl, lastEventFl)
        }

        /// Marks an index that no later pulse has brought out.
        func emitPendingIndex() {
            guard indexGw != -1 else { return }
            emit(upTo: Int((Double(indexGw) * scale).rounded()), flags: Flux.index)
            indexGw = -1
        }

        while !br.eof {
            let b = br.read8()
            if b == 0 { break }
            if b == 255 {
                switch br.read8() {
                case fluxOpIndex:
                    emitPendingIndex()
                    indexGw = ticksGw + read28(&br)
                case fluxOpSpace: ticksGw += read28(&br)
                case fluxOpAstable: _ = read28(&br)
                case let op: throw FluxError(L("Greaseweazle: unbekannter Opcode \(op) im Flux-Datenstrom"))
                }
                continue
            }
            ticksGw += b < 250 ? b : 250 + (b - 250) * 255 + br.read8() - 1

            let ticksFl = Int((Double(ticksGw) * scale).rounded())
            var flags = Flux.pulse
            if indexGw != -1 {
                let indexFl = Int((Double(indexGw) * scale).rounded())
                if indexFl < ticksFl {
                    emit(upTo: indexFl, flags: Flux.index)
                    indexGw = -1
                } else if indexFl == ticksFl {
                    flags |= Flux.index
                    indexGw = -1
                }
            }
            emit(upTo: ticksFl, flags: flags)
        }
        // The index that ends a read can come after the last pulse, and on a
        // blank disk there are no pulses at all.
        emitPendingIndex()
        return Fluxmap(bytes: bytes)
    }

    /// Converts a fluxmap into the stream format the device expects for
    /// writing.
    public static func encodeStream(_ fluxmap: Fluxmap, sampleFrequency: Double) -> [UInt8] {
        let scale = sampleFrequency / Flux.tickFrequency
        // Convert on absolute timestamps so rounding errors don't accumulate.
        var intervals: [Int] = []
        var ticksFl = 0
        var ticksGw = 0
        for b in fluxmap.bytes {
            ticksFl += Int(b & 0x3f)
            if b & Flux.pulse != 0 {
                let now = Int(Double(ticksFl) * scale)
                intervals.append(now - ticksGw)
                ticksGw = now
            }
        }

        // Long gaps are written as "no flux area": a space followed by an
        // astable oscillation, exactly as the host tools do.
        let nfaThreshold = Int((150e-6 * sampleFrequency).rounded())
        let nfaPeriod = Int((1.25e-6 * sampleFrequency).rounded())
        let dummyFlux = Int((100e-6 * sampleFrequency).rounded())

        var w = ByteWriter()
        for value in intervals + [dummyFlux] {
            if value <= 0 {
                continue
            } else if value < 250 {
                w.write8(value)
            } else if value > nfaThreshold {
                w.write8(255)
                w.write8(fluxOpSpace)
                write28(&w, value)
                w.write8(255)
                w.write8(fluxOpAstable)
                write28(&w, nfaPeriod)
            } else {
                let high = (value - 250) / 255
                if high < 5 {
                    w.write8(250 + high)
                    w.write8(1 + (value - 250) % 255)
                } else {
                    w.write8(255)
                    w.write8(fluxOpSpace)
                    write28(&w, value - 249)
                    w.write8(249)
                }
            }
        }
        w.write8(0)  // end of stream
        return w.data
    }
}

public final class GreaseweazleDevice: FloppyDevice {
    private let port: SerialPort
    private let settings: DriveSettings
    public let firmware: (major: Int, minor: Int)
    public let hardwareModel: Int
    public let sampleFrequency: Double
    private var cachedRotationNs: Double?
    private var motorOn = false

    public var summary: String {
        L("Greaseweazle F\(hardwareModel), Firmware \(firmware.major).\(firmware.minor), \(Int(sampleFrequency / 1e6)) MHz Abtastrate")
    }

    /// Asks the device for its firmware version without touching a drive.
    public static func firmwareVersion(path: String) throws -> FirmwareVersion {
        let port = try SerialPort(path: path)
        defer { port.close() }
        var info = try getInfo(port)
        return FirmwareVersion(major: info.read8(), minor: info.read8())
    }

    private static func getInfo(_ port: SerialPort) throws -> ByteReader {
        // Twiddling the baud rate tells the device that the stream was reset.
        port.flushOutput()
        try port.setSpeed(GW.baudClearComms)
        try port.setSpeed(GW.baudNormal)
        port.flushInput()

        try send(port, [GW.Cmd.getInfo.rawValue, 3, 0])
        return ByteReader(try port.read(32))
    }

    public init(path: String, settings: DriveSettings) throws {
        self.settings = settings
        port = try SerialPort(path: path)
        var info = try Self.getInfo(port)
        firmware = (info.read8(), info.read8())
        let isMainFirmware = info.read8() != 0
        info.skip(1)  // highest supported command
        sampleFrequency = Double(info.readLe32())
        let model = info.read8()
        hardwareModel = model == 0 ? 1 : model

        guard isMainFirmware else {
            throw FluxError(L("Das Greaseweazle ist im Firmware-Update-Modus; bitte zuerst mit \"gw update\" aktualisieren"))
        }
        guard firmware >= GW.earliestSupportedFirmware else {
            throw FluxError(
                L("Greaseweazle-Firmware \(firmware.major).\(firmware.minor) ist zu alt; bitte mit \"gw update\" aktualisieren"))
        }

        try command(.setBusType, UInt8(settings.busType.rawValue))
        try command(.select, UInt8(settings.unit))
        // Pin 2 is the density select line. Not every model can drive it.
        try? command(.setPin, 2, settings.highDensity ? 1 : 0)
    }

    private static func send(_ port: SerialPort, _ packet: [UInt8]) throws {
        try port.write(packet)
        let reply = try port.read(2)
        guard reply[0] == packet[0] else {
            throw FluxError(
                String(format: L("Greaseweazle: unerwartete Antwort (%02x statt %02x)"), reply[0], packet[0]))
        }
        if reply[1] != 0 { throw GW.CommandError(command: packet[0], code: reply[1]) }
    }

    private func command(_ cmd: GW.Cmd, _ payload: UInt8...) throws {
        try Self.send(port, [cmd.rawValue, UInt8(payload.count + 2)] + payload)
    }

    private func command(_ cmd: GW.Cmd, payload: [UInt8]) throws {
        try Self.send(port, [cmd.rawValue, UInt8(payload.count + 2)] + payload)
    }

    private func position(_ location: CylinderHead) throws {
        if !motorOn {
            try command(.select, UInt8(settings.unit))
            try command(.motor, UInt8(settings.unit), 1)
            motorOn = true
        }
        try command(.seek, UInt8(truncatingIfNeeded: location.cylinder))
        try command(.head, UInt8(location.head))
    }

    public func seek(cylinder: Int) throws {
        try position(CylinderHead(cylinder, 0))
    }

    /// Reads raw flux, stopping after `indexes` index pulses or after
    /// `ticks` sample clock ticks, whichever is given.
    private func readStream(indexes: Int, ticks: Int = 0) throws -> [UInt8] {
        var retries = 5
        while true {
            do {
                var packet = ByteWriter()
                packet.writeLe32(ticks)  // 0: no time limit
                packet.writeLe16(indexes)
                try command(.readFlux, payload: packet.data)

                var stream: [UInt8] = []
                repeat {
                    stream += try port.readAvailable(timeout: 15)
                } while stream.last != 0
                try command(.getFluxStatus)
                return stream
            } catch let error as GW.CommandError where error.code == GW.Ack.fluxOverflow && retries > 0 {
                retries -= 1
            }
        }
    }

    public func readFlux(_ location: CylinderHead, revolutions: Double) throws -> Fluxmap {
        if revolutions <= 1.5 {
            // No waiting for the index: just take a bit more than one turn.
            let period = try rotationalPeriodNs()
            try position(location)
            let ticks = Int(max(revolutions, 1.05) * period / 1e9 * sampleFrequency)
            return try GW.decodeStream(try readStream(indexes: 0, ticks: ticks), sampleFrequency: sampleFrequency)
        }
        try position(location)
        // N+1 index pulses bracket N complete revolutions.
        let stream = try readStream(indexes: Int(revolutions.rounded(.up)) + 1)
        return try GW.decodeStream(stream, sampleFrequency: sampleFrequency)
    }

    public func rotationalPeriodNs() throws -> Double {
        if let cachedRotationNs { return cachedRotationNs }
        try position(CylinderHead(0, 0))
        let flux = try GW.decodeStream(try readStream(indexes: 2), sampleFrequency: sampleFrequency)
        let marks = flux.indexMarksNs()
        guard marks.count >= 2 else {
            throw FluxError(L("Umdrehungszeit kann nicht bestimmt werden (Diskette eingelegt?)"))
        }
        let period = marks[1] - marks[0]
        cachedRotationNs = period
        return period
    }

    public func writeFlux(_ location: CylinderHead, _ fluxmap: Fluxmap) throws {
        try position(location)
        let stream = GW.encodeStream(fluxmap, sampleFrequency: sampleFrequency)
        var retries = 5
        while true {
            do {
                // Start at the index pulse and stop at the next one.
                try command(.writeFlux, 1, 1)
                try port.write(stream, timeout: 15)
                _ = try port.read(1, timeout: 15)  // sync with the device
                try command(.getFluxStatus)
                return
            } catch let error as GW.CommandError where error.code == GW.Ack.fluxUnderflow && retries > 0 {
                retries -= 1
            }
        }
    }

    public func erase(_ location: CylinderHead) throws {
        try position(location)
        let periodNs = cachedRotationNs ?? 200e6
        var packet = ByteWriter()
        packet.writeLe32(Int(periodNs * 1.1 / 1e9 * sampleFrequency))
        try command(.eraseFlux, payload: packet.data)
        _ = try port.read(1, timeout: 15)
        try command(.getFluxStatus)
    }

    public func close() {
        try? command(.motor, UInt8(settings.unit), 0)
        try? command(.deselect)
        motorOn = false
        port.close()
    }
}
