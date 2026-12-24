import AppKit
import FluxCore
import SwiftUI
import UniformTypeIdentifiers

@main
struct FluxwieselApp: App {
    @State private var model = AppModel()
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    init() {
        // When started from the command line (swift run) there is no app
        // bundle, so ask for a Dock icon and a menu bar explicitly.
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate()
    }

    private func connectDelegate() { AppDelegate.model = model }

    var body: some Scene {
        // Reading the language here makes menus and windows follow a change.
        let language = model.language
        WindowGroup("Fluxwiesel") {
            ContentView()
                .environment(model)
                .frame(minWidth: 980, minHeight: 640)
                .id(language)
                .onAppear { connectDelegate() }
        }
        Settings {
            SettingsView()
                .environment(model)
                .id(language)
        }
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu(L("Diskette")) {
                Button(L("Format erkennen")) { model.detectFormat() }
                    .keyboardShortcut("e")
                    .disabled(model.isBusy || model.endpoint == nil)
                Button(L("Lesen")) { Panels.read(model) }
                    .keyboardShortcut("r")
                    .disabled(model.isBusy || model.endpoint == nil)
                Button(L("Roh lesen und als Flux sichern …")) { Panels.rawRead(model) }
                    .keyboardShortcut("r", modifiers: [.command, .option])
                    .disabled(model.isBusy || !model.isDeviceSelected)
                Button(L("Fehlerhafte Spuren nachlesen")) { model.rereadBadTracks() }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(model.isBusy || !model.canReread)
                Button(L("Abbild öffnen …")) { Panels.openImage(model) }
                    .keyboardShortcut("o")
                    .disabled(model.isBusy)
                Button(L("Abbild schreiben …")) { Panels.writeDisk(model) }
                    .keyboardShortcut("w", modifiers: [.command, .shift])
                    .disabled(model.isBusy)
                Button(L("Stopp")) { model.stop() }
                    .keyboardShortcut(".")
                    .disabled(!model.isBusy)
                Divider()
                Button(L("Abbild sichern …")) { Panels.saveImage(model) }
                    .keyboardShortcut("s")
                    .disabled(model.image == nil || model.isBusy)
                Button(L("Alle Dateien exportieren …")) { Panels.exportFiles(model, model.volume?.entries ?? []) }
                    .disabled(model.volume == nil || model.isBusy)
                Button(L("Flux sichern …")) { Panels.saveFlux(model) }
                    .disabled(!model.hasFlux || model.isBusy)
                Divider()
                Button(L("Dateien hinzufügen …")) { Panels.addFiles(model, to: nil) }
                    .disabled(model.editableVolume == nil)
                Button(L("Letzte Änderung widerrufen")) { model.undoEdit() }
                    .disabled(!model.isModified || model.isBusy)
                Divider()
                Button(L("Umdrehungszeit messen")) { model.measureSpeed() }
                    .disabled(model.isBusy || !model.isDeviceSelected)
                Button(L("Geräte neu suchen")) { model.refreshDevices() }
            }
        }
    }
}

/// Open and save panels.
@MainActor
enum Panels {
    static let fluxTypes = ["scp", "flux", "raw"].compactMap { UTType(filenameExtension: $0) }

