import FluxCore
import FluxHardware
import Foundation

// fluxwiesel-cli: command-line front end to the flux library.

let usageGerman = """
    Aufruf: fluxwiesel-cli <Kommando> [Optionen]

    Kommandos:
      formats                         Unterstützte Diskettenformate auflisten
      devices                         Angeschlossene Greaseweazle-Geräte auflisten
      rpm                             Umdrehungszeit des Laufwerks messen
      detect                          Format der Diskette oder Flux-Datei erkennen
      read    -f FORMAT -o ABBILD     Diskette oder Flux-Datei in ein Sektorabbild lesen
      write   -f FORMAT -i ABBILD     Sektorabbild auf Diskette oder in Flux-Datei schreiben
      rawread  -o FLUXDATEI           Flux unverändert von der Diskette in eine Datei lesen
      rawwrite -s FLUXDATEI           Flux unverändert aus einer Datei auf die Diskette schreiben
      ls -i ABBILD [-o ORDNER]        Dateien eines Abbilds auflisten, mit -o herauskopieren
      inspect -s FLUXDATEI            Takt und Impulsverteilung einer Spur anzeigen

    Optionen:
      -f, --format ID        Format (siehe "formats"); fehlt es bei "read", wird es erkannt
      -s, --source DATEI     Flux-Datei als Quelle (.scp, .flux, KryoFlux .raw) statt Laufwerk
      -d, --dest DATEI       Flux-Datei als Ziel (.scp, .flux) statt Laufwerk
      -i, --input DATEI      Sektorabbild lesen
      -o, --output DATEI     Ausgabedatei
          --copy-flux DATEI  Beim Lesen den Flux zusätzlich in eine Datei schreiben
          --device PFAD      Serieller Port des Greaseweazle (Standard: automatisch)
          --drive X          a oder b (PC-Kabel mit Dreher), 0, 1 oder 2 (gerades Kabel); Standard: a
          --hd               Density-Select-Leitung für HD setzen
          --40               Laufwerk ist ein 40-Spur-Laufwerk
          --revs N           Umdrehungen pro Lesevorgang (Standard: 1.25; mit --copy-flux und bei rawread: 2)
          --retries N        Leseversuche pro Spur (Standard: 5)
          --passes N         Nachlese-Durchgänge für fehlerhafte Spuren (Standard: 0)
          --no-verify        Nach dem Schreiben nicht zurücklesen und vergleichen
      -c, --cylinder N       Zylinder (inspect, rawread/rawwrite: "A-B")
      -h, --head N           Seite
          --lang de|en       Sprache der Ausgabe (Standard: wie das System)
    """

let usageEnglish = """
    Usage: fluxwiesel-cli <command> [options]

    Commands:
      formats                         List the supported disk formats
      devices                         List the attached Greaseweazle devices
      rpm                             Measure the drive's rotation period
      detect                          Detect the format of the disk or flux file
      read    -f FORMAT -o IMAGE      Read a disk or flux file into a sector image
      write   -f FORMAT -i IMAGE      Write a sector image to a disk or flux file
      rawread  -o FLUXFILE            Read flux unchanged from the disk into a file
      rawwrite -s FLUXFILE            Write flux unchanged from a file to the disk
      ls -i IMAGE [-o FOLDER]         List the files of an image, copy them out with -o
      inspect -s FLUXFILE             Show the clock and pulse distribution of a track

    Options:
      -f, --format ID        Format (see "formats"); "read" detects it if omitted
      -s, --source FILE      Flux file as source (.scp, .flux, KryoFlux .raw) instead of the drive
      -d, --dest FILE        Flux file as destination (.scp, .flux) instead of the drive
      -i, --input FILE       Sector image to read
      -o, --output FILE      Output file
          --copy-flux FILE   While reading, also write the flux to a file
          --device PATH      Serial port of the Greaseweazle (default: automatic)
          --drive X          a or b (PC cable with a twist), 0, 1 or 2 (straight cable); default: a
          --hd               Set the density select line for HD
          --40               The drive is a 40-track drive
          --revs N           Revolutions per read (default: 1.25; with --copy-flux and for rawread: 2)
          --retries N        Read attempts per track (default: 5)
          --passes N         Re-read passes for bad tracks (default: 0)
          --no-verify        Do not read back and compare after writing
      -c, --cylinder N       Cylinder (inspect, rawread/rawwrite: "A-B")
      -h, --head N           Side
          --lang de|en       Language of the output (default: as the system)
    """

