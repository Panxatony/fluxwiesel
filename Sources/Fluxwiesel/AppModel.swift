import FluxCore
import FluxHardware
import Foundation
import Observation

/// Where flux comes from or goes to.
enum Endpoint: Hashable, Sendable {
    case device(DeviceInfo)
    case file(URL)

    var label: String {
        switch self {
        case .device(let info): info.displayName
        case .file(let url): url.lastPathComponent
        }
    }
}

struct LogEntry: Identifiable {
    enum Level { case info, error }
    let id = UUID()
    let date = Date()
    var level: Level
    var text: String
}

private enum Outcome: Sendable {
    case read(ReadResult)
    case done(String)
    case detected(DetectionResult)
    case written(WriteResult)
}

@MainActor
@Observable
final class AppModel {
    /// The language of the interface. Changing it rebuilds the windows; text
    /// already in the log stays as it was written.
    var language: Language {
        didSet {
            L10n.language = language
            UserDefaults.standard.set(language.rawValue, forKey: "language")
        }
    }

    // Configuration.
    var devices: [DeviceInfo] = []
    /// Firmware of the devices that have been asked, by device id.
    var firmware: [String: FirmwareStatus] = [:]
    var endpoint: Endpoint?
    var formatID = DiskFormat.all[0].id
    var drive = DriveSettings()
    var retries = 5
    var verifyAfterWrite = true
    var rereadPasses = 3
    /// Highest cylinder a raw read goes to.
    var rawLastCylinder = 79
    /// Read whole revolutions, so that the flux can be saved as an archive.
    var archiveQuality = false

    // State of the disk currently shown.
    var tracks: [CylinderHead: TrackReport] = [:]
    var flux: [CylinderHead: Fluxmap] = [:]
    var image: DiskImage?
    /// The files on the disk, if its filesystem is one we can read.
    var volume: (any DiskVolume)?
    /// The image file on show, if the disk shown was opened from a file
    /// rather than read. "Write" then writes this file.
    var openedImage: URL?
    var showsFiles = false
    var shownFormat = DiskFormat.all[0]
    var selection: CylinderHead?
    var selectedSector: Int?

    // Activity.
    var log: [LogEntry] = []
    var isBusy = false
    var activity = ""
    var progress = 0.0
    var errorMessage: String?

    private var worker: Task<Outcome, Error>?
    /// The last read, kept so that bad tracks can be gone over again.
    private var lastRead: ReadResult?

    /// True if there is a read with bad sectors and a drive to re-read from.
    var canReread: Bool { isDeviceSelected && (lastRead?.badSectors ?? 0) > 0 }

    var format: DiskFormat { DiskFormat.named(formatID) ?? DiskFormat.all[0] }
    var badSectors: Int { tracks.values.reduce(0) { $0 + $1.sectors.count - $1.goodSectors } }
    var hasFlux: Bool { !flux.isEmpty }
    var isDeviceSelected: Bool {
        if case .device = endpoint { return true }
        return false
    }

    init() {
        language = UserDefaults.standard.string(forKey: "language").flatMap(Language.init(rawValue:)) ?? .system
        L10n.language = language
        refreshDevices()
    }

    /// Firmware status of the selected device, if known.
    var selectedFirmware: FirmwareStatus? {
        if case .device(let info) = endpoint { firmware[info.id] } else { nil }
    }

    /// Asks each device for its firmware and looks up the newest release.
    /// Skipped while an operation holds the serial port.
    func checkFirmware() {
        guard !isBusy else { return }
        let devices = devices
        firmware = firmware.filter { id, _ in devices.contains { $0.id == id } }
        Task {
            for device in devices {
                let status = await Task.detached { try? FirmwareCheck.status(of: device) }.value
                guard let status, !isBusy else { continue }
                if status.updateAvailable, firmware[device.id] != status { info(status.summary) }
                firmware[device.id] = status
            }
        }
    }

    func refreshDevices() {
        devices = DeviceFinder.findAll()
        if case .device(let current) = endpoint, !devices.contains(current) { endpoint = nil }
        if endpoint == nil, let first = devices.first { endpoint = .device(first) }
        checkFirmware()
    }

    func info(_ text: String) { log.append(LogEntry(level: .info, text: text)) }

    func fail(_ text: String) {
        log.append(LogEntry(level: .error, text: text))
        errorMessage = text
    }