    static func open(_ title: String, types: [UTType]) -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.allowedContentTypes = types
        panel.allowsOtherFileTypes = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func save(_ title: String, name: String) -> URL? {
        let panel = NSSavePanel()
        panel.title = title
        panel.nameFieldStringValue = name
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func chooseFluxFile(_ model: AppModel) {
        if let url = open(L("Flux-Datei öffnen"), types: fluxTypes) { model.endpoint = .file(url) }
    }

    static func saveImage(_ model: AppModel) {
        guard mayUseDamagedImage(model) else { return }
        if let url = save(L("Abbild sichern"), name: L("disk.\(model.shownFormat.imageExtension)")) {
            model.saveImage(to: url)
        }
    }

    static func saveFlux(_ model: AppModel) {
        if let url = save(L("Flux sichern (.scp oder .flux)"), name: "disk.scp") { model.saveFlux(to: url) }
    }

    /// Asks for a folder and copies the given files of the disk into it.
    static func exportFiles(_ model: AppModel, _ entries: [FileEntry]) {
        let panel = NSOpenPanel()
        panel.title = L("Zielordner für die Dateien wählen")
        panel.prompt = L("Hierhin kopieren")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url { model.exportFiles(entries, to: url) }
    }

    static func rawRead(_ model: AppModel) {
        guard mayDiscardChanges(model) else { return }
        if let url = save(L("Diskette roh als Flux sichern (.scp oder .flux)"), name: "disk.scp") {
            model.rawRead(to: url)
        }
    }

    /// Asks for a sector image or a flux file and shows it, without writing
    /// anything.
    static func openImage(_ model: AppModel) {
        guard mayDiscardChanges(model) else { return }
        if let url = open(L("Abbild oder Flux-Datei öffnen"), types: [.data]) { model.openImage(url) }
    }

    /// Asks before something replaces an image whose changes are unsaved.
    static func mayDiscardChanges(_ model: AppModel) -> Bool {
        guard model.isModified else { return true }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("Änderungen an \(model.openedImage?.lastPathComponent ?? L("Abbild")) verwerfen?")
        alert.informativeText = L("Die Änderungen an den Dateien sind noch nicht als Abbild gesichert.")
        alert.addButton(withTitle: L("Verwerfen"))
        alert.addButton(withTitle: L("Abbrechen"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Asks before an image with holes is passed off as a whole one.
    static func mayUseDamagedImage(_ model: AppModel) -> Bool {
        let bad = model.badImageSectors
        guard bad > 0 else { return true }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("Abbild mit \(bad) fehlerhaften Sektoren sichern?")
        alert.informativeText =
            L("Fehlende Sektoren werden mit Nullen gefüllt, beschädigte so gesichert, wie sie gelesen wurden. Der Datei sieht man das später nicht an.")
        alert.addButton(withTitle: L("Trotzdem sichern"))
        alert.addButton(withTitle: L("Abbrechen"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Asks before quitting in the middle of an operation.
    static func mayInterrupt(_ model: AppModel) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("Laufenden Vorgang abbrechen und beenden?")
        alert.informativeText =
            L("\(model.activity)\n\nWird gerade geschrieben, bleibt die Diskette oder Datei unvollständig.")
        alert.addButton(withTitle: L("Weiterarbeiten"))
        alert.addButton(withTitle: L("Abbrechen und beenden"))
        return alert.runModal() == .alertSecondButtonReturn
    }

    static func read(_ model: AppModel) {
        if mayDiscardChanges(model) { model.readDisk() }
    }

    /// Asks for files and folders to copy into the volume.
    static func addFiles(_ model: AppModel, to directory: FileEntry?) {
        let panel = NSOpenPanel()
        panel.title = L("Dateien und Ordner hinzufügen")
        panel.prompt = L("Hinzufügen")
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { model.addFiles(panel.urls, to: directory) }
    }

    /// Writes a sector image to the selected drive: the one on show if it
    /// was opened from a file or changed, else one asked for. If a flux file
    /// is selected instead of a drive, asks where to put the flux.
    static func writeDisk(_ model: AppModel) {
        let source: ImageSource
        let format: DiskFormat
        if model.isModified, let image = model.image {
            // The file on disk no longer says what is on show.
            source = .memory(image, name: model.imageName)
            format = model.shownFormat
            model.formatID = format.id
        } else {
            guard let imageURL = model.openedImage ?? open(L("Sektorabbild zum Schreiben wählen"), types: [.data]),
                let guess = model.selectFormat(forImage: imageURL)
            else { return }
            guard imageURL == model.openedImage || mayDiscardChanges(model) else { return }
            source = .file(imageURL)
            format = guess
        }
        if case .device(let info) = model.endpoint {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L("Diskette in \(info.displayName) überschreiben?")
            alert.informativeText =
                L("Alle Daten auf der eingelegten Diskette werden durch \(source.name) ersetzt. Format: \(format.name).")
            if let warning = model.format.writeWarning(drive: model.drive.density) {
                alert.informativeText += L("\n\nAchtung: \(warning)")
            }
            alert.addButton(withTitle: L("Schreiben"))
            alert.addButton(withTitle: L("Abbrechen"))
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            model.writeDisk(source, to: .device(info))
        } else if let fluxURL = save(L("Flux-Datei als Ziel (.scp oder .flux)"), name: "disk.scp") {
            model.writeDisk(source, to: .file(fluxURL))
        }
    }
}

/// Asks before quitting with unsaved changes to an image.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static weak var model: AppModel?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model = Self.model else { return .terminateNow }
        guard Panels.mayDiscardChanges(model) else { return .terminateCancel }
        guard model.isBusy else { return .terminateNow }
        guard Panels.mayInterrupt(model) else { return .terminateCancel }
        // Let the track in progress finish and the drive be switched off.
        model.stop()
        Task {
            while model.isBusy { try? await Task.sleep(for: .milliseconds(50)) }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
