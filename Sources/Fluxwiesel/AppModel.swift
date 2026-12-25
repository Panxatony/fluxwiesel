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

/// What "write" puts on a disk: a file, or the image on show after changes.
enum ImageSource: Sendable {
    case file(URL)
    case memory(DiskImage, name: String)

    var name: String {
        switch self {
        case .file(let url): url.lastPathComponent
        case .memory(_, let name): name
        }
    }
}

/// What the track and flux events of an operation do to the disk on show.
enum EventUse: Sendable {
    /// They are what is shown.
    case show
    /// They improve the last read, image included.
    case merge
    /// They belong to another disk.
    case ignore
}

enum Outcome: Sendable {
    case read(ReadResult)
    case done(String)
    case detected(DetectionResult)
    case written(WriteResult)
}

@MainActor
@Observable
final class AppModel {
    /// The language chosen in the settings; nil follows the system. Changing
    /// it rebuilds the windows; text already in the log stays as it was
    /// written.
    var chosenLanguage: Language? {
        didSet {
            L10n.language = language
            // Nothing stored means the system language, also when that changes.
            defaults.set(chosenLanguage?.rawValue, forKey: "language")
        }
    }
    /// The language of the interface.
    var language: Language { chosenLanguage ?? .system }
    private let defaults: UserDefaults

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
    /// An image to go back to, and the name of the change it undoes or redoes.
    struct EditState {
        var bytes: [UInt8]
        var change: String
    }
    /// Images before each change to the files, newest last, for undo. Empty
    /// means the image on show is as it was opened, read or last saved.
    private(set) var undoStates: [EditState] = []
    /// Images after each change that was undone, for redo.
    private(set) var redoStates: [EditState] = []
    var canUndo: Bool { !isBusy && !undoStates.isEmpty }
    var canRedo: Bool { !isBusy && !redoStates.isEmpty }
    var isModified: Bool { !undoStates.isEmpty }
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
    /// What didn't work, as the title of the alert with the message.
    private(set) var errorTitle = ""

    private var worker: Task<Outcome, Error>?
    /// The firmware query that may hold the serial port at the moment.
    private var portCheck: Task<FirmwareVersion?, Never>?
    /// The last read, kept so that bad tracks can be gone over again.
    private var lastRead: ReadResult?
    /// What the events of the running operation mean for the disk on show.
    private var eventUse = EventUse.show

    /// True if there is a read with bad sectors and a drive to re-read from.
    var canReread: Bool { isDeviceSelected && (lastRead?.badSectors ?? 0) > 0 }

    var format: DiskFormat { DiskFormat.named(formatID) ?? DiskFormat.all[0] }
    var badSectors: Int { tracks.values.reduce(0) { $0 + $1.sectors.count - $1.goodSectors } }
    /// Sectors of the image itself that are missing or damaged. The map can
    /// say something else: after writing it shows what the disk reads like.
    var badImageSectors: Int {
        guard let image else { return 0 }
        let layout = shownFormat.layout
        return layout.logicalLocations.reduce(0) { count, location in
            count + layout.sectorIDs.count { image[location.cylinder, location.head, $0]?.status != .ok }
        }
    }
    var hasFlux: Bool { !flux.isEmpty }
    var isDeviceSelected: Bool {
        if case .device = endpoint { return true }
        return false
    }