    func stop() { worker?.cancel() }

    // MARK: Operations

    /// Runs a blocking operation off the main actor, feeding its events back
    /// in order.
    /// `then` runs after the operation if it succeeded, to chain another.
    private func run(
        _ title: String, then: (@MainActor () -> Void)? = nil,
        _ body: @escaping @Sendable (OperationMonitor) throws -> Outcome
    ) {
        guard !isBusy else { return }
        isBusy = true
        activity = title
        progress = 0
        info(title)

        let (events, continuation) = AsyncStream<OperationEvent>.makeStream()
        let worker = Task.detached(priority: .userInitiated) {
            defer { continuation.finish() }
            return try body(
                OperationMonitor(report: { continuation.yield($0) }, isCancelled: { Task.isCancelled }))
        }
        self.worker = worker

        Task {
            for await event in events { handle(event) }
            var succeeded = false
            do {
                switch try await worker.value {
                case .read(let result):
                    image = result.image
                    lastRead = result
                    openVolume()
                    info(L("Fertig: \(result.tracks.count) Spuren, \(result.badSectors) fehlerhafte Sektoren."))
                    succeeded = true
                case .done(let message):
                    info(message)
                    succeeded = true
                case .detected(let result):
                    if let best = result.best {
                        formatID = best.id
                        info(L("Erkannt: \(best.name) – \(best.summary)"))
                        let others = result.candidates.dropFirst().map(\.format.name)
                        if !others.isEmpty { info(L("Ebenfalls passend: \(others.joined(separator: ", "))")) }
                        succeeded = true
                    } else {
                        fail(L("Kein bekanntes Format passt zu dieser Diskette."))
                    }
                case .written(let result):
                    if let failure = result.failureDescription {
                        fail(failure)
                    } else {
                        info(L("Schreiben abgeschlossen."))
                        succeeded = true
                    }
                }
            } catch is CancellationError {
                info(L("Abgebrochen."))
            } catch {
                fail(error.localizedDescription)
            }
            isBusy = false
            self.worker = nil
            if succeeded { then?() }
        }
    }

    private func handle(_ event: OperationEvent) {
        switch event {
        case .log(let text): info(text)
        case .track(let report):
            tracks[report.location] = report
            if selection == nil { selection = report.location }
        case .flux(let location, let fluxmap): flux[location] = fluxmap
        case .progress(let done, let total): progress = Double(done) / Double(max(total, 1))
        }
    }

    private func reset(for format: DiskFormat) {
        tracks = [:]
        flux = [:]
        image = nil
        volume = nil
        lastRead = nil
        openedImage = nil
        selection = nil
        selectedSector = nil
        shownFormat = format
    }

    private nonisolated static func openSource(
        _ endpoint: Endpoint, drive: DriveSettings, monitor: OperationMonitor
    ) throws -> FluxSource {
        switch endpoint {
        case .file(let url): return try FluxFiles.openSource(url)
        case .device(let info):
            let hardware = try HardwareFlux(info, settings: drive)
            monitor.report(.log(hardware.device.summary))
            return hardware
        }
    }

    /// Tries every known format on the first tracks and selects the best fit.
    func detectFormat(then: (@MainActor () -> Void)? = nil) {
        guard let endpoint else { return fail(L("Bitte zuerst ein Gerät oder eine Flux-Datei auswählen.")) }
        let drive = drive
        run(L("Erkenne Format von \(endpoint.label) …"), then: then) { monitor in
            let source = try Self.openSource(endpoint, drive: drive, monitor: monitor)
            defer { source.close() }
            return .detected(
                try FormatDetector.detect(from: source, driveDensity: drive.density, monitor: monitor))
        }
    }

    /// Reads the selected drive or flux file and decodes it.
    func readDisk() {
        guard let endpoint else { return fail(L("Bitte zuerst ein Gerät oder eine Flux-Datei auswählen.")) }
        let format = format
        let drive = archiveQuality ? drive.forArchive : drive
        var settings = DecoderSettings()
        settings.retries = retries
        reset(for: format)

        run(L("Lese \(format.name) von \(endpoint.label) …")) { [settings] monitor in
            let source = try Self.openSource(endpoint, drive: drive, monitor: monitor)
            defer { source.close() }
            return .read(
                try DiskOperations.read(
                    from: source, format: format, driveDensity: drive.density, settings: settings,
                    monitor: monitor))
        }
    }