func usageText() -> String { L10n.language == .english ? usageEnglish : usageGerman }

struct Arguments {
    var command = ""
    var values: [String: String] = [:]
    var flags: Set<String> = []

    static let aliases = [
        "-f": "format", "-s": "source", "-d": "dest", "-i": "input", "-o": "output", "-c": "cylinder",
        "-h": "head",
    ]
    static let flagNames: Set<String> = ["hd", "40", "help", "no-verify"]

    func validate() throws {
        if let language = values["lang"], Language(rawValue: language.lowercased()) == nil {
            throw FluxError(L("Ungültige Sprache '\(language)'; erlaubt sind de und en"))
        }
        if let drive = values["drive"], DriveSettings.Selection(rawValue: drive.lowercased()) == nil {
            throw FluxError(L("Ungültiges Laufwerk '\(drive)'; erlaubt sind a, b, 0, 1 und 2"))
        }
    }

    init(_ args: [String]) throws {
        var rest = args[...]
        command = rest.popFirst() ?? "help"
        while let arg = rest.popFirst() {
            let name = Self.aliases[arg] ?? (arg.hasPrefix("--") ? String(arg.dropFirst(2)) : nil)
            guard let name else { throw FluxError(L("Unerwartetes Argument: \(arg)")) }
            if Self.flagNames.contains(name) {
                flags.insert(name)
            } else {
                guard let value = rest.popFirst() else { throw FluxError(L("Option \(arg) braucht einen Wert")) }
                values[name] = value
            }
        }
    }

    func url(_ name: String) -> URL? { values[name].map { URL(fileURLWithPath: $0) } }

    func required(_ name: String) throws -> String {
        guard let value = values[name] else { throw FluxError(L("Option --\(name) fehlt")) }
        return value
    }

    func format() throws -> DiskFormat {
        let id = try required("format")
        guard let format = DiskFormat.named(id) else {
            throw FluxError(L("Unbekanntes Format '\(id)'; siehe \"fluxwiesel-cli formats\""))
        }
        return format
    }

    var driveSettings: DriveSettings {
        var s = DriveSettings()
        if let drive = values["drive"].flatMap({ DriveSettings.Selection(rawValue: $0.lowercased()) }) {
            s.selection = drive
        }
        s.highDensity = flags.contains("hd")
        if flags.contains("40") { s.density = .fortyTrack }
        if let revs = values["revs"].flatMap(Double.init) { s.revolutions = revs }
        return s
    }

    var decoderSettings: DecoderSettings {
        var s = DecoderSettings()
        if let retries = values["retries"].flatMap(Int.init) { s.retries = retries }
        return s
    }

    /// Parses "N" or "A-B".
    func cylinders(default range: ClosedRange<Int>) throws -> ClosedRange<Int> {
        guard let text = values["cylinder"] else { return range }
        let parts = text.split(separator: "-").compactMap { Int($0) }
        switch parts.count {
        case 1: return parts[0]...parts[0]
        case 2 where parts[0] <= parts[1]: return parts[0]...parts[1]
        default: throw FluxError(L("Ungültige Zylinderangabe '\(text)'"))
        }
    }
}

func openHardware(_ args: Arguments, settings: DriveSettings? = nil) throws -> HardwareFlux {
    let settings = settings ?? args.driveSettings
    if let path = args.values["device"] {
        return HardwareFlux(device: try GreaseweazleDevice(path: path, settings: settings), settings: settings)
    }
    guard let info = DeviceFinder.findAll().first else {
        throw FluxError(L("Kein Greaseweazle gefunden"))
    }
    let hardware = try HardwareFlux(info, settings: settings)
    print(L("Gerät: \(hardware.device.summary)"))
    return hardware
}

let monitor = OperationMonitor(report: { event in
    switch event {
    case .log(let message): print(message)
    case .track(let t):
        let map = t.sectors.map { sector -> String in
            switch sector.status {
            case .ok: "."
            case .badChecksum: "B"
            case .missing: "?"
            case .dataMissing: "!"
            case .conflict: "*"
            }
        }.joined()
        let clock = t.clockNs > 0 ? String(format: " %.2f µs", t.clockNs / 1000) : ""
        print(
            String(format: "%2d.%d: ", t.location.cylinder, t.location.head) + map
                + " \(t.goodSectors)/\(t.sectors.count)" + clock
                + (t.attempts > 1 ? L(" (\(t.attempts) Versuche)") : ""))
    case .flux, .progress: break
    }
})