    /// Tests pass false to leave attached hardware and the network alone.
    init(findsDevices: Bool = true, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        chosenLanguage = defaults.string(forKey: "language").flatMap(Language.init(rawValue:))
        L10n.language = language
        if findsDevices { refreshDevices() }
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
                guard !isBusy else { return }
                // Operations wait for this part, which holds the port only
                // briefly, but not for the answer from the network.
                let check = Task.detached { try? GreaseweazleDevice.firmwareVersion(path: device.path) }
                portCheck = check
                guard let installed = await check.value else { continue }
                let status = await Task.detached { FirmwareCheck.status(installed: installed) }.value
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

    func fail(_ text: String, title: String) {
        errorTitle = title
        log.append(LogEntry(level: .error, text: text))
        errorMessage = text
    }

    func stop() { worker?.cancel() }

    // MARK: Operations

    /// Runs a blocking operation off the main actor, feeding its events back
    /// in order.
    /// `then` runs after the operation if it succeeded, to chain another.
    func run(
        _ title: String, failure: String, use: EventUse = .show, then: (@MainActor () -> Void)? = nil,
        _ body: @escaping @Sendable (OperationMonitor) throws -> Outcome
    ) {
        guard !isBusy else { return }
        isBusy = true
        activity = title
        progress = 0
        eventUse = use
        info(title)

        let (events, continuation) = AsyncStream<OperationEvent>.makeStream()
        let worker = Task.detached(priority: .userInitiated) { [portCheck] in
            defer { continuation.finish() }
            _ = await portCheck?.value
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
                        fail(L("Kein bekanntes Format passt zu dieser Diskette."), title: failure)
                    }
                case .written(let result):
                    if let reason = result.failureDescription {
                        fail(reason, title: failure)
                    } else {
                        info(L("Schreiben abgeschlossen."))
                        succeeded = true
                    }
                }
            } catch is CancellationError {
                info(L("Abgebrochen."))
            } catch {
                fail(error.localizedDescription, title: failure)
            }
            // A re-read that was stopped has still recovered something.
            if use == .merge, !succeeded { openVolume() }
            isBusy = false
            self.worker = nil
            if succeeded { then?() }
        }
    }

    private func handle(_ event: OperationEvent) {
        switch event {
        case .log(let text): info(text)
        case .track where eventUse == .ignore, .flux where eventUse == .ignore: break
        case .track(let report):
            tracks[report.location] = report
            if eventUse == .merge {
                // Keeps the image in step with the map, also if stopped.
                lastRead?.update(with: report)
                image = lastRead?.image
            }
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
        undoStates = []
        redoStates = []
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
        guard let endpoint else { return fail(L("Bitte zuerst ein Gerät oder eine Flux-Datei auswählen."), title: L("Keine Quelle gewählt")) }
        let drive = drive
        // The disk in the drive need not be the one on show, so its flux must
        // not get mixed in. With nothing on show there is only this disk.
        let showsDisk = image != nil || !tracks.isEmpty
        if !showsDisk { flux = [:] }
        run(
            L("Erkenne Format von \(endpoint.label) …"), failure: L("Format nicht erkannt"),
            use: showsDisk ? .ignore : .show, then: then
        ) { monitor in
            let source = try Self.openSource(endpoint, drive: drive, monitor: monitor)
            defer { source.close() }
            return .detected(
                try FormatDetector.detect(from: source, driveDensity: drive.density, monitor: monitor))
        }
    }

    /// Reads the selected drive or flux file and decodes it.
    func readDisk() {
        guard let endpoint else { return fail(L("Bitte zuerst ein Gerät oder eine Flux-Datei auswählen."), title: L("Keine Quelle gewählt")) }
        let format = format
        let drive = archiveQuality ? drive.forArchive : drive
        var settings = DecoderSettings()
        settings.retries = retries
        reset(for: format)

        run(L("Lese \(format.name) von \(endpoint.label) …"), failure: L("Lesen fehlgeschlagen")) { [settings] monitor in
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

        run(
            L("Lese fehlerhafte Spuren von \(endpoint.label) nach …"), failure: L("Nachlesen fehlgeschlagen"),
            use: .merge
        ) { [settings] monitor in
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
                L("\(url.lastPathComponent) (\(size) Bytes) passt zu keinem bekannten Format. Erwartet wird ein rohes Sektorabbild, z. B. 901120 Bytes für eine Amiga-Diskette."),
                title: L("Format nicht erkannt"))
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
            fail(error.localizedDescription, title: L("Abbild nicht geöffnet"))
        }
    }

    /// Encodes a sector image and writes it to the selected drive, or to a
    /// flux file.
    func writeDisk(_ source: ImageSource, to destination: Endpoint) {
        let format = format
        let drive = drive
        let verify = verifyAfterWrite
        var settings = DecoderSettings()
        settings.retries = retries
        let staysOnShow =
            switch source {
            case .file(let url): url == openedImage && format.id == shownFormat.id
            case .memory: true
            }
        if staysOnShow {
            // The image stays on show, for another copy or a look at its
            // files; only the map makes room for what the write reports.
            tracks = [:]
            flux = [:]
        } else {
            reset(for: format)
        }

        run(
            L("Schreibe \(source.name) als \(format.name) nach \(destination.label) …"),
            failure: L("Schreiben fehlgeschlagen")
        ) { [settings] monitor in
            let image =
                switch source {
                case .file(let url): try ImageFiles.readComplete(url, format: format)
                case .memory(let image, _): image
                }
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
        run(L("Messe Umdrehungszeit …"), failure: L("Messen fehlgeschlagen")) { _ in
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
            return fail(L("Zum rohen Lesen bitte ein Greaseweazle auswählen."), title: L("Keine Quelle gewählt"))
        }
        // An archive wants whole revolutions, bracketed by index pulses.
        let drive = drive.forArchive
        let locations = (0...rawLastCylinder).flatMap { cylinder in
            [CylinderHead(cylinder, 0), CylinderHead(cylinder, 1)]
        }
        reset(for: format)

        run(
            L("Lese Flux roh von \(device.displayName) nach \(url.lastPathComponent) …"),
            failure: L("Lesen fehlgeschlagen")
        ) { [drive] monitor in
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
            let result = try Filesystems.export(entries, of: volume, to: directory)
            info(L("\(result.written) Dateien nach \(directory.lastPathComponent) kopiert."))
            if let reason = result.failureDescription { fail(reason, title: L("Nicht alle Dateien exportiert")) }
        } catch {
            fail(error.localizedDescription, title: L("Nicht alle Dateien exportiert"))
        }
    }

    // MARK: The map without seeing it

    /// The map in words, for VoiceOver: the track selected, then the whole.
    var mapDescription: String {
        guard !tracks.isEmpty else { return L("Leer") }
        var parts: [String] = []
        if let selection {
            var text = L("Spur \(selection.cylinder), Seite \(selection.head)")
            if let report = tracks[selection] {
                text += ": " + L("\(report.goodSectors) von \(report.sectors.count) gut")
            }
            parts.append(text)
        }
        let bad = tracks.values.filter { !$0.isGood }.count
        parts.append(bad == 0 ? L("Alle Spuren gut") : L("\(bad) Spuren mit Fehlern"))
        return parts.joined(separator: ". ")
    }

    /// Selects a neighbouring track, or the same one on the other side.
    func moveSelection(cylinders: Int, otherSide: Bool = false) {
        let layout = shownFormat.layout
        var location = selection ?? CylinderHead(0, 0)
        if selection != nil {
            location.cylinder = min(max(location.cylinder + cylinders, 0), layout.tracks - 1)
            if otherSide { location.head = (location.head + 1) % layout.sides }
        }
        selection = location
        selectedSector = nil
    }

    // MARK: Changing the files

    /// The volume on show, if its files can be changed: the filesystem must
    /// be one we can write and in order, and no sector may be in doubt.
    var editableVolume: (any EditableVolume)? {
        guard !isBusy, image != nil, !tracks.isEmpty, badSectors == 0 else { return nil }
        guard let volume = volume as? any EditableVolume, volume.changeObstacle == nil else { return nil }
        return volume
    }

    /// Why the files cannot be changed, for a tooltip; nil if they can.
    var editingObstacle: String? {
        guard let volume = volume as? any EditableVolume else { return L("Kein Dateisystem zum Ändern geöffnet") }
        if badSectors > 0 { return L("Mit fehlerhaften Sektoren wird nichts geändert") }
        return volume.changeObstacle
    }

    /// The name the image on show goes by when it is written.
    var imageName: String {
        let name = openedImage?.lastPathComponent ?? L("Abbild")
        return isModified ? L("\(name) (geändert)") : name
    }

    private func show(_ volume: any EditableVolume) {
        let layout = shownFormat.layout
        let image = ImageFiles.image(from: volume.bytes, layout: layout)
        self.volume = volume
        self.image = image
        tracks = [:]
        for report in ImageFiles.reports(of: image, layout: layout) { tracks[report.location] = report }
        // The flux that was read no longer says what the image says.
        flux = [:]
        lastRead = nil
    }

    /// Applies a change to the files. All of it or none: if any step fails,
    /// the volume stays as it was.
    private func edit(_ name: String, _ change: (any EditableVolume) throws -> any EditableVolume) -> Bool {
        guard let current = editableVolume else { return false }
        do {
            let changed = try change(current)
            undoStates.append(EditState(bytes: current.bytes, change: name))
            redoStates = []
            show(changed)
            return true
        } catch {
            fail(error.localizedDescription, title: L("Dateien nicht geändert"))
            return false
        }
    }

    /// Copies files and folders from the Mac into a directory of the volume;
    /// nil is its root.
    func addFiles(_ urls: [URL], to directory: FileEntry?) {
        var count = 0
        func add(_ url: URL, to path: String?, in volume: any EditableVolume) throws -> any EditableVolume {
            let target = try path.map { path in
                guard let entry = volume.entry(at: path) else {
                    throw FluxError(L("\(path) wurde auf dem Datenträger nicht gefunden"))
                }
                return entry
            }
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey])
            let modified = values.contentModificationDate ?? Date()
            let name = url.lastPathComponent
            guard values.isDirectory == true else {
                // Checked before reading: anything can be dropped here, also a
                // file of many gigabytes.
                guard values.fileSize ?? 0 <= volume.freeBytes else {
                    throw FluxError(L("Auf dem Datenträger ist nicht genug Platz"))
                }
                count += 1
                return try volume.addingFile(
                    named: name, data: [UInt8](try Data(contentsOf: url)), modified: modified, in: target)
            }
            var volume = try volume.addingDirectory(named: name, modified: modified, in: target)
            let inside = (path.map { $0 + "/" } ?? "") + name
            let children = try FileManager.default.contentsOfDirectory(
                at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                volume = try add(child, to: inside, in: volume)
            }
            return volume
        }
        let done = edit(L("Hinzufügen")) { volume in
            try urls.reduce(volume) { try add($1, to: directory?.path, in: $0) }
        }
        if done { info(L("\(count) Dateien hinzugefügt. Frei: \((editableVolume?.freeBytes ?? 0) / 1024) kB")) }
    }

    func addDirectory(named name: String, to directory: FileEntry?) {
        if edit(L("Neuer Ordner"), { try $0.addingDirectory(named: name, modified: Date(), in: directory) }) {
            // The name as it is on the disk; DOS has upper case only.
            let path = (directory.map { $0.path + "/" } ?? "") + name
            info(L("Ordner \(volume?.entry(at: path)?.name ?? name) angelegt."))
        }
    }

    func deleteFiles(_ entries: [FileEntry]) {
        guard !entries.isEmpty else { return }
        if edit(L("Löschen"), { volume in try entries.reduce(volume) { try $0.deleting($1) } }) {
            info(L("Gelöscht: \(entries.map(\.path).joined(separator: ", "))"))
        }
    }

    /// Takes back the last change to the files.
    func undoEdit() {
        guard canUndo, let state = undoStates.last, let now = show(state) else { return }
        undoStates.removeLast()
        redoStates.append(EditState(bytes: now, change: state.change))
        info(L("Rückgängig gemacht: \(state.change)"))
    }

    /// Makes the change that was undone last once more.
    func redoEdit() {
        guard canRedo, let state = redoStates.last, let now = show(state) else { return }
        redoStates.removeLast()
        undoStates.append(EditState(bytes: now, change: state.change))
        info(L("Wiederholt: \(state.change)"))
    }

    /// Goes to another state of the files; returns the image it replaced.
    private func show(_ state: EditState) -> [UInt8]? {
        guard let current = volume as? any EditableVolume,
            let volume = Filesystems.open(state.bytes) as? any EditableVolume
        else { return nil }
        show(volume)
        return current.bytes
    }

    func saveImage(to url: URL) {
        guard let image else { return }
        do {
            try ImageFiles.write(image, layout: shownFormat.layout, to: url)
            // What is on show now is this file, changes included.
            openedImage = url
            undoStates = []
            redoStates = []
            info(L("Abbild gesichert: \(url.lastPathComponent) (\(shownFormat.layout.totalBytes / 1024) kB)"))
        } catch {
            fail(error.localizedDescription, title: L("Abbild nicht gesichert"))
        }
    }

    /// Saves the flux captured during the last operation.
    func saveFlux(to url: URL) {
        // SCP holds whole revolutions; a quick read has none to give.
        if FluxFileType(url: url) == .scp, !flux.values.allSatisfy(\.isIndexAligned) {
            return fail(
                L("Dieser Flux wurde schnell gelesen und enthält keine ganzen Umdrehungen, wie SCP sie braucht. "
                    + "Bitte „Flux in Archivqualität lesen“ einschalten und erneut lesen, „Roh lesen“ verwenden "
                    + "oder als .flux sichern."),
                title: L("Flux nicht gesichert"))
        }
        let flux = flux
        let density = drive.density
        let rotationNs = shownFormat.nominalRotationNs
        run(L("Sichere Flux nach \(url.lastPathComponent) …"), failure: L("Flux nicht gesichert")) { monitor in
            let sink = try FluxFiles.openSink(url, density: density, rotationNs: rotationNs)
            for (index, (location, fluxmap)) in flux.sorted(by: { $0.key < $1.key }).enumerated() {
                if monitor.isCancelled() { throw CancellationError() }
                try sink.writeFlux(location, fluxmap)
                monitor.report(.progress(done: index + 1, total: flux.count))
            }
            try sink.close()
            return .done(L("Flux gesichert: \(url.lastPathComponent) (\(flux.count) Spuren)"))
        }
    }
}