    /// Reads the tracks that still have bad sectors again, keeping everything
    /// already recovered.
    func rereadBadTracks() {
        guard let endpoint, let previous = lastRead else { return }
        let format = shownFormat
        let drive = drive
        let passes = rereadPasses
        var settings = DecoderSettings()
        settings.retries = retries

        run(L("Lese fehlerhafte Spuren von \(endpoint.label) nach …")) { [settings] monitor in
            let source = try Self.openSource(endpoint, drive: drive, monitor: monitor)
            defer { source.close() }
            return .read(
                try DiskOperations.reread(
                    previous, from: source, format: format, driveDensity: drive.density,
                    settings: settings, passes: passes, monitor: monitor))
        }
    }

    /// The format a sector image file calls for, going by its size and
    /// extension, so that an ADF isn't taken for a PC disk. Selects it.
    func selectFormat(forImage url: URL) -> DiskFormat? {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard let guess = DiskFormat.guess(fileSize: size, fileExtension: url.pathExtension, preferred: format)
        else {
            fail(
                L("\(url.lastPathComponent) (\(size) Bytes) passt zu keinem bekannten Format. Erwartet wird ein rohes Sektorabbild, z. B. 901120 Bytes für eine Amiga-Diskette."))
            return nil
        }
        if guess.id != formatID {
            formatID = guess.id
            info(L("Format nach der Abbilddatei gewählt: \(guess.name)"))
        }
        return guess
    }

    /// Shows a sector image file like a disk that was read: map, sectors and
    /// files. Touches no drive.
    func openImage(_ url: URL) {
        guard !isBusy else { return }
        // A flux capture is no image, but the wish is the same: see what is
        // on it. That takes finding its format and decoding it.
        if FluxFileType(url: url) != nil {
            endpoint = .file(url)
            return detectFormat { [weak self] in self?.readDisk() }
        }
        guard let format = selectFormat(forImage: url) else { return }
        do {
            let image = try ImageFiles.read(url, layout: format.layout)
            reset(for: format)
            // A flux file left over as the source has nothing to do with this
            // image; "read" and "write" should mean the drive again.
            if case .file = endpoint { endpoint = devices.first.map { .device($0) } }
            for report in ImageFiles.reports(of: image, layout: format.layout) { tracks[report.location] = report }
            self.image = image
            openedImage = url
            selection = CylinderHead(0, 0)
            info(L("Abbild geöffnet: \(url.lastPathComponent) (\(format.name), \(format.layout.totalBytes / 1024) kB)"))
            openVolume()
        } catch {
            fail(error.localizedDescription)
        }
    }

    /// Encodes a sector image and writes it to the selected drive, or to a
    /// flux file.
    func writeDisk(imageURL: URL, to destination: Endpoint) {
        let format = format
        let drive = drive
        let verify = verifyAfterWrite
        var settings = DecoderSettings()
        settings.retries = retries
        if imageURL == openedImage, format.id == shownFormat.id {
            // The opened image stays on show, for another copy or a look at
            // its files; only the map makes room for what the write reports.
            tracks = [:]
            flux = [:]
        } else {
            reset(for: format)
        }

        run(L("Schreibe \(imageURL.lastPathComponent) als \(format.name) nach \(destination.label) …")) { [settings] monitor in
            let image = try ImageFiles.read(imageURL, layout: format.layout)
            switch destination {
            case .file(let url):
                let sink = try FluxFiles.openSink(
                    url, density: drive.density, rotationNs: format.nominalRotationNs)
                try DiskOperations.write(
                    image, to: sink, format: format, driveDensity: drive.density, monitor: monitor)
                try sink.close()
                return .done(L("Schreiben abgeschlossen."))
            case .device(let info):
                let hardware = try HardwareFlux(info, settings: drive)
                defer { hardware.close() }
                monitor.report(.log(hardware.device.summary))
                let period = try hardware.measureRotation()
                monitor.report(.log(String(format: L("Umdrehungszeit: %.2f ms"), period / 1e6)))
                return .written(
                    try DiskOperations.write(
                        image, to: hardware, format: format, driveDensity: drive.density,
                        verifyWith: verify ? hardware : nil, settings: settings, monitor: monitor))
            }
        }
    }

