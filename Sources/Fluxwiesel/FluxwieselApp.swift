import AppKit
import FluxCore
import SwiftUI
import UniformTypeIdentifiers

@main
struct FluxwieselApp: App {
    @State private var model = AppModel()

    init() {
        // When started from the command line (swift run) there is no app
        // bundle, so ask for a Dock icon and a menu bar explicitly.
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate()
    }

    var body: some Scene {
        // Reading the language here makes menus and windows follow a change.
        let language = model.language
        WindowGroup("Fluxwiesel") {
            ContentView()
                .environment(model)
                .frame(minWidth: 980, minHeight: 640)
                .id(language)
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
                Button(L("Lesen")) { model.readDisk() }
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
                Button(L("Alle Dateien herauskopieren …")) { Panels.exportFiles(model, model.volume?.entries ?? []) }
                    .disabled(model.volume == nil || model.isBusy)
                Button(L("Flux sichern …")) { Panels.saveFlux(model) }
                    .disabled(!model.hasFlux || model.isBusy)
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
        if let url = save(L("Diskette roh als Flux sichern (.scp oder .flux)"), name: "disk.scp") {
            model.rawRead(to: url)
        }
    }

    /// Asks for a sector image or a flux file and shows it, without writing
    /// anything.
    static func openImage(_ model: AppModel) {
        if let url = open(L("Abbild oder Flux-Datei öffnen"), types: [.data]) { model.openImage(url) }
    }

    /// Writes the opened sector image to the selected drive, or asks for one
    /// if none is open. If a flux file is selected instead of a drive, asks
    /// where to put the flux.
    static func writeDisk(_ model: AppModel) {
        guard let imageURL = model.openedImage ?? open(L("Sektorabbild zum Schreiben wählen"), types: [.data]),
            let format = model.selectFormat(forImage: imageURL)
        else { return }
        if case .device(let info) = model.endpoint {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L("Diskette in \(info.displayName) überschreiben?")
            alert.informativeText =
                L("Alle Daten auf der eingelegten Diskette werden durch \(imageURL.lastPathComponent) ersetzt. Format: \(format.name).")
            if let warning = model.format.writeWarning(drive: model.drive.density) {
                alert.informativeText += L("\n\nAchtung: \(warning)")
            }
            alert.addButton(withTitle: L("Schreiben"))
            alert.addButton(withTitle: L("Abbrechen"))
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            model.writeDisk(imageURL: imageURL, to: .device(info))
        } else if let fluxURL = save(L("Flux-Datei als Ziel (.scp oder .flux)"), name: "disk.scp") {
            model.writeDisk(imageURL: imageURL, to: .file(fluxURL))
        }
    }
}
