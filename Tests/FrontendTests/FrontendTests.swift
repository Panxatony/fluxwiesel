import AppKit
import FluxHardware
import Foundation
import SwiftUI
import Testing

@testable import FluxCore
@testable import Fluxwiesel
@testable import fluxwiesel_cli

// MARK: - Command line

@Test(arguments: [
    ["write", "--drvie", "b"], ["wirte"], ["read", "--retries", "many"], ["read", "--passes", "-1"],
    ["rawread", "--head", "2"], ["rpm", "--revs", "0"], ["rawwrite", "-c", "1-x"], ["rawwrite", "-c", "9-3"],
    ["rpm", "--drive", "c"], ["read", "-o"], ["read", "disk.img"],
])
func mistypedArgumentsAreRefused(arguments: [String]) {
    #expect(throws: FluxError.self) { try Arguments(arguments).validate() }
}

@Test func validArgumentsAreUnderstood() throws {
    let args = try Arguments(["rawwrite", "-s", "disk.scp", "--drive", "B", "-c", "3-7", "--revs", "2.5", "--40"])
    try args.validate()
    #expect(args.driveSettings.selection == .b)
    #expect(args.driveSettings.revolutions == 2.5)
    #expect(args.driveSettings.density == .fortyTrack)
    #expect(try args.cylinders(default: 0...79) == 3...7)
    for help in [[], ["--help"], ["help"], ["read", "--help"]] { try Arguments(help).validate() }
}

// MARK: - App model

private let format = DiskFormat.named("ibm.720_135")!

private func sector(_ location: CylinderHead, _ id: Int, _ status: SectorStatus = .ok) -> Sector {
    Sector(
        id: SectorID(location.cylinder, location.head, id), status: status,
        data: [UInt8](repeating: UInt8(id), count: status == .ok ? 512 : 0))
}

private func report(_ location: CylinderHead, _ status: SectorStatus) -> TrackReport {
    var image = DiskImage()
    for id in format.layout.sectorIDs { image.put(sector(location, id)) }
    var report = ImageFiles.reports(of: image, layout: format.layout).first { $0.location == location }!
    report.sectors = format.layout.sectorIDs.map { sector(location, $0, status) }
    return report
}

@MainActor
private func finish(_ model: AppModel) async throws {
    while model.isBusy { try await Task.sleep(for: .milliseconds(5)) }
}

/// A model showing a disk of which only track 1.0 could not be read.
@MainActor
private func modelWithBadTrack() async throws -> AppModel {
    let model = AppModel(findsDevices: false)
    model.shownFormat = format
    var result = ReadResult()
    for location in format.layout.logicalLocations {
        result.update(with: report(location, location == CylinderHead(1, 0) ? .missing : .ok))
    }
    model.run("read", failure: "") { [result] monitor in
        result.tracks.forEach { monitor.report(.track($0)) }
        return .read(result)
    }
    try await finish(model)
    return model
}

@Test @MainActor func stoppedRereadKeepsWhatItRecovered() async throws {
    let model = try await modelWithBadTrack()
    #expect(model.badSectors == 9)
    #expect(model.badImageSectors == 9)
    model.run("reread", failure: "", use: .merge) { monitor in
        monitor.report(.track(report(CylinderHead(1, 0), .ok)))
        throw CancellationError()
    }
    try await finish(model)
    #expect(model.badSectors == 0)
    // What the map shows as good must be in the image that gets saved.
    #expect(model.badImageSectors == 0)
    #expect(model.image?[1, 0, 1]?.data.first == 1)
}

@Test @MainActor func detectingAnotherDiskLeavesTheOneOnShow() async throws {
    let model = try await modelWithBadTrack()
    let before = model.tracks.count
    model.run("detect", failure: "", use: .ignore) { monitor in
        monitor.report(.flux(CylinderHead(0, 0), Fluxmap(bytes: [0x90])))
        monitor.report(.track(report(CylinderHead(0, 0), .missing)))
        return .done("done")
    }
    try await finish(model)
    #expect(model.flux.isEmpty)
    #expect(model.tracks.count == before)
    #expect(model.badSectors == 9)
}