    func measureSpeed() {
        guard case .device(let info) = endpoint else { return }
        let drive = drive
        run(L("Messe Umdrehungszeit …")) { _ in
            let hardware = try HardwareFlux(info, settings: drive)
            defer { hardware.close() }
            let period = try hardware.measureRotation()
            return .done(String(format: L("Umdrehungszeit: %.2f ms (%.1f U/min)"), period / 1e6, 60e9 / period))
        }
    }

    /// Copies the flux of the whole disk into a file as it comes off the
    /// drive: no format, no decoding, no checking. For disks whose format is
    /// unknown or deliberately odd.
    func rawRead(to url: URL) {
        guard case .device(let device) = endpoint else {
            return fail(L("Zum rohen Lesen bitte ein Greaseweazle auswählen."))
        }
        // An archive wants whole revolutions, bracketed by index pulses.
        let drive = drive.forArchive
        let locations = (0...rawLastCylinder).flatMap { cylinder in
            [CylinderHead(cylinder, 0), CylinderHead(cylinder, 1)]
        }
        reset(for: format)

        run(L("Lese Flux roh von \(device.displayName) nach \(url.lastPathComponent) …")) { [drive] monitor in
            let hardware = try HardwareFlux(device, settings: drive)
            defer { hardware.close() }
            monitor.report(.log(hardware.device.summary))
            let period = try hardware.measureRotation()
            let sink = try FluxFiles.openSink(url, density: drive.density, rotationNs: period)
            try DiskOperations.copyFlux(from: hardware, to: sink, tracks: locations, monitor: monitor)
            try sink.close()
            return .done(
                L("Flux gesichert: \(url.lastPathComponent) (\(locations.count) Spuren, ungeprüft). "
                    + "Zum Prüfen die Datei als Quelle wählen und lesen."))
        }
    }

    /// Looks for a filesystem in the image just read.
    private func openVolume() {
        volume = image.flatMap { Filesystems.open($0, layout: shownFormat.layout) }
        guard let volume else {
            showsFiles = false
            return info(L("Kein bekanntes Dateisystem gefunden (unterstützt: AmigaDOS, FAT12)."))
        }
        let files = volume.allFiles
        info(
            L("Dateisystem: \(volume.kind)\(volume.name.isEmpty ? "" : ", „\(volume.name)“"), \(files.count) Dateien"))
        volume.warnings.forEach { info(L("Warnung: \($0)")) }
        if badSectors > 0 { info(L("Achtung: Dateien in fehlerhaften Sektoren können beschädigt sein.")) }
        showsFiles = true
    }

    /// Copies files from the disk into a folder on the Mac.
    func exportFiles(_ entries: [FileEntry], to directory: URL) {
        guard let volume else { return }
        do {
            let count = try Filesystems.export(entries, of: volume, to: directory)
            info(L("\(count) Dateien nach \(directory.lastPathComponent) kopiert."))
        } catch {
            fail(error.localizedDescription)
        }
    }

    func saveImage(to url: URL) {
        guard let image else { return }
        do {
            try ImageFiles.write(image, layout: shownFormat.layout, to: url)
            info(L("Abbild gesichert: \(url.lastPathComponent) (\(shownFormat.layout.totalBytes / 1024) kB)"))
        } catch {
            fail(error.localizedDescription)
        }
    }

    /// Saves the flux captured during the last operation.
    func saveFlux(to url: URL) {
        // SCP holds whole revolutions; a quick read has none to give.
        if FluxFileType(url: url) == .scp, !flux.values.allSatisfy(\.isIndexAligned) {
            return fail(
                L("Dieser Flux wurde schnell gelesen und enthält keine ganzen Umdrehungen, wie SCP sie braucht. "
                    + "Bitte „Flux in Archivqualität lesen“ einschalten und erneut lesen, „Roh lesen“ verwenden "
                    + "oder als .flux sichern."))
        }
        do {
            let sink = try FluxFiles.openSink(
                url, density: drive.density, rotationNs: shownFormat.nominalRotationNs)
            for location in flux.keys.sorted() {
                try sink.writeFlux(location, flux[location]!)
            }
            try sink.close()
            info(L("Flux gesichert: \(url.lastPathComponent) (\(flux.count) Spuren)"))
        } catch {
            fail(error.localizedDescription)
        }
    }
}