/// Detects the format of whatever is in `source` and prints the candidates.
func detectFormat(_ source: FluxSource, _ args: Arguments) throws -> DiskFormat {
    let result = try FormatDetector.detect(
        from: source, driveDensity: args.driveSettings.density, settings: args.decoderSettings)
    guard let best = result.best else {
        throw FluxError(L("Kein bekanntes Format passt; bitte mit -f angeben"))
    }
    for (i, c) in result.candidates.enumerated() {
        print(
            (i == 0 ? L("Erkannt:  ") : L("Auch möglich: ")) + c.format.id + " – " + c.format.summary
                + String(format: L(" (Taktabweichung %.1f %%)"), c.clockError * 100))
    }
    return best
}

func run(_ args: Arguments) throws {
    switch args.command {
    case "formats":
        for f in DiskFormat.all {
            print(f.id.padding(toLength: 14, withPad: " ", startingAt: 0) + f.summary)
        }

    case "devices":
        let devices = DeviceFinder.findAll()
        if devices.isEmpty { print(L("Keine Geräte gefunden.")) }
        for d in devices {
            print("\(d.displayName)  \(d.path)")
            if let status = try? FirmwareCheck.status(of: d) {
                print("  \(status.summary)")
                if status.updateAvailable, let page = status.releasePage { print("  \(page.absoluteString)") }
            }
        }

    case "rpm":
        let hardware = try openHardware(args)
        defer { hardware.close() }
        let period = try hardware.measureRotation()
        print(String(format: L("Umdrehungszeit: %.2f ms (%.1f U/min)"), period / 1e6, 60e9 / period))

    case "detect":
        let source: FluxSource =
            try args.url("source").map(FluxFiles.openSource) ?? openHardware(args)
        defer { source.close() }
        _ = try detectFormat(source, args)

    case "read":
        let output = URL(fileURLWithPath: try args.required("output"))
        // Flux that is kept is read in whole revolutions, which takes longer.
        let keepsFlux = args.values["copy-flux"] != nil
        let source: FluxSource =
            try args.url("source").map(FluxFiles.openSource)
            ?? openHardware(args, settings: keepsFlux ? args.driveSettings.forArchive : nil)
        defer { source.close() }
        let format = args.values["format"] != nil ? try args.format() : try detectFormat(source, args)
        let density = args.driveSettings.density
        let copy = try args.url("copy-flux").map {
            try FluxFiles.openSink($0, density: density, rotationNs: format.nominalRotationNs)
        }
        var result = try DiskOperations.read(
            from: source, format: format, driveDensity: density, settings: args.decoderSettings,
            copyFluxTo: copy, monitor: monitor)
        if let passes = args.values["passes"].flatMap(Int.init), passes > 0, result.badSectors > 0 {
            result = try DiskOperations.reread(
                result, from: source, format: format, driveDensity: density,
                settings: args.decoderSettings, passes: passes, monitor: monitor)
        }
        try copy?.close()
        try ImageFiles.write(result.image, layout: format.layout, to: output)
        print(L("\(format.layout.totalBytes / 1024) kB nach \(output.lastPathComponent) geschrieben, \(result.badSectors) fehlerhafte Sektoren"))
        if result.badSectors > 0 { exit(2) }

    case "write":
        let format = try args.format()
        let image = try ImageFiles.read(URL(fileURLWithPath: try args.required("input")), layout: format.layout)
        let density = args.driveSettings.density
        if let dest = args.url("dest") {
            let sink = try FluxFiles.openSink(dest, density: density, rotationNs: format.nominalRotationNs)
            try DiskOperations.write(image, to: sink, format: format, driveDensity: density, monitor: monitor)
            try sink.close()
        } else {
            if let warning = format.writeWarning(drive: density) { print(L("Achtung: \(warning)")) }
            let hardware = try openHardware(args)
            defer { hardware.close() }
            let period = try hardware.measureRotation()
            print(String(format: L("Umdrehungszeit: %.2f ms"), period / 1e6))
            let result = try DiskOperations.write(
                image, to: hardware, format: format, driveDensity: density,
                verifyWith: args.flags.contains("no-verify") ? nil : hardware,
                settings: args.decoderSettings, monitor: monitor)
            if let failure = result.failureDescription {
                print(failure)
                exit(2)
            }
        }
        print(L("Fertig."))

    case "rawread":
        let output = URL(fileURLWithPath: try args.required("output"))
        // An archive wants whole revolutions, bracketed by index pulses.
        let hardware = try openHardware(args, settings: args.driveSettings.forArchive)
        defer { hardware.close() }
        let period = try hardware.measureRotation()
        let sink = try FluxFiles.openSink(output, density: args.driveSettings.density, rotationNs: period)
        let heads = args.values["head"].flatMap(Int.init).map { [$0] } ?? [0, 1]
        let tracks = try args.cylinders(default: 0...79).flatMap { c in heads.map { CylinderHead(c, $0) } }
        try DiskOperations.copyFlux(from: hardware, to: sink, tracks: tracks, monitor: monitor)
        try sink.close()
        print(L("\(tracks.count) Spuren nach \(output.lastPathComponent) geschrieben."))

    case "rawwrite":
        let source = try FluxFiles.openSource(URL(fileURLWithPath: try args.required("source")))
        let hardware = try openHardware(args)
        defer { hardware.close() }
        var tracks = source.availableTracks ?? []
        if args.values["cylinder"] != nil {
            let range = try args.cylinders(default: 0...79)
            tracks = tracks.filter { range.contains($0.cylinder) }
        }
        // A capture holds several revolutions; write exactly one.
        for location in tracks {
            let capture = try source.readFlux(location)
            let flux = capture.firstRevolution(
                periodNs: capture.revolutionNs(recorded: source.recordedRotationNs))
            if !flux.isEmpty { try hardware.writeFlux(location, flux) }
            print(L("Spur \(location.cylinder).\(location.head) geschrieben"))
        }

    case "ls":
        let url = URL(fileURLWithPath: try args.required("input"))
        guard let volume = Filesystems.open([UInt8](try Data(contentsOf: url))) else {
            throw FluxError(L("Kein bekanntes Dateisystem (AmigaDOS oder FAT12) in \(url.lastPathComponent)"))
        }
        print(L("\(volume.kind), Name: \(volume.name.isEmpty ? "–" : volume.name)"))
        let dates = DateFormatter()
        dates.dateFormat = "yyyy-MM-dd HH:mm"
        func list(_ entries: [FileEntry], indent: String) {
            for entry in entries {
                let size = entry.isDirectory ? L("     <DIR>") : String(format: "%10d", entry.size)
                let date = entry.modified.map(dates.string(from:)) ?? "                "
                print("\(size)  \(date)  \(indent)\(entry.name)")
                list(entry.children ?? [], indent: indent + "  ")
            }
        }
        list(volume.entries, indent: "")
        volume.warnings.forEach { print(L("Warnung: \($0)")) }
        let files = volume.allFiles
        print(L("\(files.count) Dateien, \(files.reduce(0) { $0 + $1.size }) Bytes"))
        if let output = args.url("output") {
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            let count = try Filesystems.export(volume.entries, of: volume, to: output)
            print(L("\(count) Dateien nach \(output.path) kopiert."))
        }

    case "inspect":
        let source = try FluxFiles.openSource(URL(fileURLWithPath: try args.required("source")))
        let location = CylinderHead(
            args.values["cylinder"].flatMap(Int.init) ?? 0, args.values["head"].flatMap(Int.init) ?? 0)
        let fluxmap = try source.readFlux(location)
        let estimate = ClockEstimate(fluxmap)
        print(
            String(
                format: L("Spur %d.%d: %.1f ms, %d Impulse, %d Indexmarken, Taktschätzung %.2f µs"),
                location.cylinder, location.head, fluxmap.durationNs / 1e6,
                fluxmap.pulseIntervals().count, fluxmap.indexMarksNs().count, estimate.medianUs))
        let peak = max(estimate.buckets.max() ?? 1, 1)
        for (ticks, count) in estimate.buckets.enumerated() where count * 200 > peak {
            let bar = String(repeating: "█", count: max(count * 60 / peak, 1))
            print(String(format: "%5.2f µs ", Double(ticks) * Flux.nsPerTick / 1000) + bar)
        }

    default:
        print(usageText())
    }
}

do {
    // The language comes first, so that even argument errors are in it.
    if let i = CommandLine.arguments.firstIndex(of: "--lang"), i + 1 < CommandLine.arguments.count,
        let language = Language(rawValue: CommandLine.arguments[i + 1].lowercased())
    {
        L10n.language = language
    }
    let args = try Arguments(Array(CommandLine.arguments.dropFirst()))
    try args.validate()
    if args.flags.contains("help") { print(usageText()) } else { try run(args) }
} catch {
    FileHandle.standardError.write(Data(L("Fehler: \(error.localizedDescription)\n").utf8))
    exit(1)
}