@Test @MainActor func fluxIsSavedAsAnOperation() async throws {
    let model = AppModel(findsDevices: false)
    model.flux[CylinderHead(0, 0)] = Fluxmap(bytes: [UInt8](repeating: 0x90, count: 1000))
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).flux")
    defer { try? FileManager.default.removeItem(at: url) }
    model.saveFlux(to: url)
    #expect(model.isBusy)
    try await finish(model)
    #expect(model.errorMessage == nil)
    #expect(try FluxFiles.openSource(url).availableTracks == [CylinderHead(0, 0)])
}

// MARK: - Language

@Test @MainActor func languageFollowsTheSystemUnlessChosen() throws {
    let name = "fluxwiesel-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    let before = L10n.language
    defer {
        defaults.removePersistentDomain(forName: name)
        L10n.language = before
    }
    let model = AppModel(findsDevices: false, defaults: defaults)
    #expect(model.chosenLanguage == nil)
    #expect(model.language == .system)

    for language in Language.allCases {
        model.chosenLanguage = language
        #expect(L10n.language == language)
        // The choice outlives the app.
        #expect(AppModel(findsDevices: false, defaults: defaults).chosenLanguage == language)
    }
    model.chosenLanguage = nil
    #expect(L10n.language == .system)
    #expect(defaults.string(forKey: "language") == nil)
}

// MARK: - Layout

@Test(arguments: [false, true]) @MainActor
func everythingFitsTheSmallestWindow(round: Bool) async throws {
    let name = "fluxwiesel-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    defaults.set(round, forKey: "roundDiskMap")
    defaults.set(true, forKey: "showsLog")
    let model = try await modelWithBadTrack()
    let view = DiskView().environment(model).defaultAppStorage(defaults)

    // 640 points less the title bar; more would cut off the end of the log.
    let room = CGSize(width: 740, height: 580)
    #expect(NSHostingController(rootView: view).sizeThatFits(in: room).height <= room.height)
}

// MARK: - Apple's Human Interface Guidelines

@Test @MainActor func alertsAreSafeToAnswerByKey() {
    let model = AppModel(findsDevices: false)
    // Return saves; Escape cancels; losing the changes takes a click.
    let unsaved = Panels.unsavedAlert(model).buttons
    #expect(unsaved.map(\.keyEquivalent) == ["\r", "\u{1b}", ""])
    #expect(unsaved.map(\.hasDestructiveAction) == [false, false, true])
    // Breaking off an operation is no default at all.
    #expect(Panels.interruptAlert(model).buttons.map(\.keyEquivalent) == ["", "\u{1b}"])
}

@Test @MainActor func changesAreUndoneAndRedone() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).img")
    defer { try? FileManager.default.removeItem(at: url) }
    // An empty FAT12 disk of 720 kB.
    var disk = [UInt8](repeating: 0, count: 737_280)
    disk.replaceSubrange(
        0..<28, with: [0xeb, 0x3c, 0x90] + Array("MSDOS5.0".utf8)
            + [0, 2, 2, 1, 0, 2, 0x70, 0, 0xa0, 5, 0xf9, 3, 0, 9, 0, 2, 0])
    disk.replaceSubrange(510..<512, with: [0x55, 0xaa])
    for fat in [512, 512 * 4] { disk.replaceSubrange(fat..<(fat + 3), with: [0xf9, 0xff, 0xff]) }
    try Data(disk).write(to: url)

    let model = AppModel(findsDevices: false)
    model.openImage(url)
    let names = { model.volume?.entries.map(\.name) ?? [] }
    model.addDirectory(named: "one", to: nil)
    model.addDirectory(named: "two", to: nil)
    #expect(names() == ["ONE", "TWO"])
    model.undoEdit()
    model.undoEdit()
    #expect(names().isEmpty)
    #expect(!model.isModified && !model.canUndo && model.canRedo)
    model.redoEdit()
    #expect(names() == ["ONE"])
    #expect(model.isModified)
    model.redoEdit()
    #expect(names() == ["ONE", "TWO"])
    // A new change leaves nothing to redo.
    model.undoEdit()
    model.addDirectory(named: "three", to: nil)
    #expect(names() == ["ONE", "THREE"])
    #expect(!model.canRedo)
}

@Test @MainActor func amigaDisksAreChangedToo() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).adf")
    defer { try? FileManager.default.removeItem(at: url) }
    // An empty OFS disk: root block 880, bitmap in 881 with all else free.
    var words = [UInt32](repeating: 0, count: 1760 * 128)
    words[0] = 0x444f_5300
    let root = 880 * 128
    let bitmap = 881 * 128
    for (index, value) in [(0, 2), (3, 72), (78, .max), (79, 881), (127, 1)] as [(Int, UInt32)] { words[root + index] = value }
    for block in 2..<1760 where block != 880 && block != 881 { words[bitmap + 1 + (block - 2) / 32] |= 1 << ((block - 2) % 32) }
    words[root + 5] = 0 &- words[root..<(root + 128)].reduce(0, &+)
    words[bitmap] = 0 &- words[bitmap..<(bitmap + 128)].reduce(0, &+)
    func write() throws { try Data(words.flatMap { word in (0..<4).map { UInt8(word >> (24 - 8 * $0) & 0xff) } }).write(to: url) }
    try write()

    let model = AppModel(findsDevices: false)
    model.openImage(url)
    #expect(model.editingObstacle == nil)
    model.addDirectory(named: "Tools", to: nil)
    // Unlike DOS, the Amiga keeps lower case.
    #expect(model.volume?.entries.map(\.name) == ["Tools"])
    #expect(model.isModified)
    model.undoEdit()
    #expect(model.volume?.entries.isEmpty == true)

    // With a wrong bitmap nothing is offered, and the reason is given.
    words[bitmap] += 1
    try write()
    model.openImage(url)
    #expect(model.volume != nil && model.editableVolume == nil)
    #expect(model.editingObstacle != nil)
}

@Test @MainActor func failuresSayWhatDidNotWork() async throws {
    let model = AppModel(findsDevices: false)
    model.run("write", failure: "Writing Failed") { _ in throw FluxError("No index") }
    try await finish(model)
    #expect(model.errorTitle == "Writing Failed")
    #expect(model.errorMessage == "No index")
}

@Test @MainActor func mapCanBeReadAndMovedWithoutSeeingIt() async throws {
    let model = try await modelWithBadTrack()
    model.selection = CylinderHead(0, 0)
    model.moveSelection(cylinders: -1)
    #expect(model.selection == CylinderHead(0, 0))
    model.moveSelection(cylinders: 1)
    #expect(model.selection == CylinderHead(1, 0))
    L10n.with(.english) {
        #expect(model.mapDescription == "Track 1, side 0: 0 of 9 good. 1 tracks with errors")
    }
    model.moveSelection(cylinders: 0, otherSide: true)
    #expect(model.selection == CylinderHead(1, 1))
}

@Test func badSectorsDifferInMoreThanColour() {
    let bad: [SectorStatus] = [.badChecksum, .dataMissing, .conflict, .missing]
    let cell = CGRect(x: 0, y: 0, width: 10, height: 10)
    #expect(Set(bad.compactMap { $0.mark(in: cell)?.description }).count == bad.count)
    #expect(Set(bad.map(\.dash)).count == bad.count)
    #expect(SectorStatus.ok.mark(in: cell) == nil && SectorStatus.ok.dash.isEmpty)
}
