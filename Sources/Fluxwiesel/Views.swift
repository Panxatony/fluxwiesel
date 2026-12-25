import Charts
import FluxCore
import FluxHardware
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            SettingsSidebar()
                .navigationSplitViewColumnWidth(min: 260, ideal: 290, max: 360)
        } detail: {
            DiskView()
                .navigationTitle(model.openedImage?.lastPathComponent ?? model.endpoint?.label ?? L("Fluxwiesel"))
                .navigationSubtitle(model.isBusy ? model.activity : summary)
        }
        .toolbar {
            // Reading: the things done most.
            ToolbarItemGroup {
                Button(L("Lesen"), systemImage: "arrow.down.circle.fill") { Panels.read(model) }
                    .disabled(model.isBusy || model.endpoint == nil)
                    .help(L("Diskette oder Flux-Datei lesen und dekodieren (⌘R)"))
                    .labelStyle(.titleAndIcon)
                Button(L("Nachlesen"), systemImage: "arrow.clockwise.circle.fill") { model.rereadBadTracks() }
                    .disabled(model.isBusy || !model.canReread)
                    .help(L("Nur die Spuren mit fehlerhaften Sektoren erneut lesen"))
                    .labelStyle(.titleAndIcon)
                Button(L("Roh lesen"), systemImage: "waveform.circle.fill") { Panels.rawRead(model) }
                    .disabled(model.isBusy || !model.isDeviceSelected)
                    .help(L("Flux der ganzen Diskette ohne Format und ohne Prüfung in eine Datei sichern"))
                    .labelStyle(.titleAndIcon)
            }
            ToolbarSpacer(.fixed)
            ToolbarItemGroup {
                Button(L("Öffnen"), systemImage: "folder.circle.fill") { Panels.openImage(model) }
                    .disabled(model.isBusy)
                    .help(L("Sektorabbild (.adf, .img, .st) oder Flux-Datei (.scp, .flux) öffnen und ansehen, ohne etwas zu schreiben (⌘O)"))
                    .labelStyle(.titleAndIcon)
                Button(L("Schreiben"), systemImage: "arrow.up.circle.fill") { Panels.writeDisk(model) }
                    .disabled(model.isBusy)
                    .help(
                        model.openedImage.map { L("\($0.lastPathComponent) auf Diskette oder in eine Flux-Datei schreiben") }
                            ?? L("Sektorabbild auf Diskette oder in eine Flux-Datei schreiben"))
                    .labelStyle(.titleAndIcon)
                Button(L("Abbild sichern"), systemImage: "square.and.arrow.down.fill") { Panels.saveImage(model) }
                    .disabled(model.image == nil || model.isBusy)
                    .help(L("Dekodiertes Sektorabbild sichern (⌘S)"))
                    .labelStyle(.titleAndIcon)
                Button(L("Flux sichern"), systemImage: "waveform.badge.plus") { Panels.saveFlux(model) }
                    .disabled(!model.hasFlux || model.isBusy)
                    .help(L("Den zuletzt gelesenen Flux als .scp oder .flux sichern"))
                    .labelStyle(.titleAndIcon)
            }
            ToolbarSpacer(.fixed)
            ToolbarItemGroup {
                if model.isBusy {
                    ProgressView(value: model.progress)
                        .frame(width: 120)
                }
                Button(L("Stopp"), systemImage: "stop.circle.fill") { model.stop() }
                    .disabled(!model.isBusy)
                    .tint(.red)
                    .help(L("Laufenden Vorgang abbrechen (⌘.)"))
                    .labelStyle(.titleAndIcon)
            }
        }
        .alert(
            model.errorTitle, isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
        ) {
            Button("OK") { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    /// Short, as the title bar has little room beside the buttons; the format
    /// is in the sidebar.
    private var summary: String {
        guard !model.tracks.isEmpty else { return model.format.summary }
        let total = model.tracks.values.reduce(0) { $0 + $1.sectors.count }
        return L("\(total - model.badSectors) von \(total) gut")
    }
}

// MARK: - Disk

/// Everything about the disk on show: map, track or files, log.
struct DiskView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            // The map is an overview, so it stays a strip; what is on
            // the disk gets the room.
            DiskMapView()
            Divider()
            VStack(spacing: 0) {
                Picker(L("Ansicht"), selection: $model.showsFiles) {
                    Text(L("Spur")).tag(false)
                    Text(L("Dateien")).tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .padding(.top, 10)
                if model.showsFiles { FilesView() } else { TrackDetailView() }
            }
            .frame(minHeight: 170, maxHeight: .infinity)
            Divider()
            LogPanel()
        }
    }
}

// MARK: - Sidebar

struct SettingsSidebar: View {
    @Environment(AppModel.self) private var model
    @AppStorage("showsAdvanced") private var showsAdvanced = false

    var body: some View {
        @Bindable var model = model
        Form {
            Section(L("Quelle / Ziel")) {
                Picker(L("Gerät"), selection: $model.endpoint) {
                    if model.endpoint == nil { Text(L("Keines")).tag(Endpoint?.none) }
                    ForEach(model.devices) { device in
                        Text(device.displayName).tag(Endpoint?.some(.device(device)))
                    }
                    if case .file(let url) = model.endpoint {
                        Text(url.lastPathComponent).tag(Endpoint?.some(.file(url)))
                    }
                }
                HStack {
                    Button(L("Flux-Datei …")) { Panels.chooseFluxFile(model) }
                        .help(L("Eine Flux-Aufnahme (.scp, .flux) statt eines Laufwerks als Quelle zum Lesen wählen"))
                    Spacer()
                    Button(L("Geräte suchen"), systemImage: "arrow.clockwise") { model.refreshDevices() }
                        .labelStyle(.iconOnly)
                        .help(L("Angeschlossene Greaseweazle-Geräte neu suchen"))
                }
                if let status = model.selectedFirmware {
                    if status.updateAvailable {
                        VStack(alignment: .leading, spacing: 4) {
                            Label(status.summary, systemImage: "arrow.down.circle.fill")
                                .foregroundStyle(.orange)
                            Link(L("Zur Firmware-Seite"), destination: status.releasePage ?? FirmwareCheck.releasesPage)
                        }
                        .font(.caption)
                    } else {
                        Text(status.summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if model.devices.isEmpty {
                    Text(L("Kein Greaseweazle angeschlossen."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section(L("Format")) {
                Picker(L("Format"), selection: $model.formatID) {
                    ForEach(DiskFormat.all) { format in
                        Text(format.name).tag(format.id)
                    }
                }
                Text(model.format.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button(L("Format erkennen")) { model.detectFormat() }
                    .disabled(model.endpoint == nil)
                    .help(L("Probiert alle bekannten Formate an den ersten Spuren aus und wählt das passende"))
            }

            // Most of what follows concerns the drive. Without one it stays
            // in place, greyed out, so that the sidebar doesn't jump about.
            let hasDrive = model.isDeviceSelected
            // A disabled toggle keeps its label and tint at full strength.
            let dimmed = hasDrive ? 1 : 0.45
            Section(L("Laufwerk")) {
                Picker(L("Laufwerk"), selection: $model.drive.selection) {
                    ForEach(DriveSettings.Selection.allCases) { selection in
                        Text(selection.label).tag(selection)
                    }
                }
                .help(L("Wie bei gw: A/B für ein PC-Kabel mit Dreher, 0–2 für ein gerades Shugart-Kabel"))
                .disabled(!hasDrive)
                Picker(L("Spuren"), selection: $model.drive.density) {
                    Text(L("80 Spuren")).tag(TrackDensity.eightyTrack)
                    Text(L("40 Spuren")).tag(TrackDensity.fortyTrack)
                }
                Toggle(L("High Density (HD)"), isOn: $model.drive.highDensity)
                    .disabled(!hasDrive)
                    .opacity(dimmed)
            }

            Group {
                Section(L("Lesen und Schreiben")) {
                    Toggle(L("Flux in Archivqualität lesen"), isOn: $model.archiveQuality)
                        .help(L("Liest zwei ganze Umdrehungen pro Spur, damit sich der Flux als SCP sichern lässt. Dauert etwa doppelt so lange."))
                    Toggle(L("Nach dem Schreiben verifizieren"), isOn: $model.verifyAfterWrite)
                        .help(L("Liest jede geschriebene Spur zurück und vergleicht sie mit dem Abbild"))
                }
                .opacity(dimmed)

                Section {
                    DisclosureGroup(L("Erweitert"), isExpanded: $showsAdvanced) {
                        Stepper(
                            L("Umdrehungen: \(model.drive.revolutions, specifier: "%.2f")"),
                            value: $model.drive.revolutions, in: 1.25...5, step: 0.25
                        )
                        .help(L("Wie viel pro Spur gelesen wird. 1,25 ist am schnellsten; mehr kann bei schlecht lesbaren Disketten helfen."))
                        Stepper(L("Wiederholungen: \(model.retries)"), value: $model.retries, in: 0...20)
                        Stepper(L("Nachlese-Durchgänge: \(model.rereadPasses)"), value: $model.rereadPasses, in: 1...20)
                        Stepper(
                            L("Roh lesen bis Zylinder: \(model.rawLastCylinder)"), value: $model.rawLastCylinder,
                            in: 34...83
                        )
                        .help(L("Die meisten Disketten enden bei 79 (oder 39); manche nutzen bis zu 83. Nicht jedes Laufwerk fährt so weit."))
                        Button(L("Umdrehungszeit messen")) { model.measureSpeed() }
                            .disabled(model.isBusy)
                    }
                }
            }
            .disabled(!hasDrive)
        }
        .formStyle(.grouped)
        .disabled(model.isBusy)
    }
}

// MARK: - Disk map

extension SectorStatus {
    var color: Color {
        switch self {
        case .ok: .green
        case .badChecksum: .red
        case .missing: .gray
        case .dataMissing: .orange
        case .conflict: .purple
        }
    }

    /// A sign for each kind of bad sector on the strip, for those who cannot
    /// tell the colours apart.
    func mark(in rect: CGRect) -> Path? {
        let r = rect.insetBy(dx: rect.width * 0.25, dy: rect.height * 0.25)
        var path = Path()
        switch self {
        case .ok: return nil
        case .badChecksum:  // cross
            path.move(to: CGPoint(x: r.minX, y: r.minY))
            path.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            path.move(to: CGPoint(x: r.maxX, y: r.minY))
            path.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        case .dataMissing:  // bar
            path.move(to: CGPoint(x: r.minX, y: r.midY))
            path.addLine(to: CGPoint(x: r.maxX, y: r.midY))
        case .conflict:  // two bars, two versions
            for x in [r.minX, r.maxX] {
                path.move(to: CGPoint(x: x, y: r.minY))
                path.addLine(to: CGPoint(x: x, y: r.maxY))
            }
        case .missing:  // ring
            path.addEllipse(in: r)
        }
        return path
    }

    /// The same on the disc, where a track is too narrow for signs.
    var dash: [CGFloat] {
        switch self {
        case .ok: []
        case .badChecksum: [4, 3]
        case .dataMissing: [1.5, 3]
        case .conflict: [9, 2, 2, 2]
        case .missing: [1, 6]
        }
    }
}

/// A sector's status as the map draws it, for the legend.
struct StatusSwatch: View {
    var status: SectorStatus
    var isRound: Bool

    var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            if isRound {
                for y in stride(from: 1.5, to: size.height, by: 3) {
                    var line = Path()
                    line.move(to: CGPoint(x: 0, y: y))
                    line.addLine(to: CGPoint(x: size.width, y: y))
                    context.stroke(line, with: .color(status.color), style: StrokeStyle(lineWidth: 2, dash: status.dash))
                }
            } else {
                context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(status.color))
                if let mark = status.mark(in: rect) { context.stroke(mark, with: .color(.white), lineWidth: 1.2) }
            }
        }
        .frame(width: isRound ? 20 : 11, height: 11)
    }
}

/// The sectors of the disk, coloured by how they read: either as a strip
/// (one column per cylinder, one row per sector, a band per side) or as the
/// two sides of the disk, cylinder 0 outermost as on the real thing.
struct DiskMapView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("roundDiskMap") private var isRound = false

    private let labelWidth = 34.0
    private let bandGap = 10.0
    /// Part of the radius taken by the hub, where a disk has no tracks.
    private let hub = 0.3

    var body: some View {
        let layout = model.shownFormat.layout
        VStack(alignment: .leading, spacing: 6) {
            Group {
                if isRound { discs(layout) } else { strip(layout) }
            }
            .focusable()
            .onMoveCommand { direction in
                switch direction {
                case .left: model.moveSelection(cylinders: -1)
                case .right: model.moveSelection(cylinders: 1)
                case .up, .down: model.moveSelection(cylinders: 0, otherSide: true)
                default: break
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("Spurkarte"))
            .accessibilityValue(model.mapDescription)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: model.moveSelection(cylinders: 1)
                case .decrement: model.moveSelection(cylinders: -1)
                @unknown default: break
                }
            }
            .accessibilityAction(named: L("Andere Seite")) { model.moveSelection(cylinders: 0, otherSide: true) }
            HStack(spacing: 14) {
                ForEach([SectorStatus.ok, .badChecksum, .dataMissing, .conflict, .missing], id: \.self) { status in
                    Label {
                        Text(status.label)
                    } icon: {
                        StatusSwatch(status: status, isRound: isRound)
                    }
                }
                Spacer()
                Text(isRound ? L("Zylinder 0 außen, \(layout.tracks - 1) innen") : L("Zylinder 0 – \(layout.tracks - 1) →"))
                Picker(L("Darstellung"), selection: $isRound) {
                    Image(systemName: "rectangle.split.3x1").tag(false)
                    Image(systemName: "circle.circle").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .controlSize(.small)
                .help(L("Spurkarte als Streifen oder als Diskette zeigen"))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(12)
        // The discs shrink in a small window; otherwise the log below would be
        // pushed out of it.
        .frame(minHeight: isRound ? 180 : 150, maxHeight: isRound ? 300 : 150)
    }

    private func color(_ location: CylinderHead, row: Int) -> Color {
        status(location, row: row)?.color ?? .gray.opacity(0.18)
    }

    private func status(_ location: CylinderHead, row: Int) -> SectorStatus? {
        model.tracks[location]?.sectors[row].status
    }

    private func strip(_ layout: DiskLayout) -> some View {
        GeometryReader { geometry in
            let rows = layout.sectorIDs.count
            let cellWidth = max((geometry.size.width - labelWidth) / Double(layout.tracks), 1)
            let bandHeight = (geometry.size.height - bandGap * Double(layout.sides - 1)) / Double(layout.sides)
            let cellHeight = max(bandHeight / Double(max(rows, 1)), 1)

            Canvas { context, _ in
                for head in 0..<layout.sides {
                    let top = Double(head) * (bandHeight + bandGap)
                    context.draw(
                        Text("S\(head)").font(.caption).foregroundStyle(.secondary),
                        at: CGPoint(x: labelWidth / 2, y: top + bandHeight / 2))
                    for cylinder in 0..<layout.tracks {
                        let location = CylinderHead(cylinder, head)
                        let x = labelWidth + Double(cylinder) * cellWidth
                        for row in 0..<rows {
                            let rect = CGRect(
                                x: x, y: top + Double(row) * cellHeight, width: cellWidth, height: cellHeight
                            ).insetBy(dx: 0.5, dy: 0.5)
                            context.fill(
                                Path(roundedRect: rect, cornerRadius: 1.5), with: .color(color(location, row: row)))
                            if let mark = status(location, row: row)?.mark(in: rect) {
                                context.stroke(mark, with: .color(.white), lineWidth: 1.2)
                            }
                        }
                        if model.selection == location {
                            let frame = CGRect(x: x, y: top, width: cellWidth, height: bandHeight)
                            context.stroke(Path(frame), with: .color(.primary), lineWidth: 2)
                        }
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(
                SpatialTapGesture().onEnded { tap in
                    let cylinder = Int((tap.location.x - labelWidth) / cellWidth)
                    let head = Int(tap.location.y / (bandHeight + bandGap))
                    guard (0..<layout.tracks).contains(cylinder), (0..<layout.sides).contains(head) else { return }
                    model.selection = CylinderHead(cylinder, head)
                    let row = Int((tap.location.y - Double(head) * (bandHeight + bandGap)) / cellHeight)
                    model.selectedSector = (0..<rows).contains(row) ? layout.sectorIDs[row] : nil
                })
        }
    }

    /// One disc per side, next to each other. Sectors run clockwise from the
    /// top; where they really lie relative to the index is not shown.
    private func discs(_ layout: DiskLayout) -> some View {
        GeometryReader { geometry in
            let rows = max(layout.sectorIDs.count, 1)
            let slot = geometry.size.width / Double(layout.sides)
            let radius = max(min(slot - 24, geometry.size.height) / 2, 10)
            let ring = radius * (1 - hub) / Double(layout.tracks)
            let sweep = 360.0 / Double(rows)
            let center = { (head: Int) in CGPoint(x: slot * (Double(head) + 0.5), y: geometry.size.height / 2) }

            Canvas { context, _ in
                for head in 0..<layout.sides {
                    let middle = center(head)
                    for cylinder in 0..<layout.tracks {
                        let location = CylinderHead(cylinder, head)
                        let r = radius - (Double(cylinder) + 0.5) * ring
                        for row in 0..<rows {
                            var arc = Path()
                            arc.addArc(
                                center: middle, radius: r,
                                startAngle: .degrees(Double(row) * sweep - 90 + 0.6),
                                endAngle: .degrees(Double(row + 1) * sweep - 90 - 0.6), clockwise: false)
                            context.stroke(
                                arc, with: .color(color(location, row: row)),
                                style: StrokeStyle(
                                    lineWidth: max(ring - 0.6, 0.5), dash: status(location, row: row)?.dash ?? []))
                        }
                        if model.selection == location {
                            for edge in [r - ring / 2, r + ring / 2] {
                                let box = CGRect(x: middle.x - edge, y: middle.y - edge, width: 2 * edge, height: 2 * edge)
                                context.stroke(Path(ellipseIn: box), with: .color(.primary), lineWidth: 1.5)
                            }
                        }
                    }
                    context.draw(Text("S\(head)").font(.caption).foregroundStyle(.secondary), at: middle)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                SpatialTapGesture().onEnded { tap in
                    let head = Int(tap.location.x / slot)
                    guard (0..<layout.sides).contains(head) else { return }
                    let middle = center(head)
                    let dx = tap.location.x - middle.x
                    let dy = tap.location.y - middle.y
                    let cylinder = Int((radius - (dx * dx + dy * dy).squareRoot()) / ring)
                    guard (0..<layout.tracks).contains(cylinder), dx * dx + dy * dy <= radius * radius else { return }
                    model.selection = CylinderHead(cylinder, head)
                    // Same sense as the arcs: clockwise on screen, from the top.
                    let angle = (atan2(dy, dx) * 180 / .pi + 90 + 360).truncatingRemainder(dividingBy: 360)
                    model.selectedSector = layout.sectorIDs[min(Int(angle / sweep), rows - 1)]
                })
        }
    }
}

// MARK: - Track details

struct TrackDetailView: View {
    @Environment(AppModel.self) private var model
    @State private var tab = Tab.flux

    enum Tab: String, CaseIterable {
        case flux
        case sectors

        var title: String {
            switch self {
            case .flux: "Flux"
            case .sectors: L("Sektoren")
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let location = model.selection, let report = model.tracks[location] {
                HStack {
                    VStack(alignment: .leading) {
                        Text(L("Spur \(location.cylinder), Seite \(location.head)")).font(.headline)
                        Text(describe(report)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker(L("Ansicht"), selection: $tab) {
                        ForEach(Tab.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                switch tab {
                case .flux: FluxHistogramView(fluxmap: model.flux[report.physical])
                case .sectors: SectorListView(report: report)
                }
            } else {
                ContentUnavailableView(
                    L("Keine Spur ausgewählt"), systemImage: "opticaldisc",
                    description: Text(L("Lies eine Diskette oder Flux-Datei und klicke in die Karte.")))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func describe(_ report: TrackReport) -> String {
        var parts = [L("\(report.goodSectors)/\(report.sectors.count) Sektoren in Ordnung")]
        if report.clockNs > 0 { parts.append(String(format: L("Takt %.2f µs"), report.clockNs / 1000)) }
        if report.fluxDurationNs > 0 { parts.append(String(format: L("%.0f ms Flux"), report.fluxDurationNs / 1e6)) }
        if report.attempts > 1 { parts.append(L("\(report.attempts) Leseversuche")) }
        if report.physical != report.location { parts.append(L("physisch \(report.physical.cylinder).\(report.physical.head)")) }
        return parts.joined(separator: " · ")
    }
}

/// Distribution of the intervals between flux transitions; clean disks show
/// two or three sharp peaks.
struct FluxHistogramView: View {
    var fluxmap: Fluxmap?

    private struct Bucket: Identifiable {
        var id: Int
        var microseconds: Double
        var count: Int
    }

    var body: some View {
        if let fluxmap, !fluxmap.isEmpty {
            let estimate = ClockEstimate(fluxmap)
            let buckets = estimate.buckets.enumerated()
                .filter { $0.element > 0 && $0.offset < 160 }
                .map { Bucket(id: $0.offset, microseconds: Double($0.offset) * Flux.nsPerTick / 1000, count: $0.element) }
            Chart(buckets) { bucket in
                BarMark(
                    x: .value(L("Intervall (µs)"), bucket.microseconds),
                    y: .value(L("Anzahl"), bucket.count),
                    width: .fixed(3))
            }
            .chartXAxisLabel(L("Abstand zwischen Flusswechseln (µs)"))
            .chartXScale(domain: 0...(buckets.last.map { $0.microseconds + 1 } ?? 12))
        } else {
            ContentUnavailableView(L("Kein Flux für diese Spur"), systemImage: "waveform")
        }
    }
}

struct SectorListView: View {
    @Environment(AppModel.self) private var model
    var report: TrackReport

    var body: some View {
        @Bindable var model = model
        HSplitView {
            List(report.sectors, id: \.id.sector, selection: $model.selectedSector) { sector in
                HStack {
                    Circle().fill(sector.status.color).frame(width: 8, height: 8)
                    Text(L("Sektor \(sector.id.sector)"))
                    Spacer()
                    Text(sector.status.label).foregroundStyle(.secondary)
                }
            }
            .frame(minWidth: 200, maxWidth: 260)

            ScrollView {
                if let sector = report.sectors.first(where: { $0.id.sector == model.selectedSector }),
                    !sector.data.isEmpty
                {
                    Text(hexDump(sector.data))
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(6)
                } else {
                    Text(L("Sektor auswählen, um den Inhalt zu sehen."))
                        .foregroundStyle(.secondary)
                        .padding()
                }
            }
            .frame(minWidth: 240)
        }
    }

    private func hexDump(_ data: [UInt8]) -> String {
        stride(from: 0, to: data.count, by: 16).map { offset in
            let row = data[offset..<min(offset + 16, data.count)]
            let hex = row.map { String(format: "%02x", $0) }.joined(separator: " ")
            let text = String(row.map { (0x20..<0x7f).contains($0) ? Character(UnicodeScalar($0)) : "." })
            return String(format: "%04x  ", offset) + hex.padding(toLength: 48, withPad: " ", startingAt: 0) + " " + text
        }.joined(separator: "\n")
    }
}

// MARK: - Log

/// The log as a strip along the bottom: its last line, and the whole of it
/// on demand.
struct LogPanel: View {
    @Environment(AppModel.self) private var model
    @AppStorage("showsLog") private var isExpanded = false

    var body: some View {
        VStack(spacing: 0) {
            Button {
                isExpanded.toggle()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .foregroundStyle(.secondary)
                        .frame(width: 12)
                    Text(L("Protokoll")).fontWeight(.medium)
                    if !isExpanded, let last = model.log.last {
                        Text(last.text)
                            .foregroundStyle(last.level == .error ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    Spacer()
                }
                .font(.callout)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("Protokoll ein- oder ausklappen"))
            if isExpanded {
                LogView()
                    .frame(minHeight: 100, maxHeight: 190)
            }
        }
    }
}

struct LogView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollViewReader { proxy in
            List(model.log) { entry in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(entry.date, format: .dateTime.hour().minute().second())
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                    Text(entry.text)
                        .foregroundStyle(entry.level == .error ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
                        .textSelection(.enabled)
                }
                .font(.callout)
                .id(entry.id)
            }
            // On appearing as well as with every new entry. The list has to lay
            // out the new row first, or it stops short of it.
            .task(id: model.log.count) {
                try? await Task.sleep(for: .milliseconds(50))
                if let last = model.log.last { proxy.scrollTo(last.id, anchor: .bottom) }
            }
            .overlay {
                if model.log.isEmpty {
                    ContentUnavailableView(L("Noch keine Meldungen"), systemImage: "text.alignleft")
                }
            }
        }
    }
}

// MARK: - Files

/// The directory tree of the disk, with export and, where the filesystem
/// can be written, adding and deleting.
struct FilesView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: Set<String> = []
    @State private var asksForFolderName = false
    @State private var folderName = ""

    private static let dates: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter
    }()

    var body: some View {
        if let volume = model.volume {
            let editable = model.editableVolume
            let target = targetDirectory(in: volume)
            let obstacle = model.editingObstacle
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    VStack(alignment: .leading) {
                        Text(volume.name.isEmpty ? L("Ohne Namen") : volume.name).font(.headline)
                        Text(caption(volume, editable))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    ControlGroup {
                        Button(L("Dateien hinzufügen"), systemImage: "plus") { Panels.addFiles(model, to: target) }
                            .help(obstacle ?? L("Dateien und Ordner vom Mac nach \(target?.path ?? L("Hauptverzeichnis")) kopieren"))
                        Button(L("Neuer Ordner"), systemImage: "folder.badge.plus") {
                            folderName = ""
                            asksForFolderName = true
                        }
                        .help(obstacle ?? L("Ordner in \(target?.path ?? L("Hauptverzeichnis")) anlegen"))
                        Button(L("Löschen"), systemImage: "trash") { deleteSelection(in: volume) }
                            .disabled(selection.isEmpty)
                            .help(obstacle ?? L("Auswahl vom Datenträger löschen (⌫)"))
                    }
                    .disabled(editable == nil)
                    .fixedSize()
                    Button(L("Widerrufen"), systemImage: "arrow.uturn.backward") { model.undoEdit() }
                        .labelStyle(.iconOnly)
                        .disabled(!model.canUndo)
                        .help(L("Letzte Änderung an den Dateien widerrufen (⌘Z)"))
                    Button(L("Auswahl exportieren …")) { Panels.exportFiles(model, selected(in: volume.entries)) }
                        .disabled(selection.isEmpty)
                    Button(L("Alle exportieren …")) { Panels.exportFiles(model, volume.entries) }
                        .disabled(volume.entries.isEmpty)
                }
                List(volume.entries, children: \.children, selection: $selection) { entry in
                    HStack {
                        Label(entry.name, systemImage: entry.isDirectory ? "folder" : "doc")
                        Spacer()
                        if !entry.isDirectory {
                            Text(entry.size.formatted(.byteCount(style: .file)))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Text(entry.modified.map(Self.dates.string(from:)) ?? "")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .frame(width: 120, alignment: .trailing)
                    }
                }
                .listStyle(.inset)
                .onDeleteCommand { if editable != nil { deleteSelection(in: volume) } }
                .dropDestination(for: URL.self) { urls, _ in
                    guard editable != nil, !urls.isEmpty else { return false }
                    model.addFiles(urls, to: target)
                    return true
                }
            }
            .padding(12)
            .alert(L("Neuer Ordner"), isPresented: $asksForFolderName) {
                TextField(L("Name"), text: $folderName)
                Button(L("Anlegen")) { model.addDirectory(named: folderName, to: target) }
                Button(L("Abbrechen"), role: .cancel) {}
            } message: {
                Text(L("Der Ordner entsteht in \(target?.path ?? L("Hauptverzeichnis"))."))
            }
        } else {
            ContentUnavailableView(
                L("Kein Dateisystem"),
                systemImage: "questionmark.folder",
                description: Text(
                    model.image == nil
                        ? L("Nach dem Lesen einer Diskette erscheinen hier ihre Dateien.")
                        : L("Auf dieser Diskette wurde kein AmigaDOS- oder FAT12-Dateisystem gefunden.")))
        }
    }

    private func caption(_ volume: any DiskVolume, _ editable: (any EditableVolume)?) -> String {
        var text = L("\(volume.kind) · \(volume.allFiles.count) Dateien")
        if let editable { text += L(" · \(editable.freeBytes / 1024) kB frei") }
        if model.isModified { text += L(" · geändert, nicht gesichert") }
        return text
    }

    /// Where new files go: the one directory selected, else the root.
    private func targetDirectory(in volume: any DiskVolume) -> FileEntry? {
        guard selection.count == 1, let path = selection.first, let entry = volume.entry(at: path),
            entry.isDirectory
        else { return nil }
        return entry
    }

    private func deleteSelection(in volume: any DiskVolume) {
        model.deleteFiles(selected(in: volume.entries))
        selection = []
    }

    /// The selected entries, without those already covered by a selected
    /// directory above them.
    private func selected(in entries: [FileEntry]) -> [FileEntry] {
        entries.flatMap { entry in
            selection.contains(entry.id) ? [entry] : selected(in: entry.children ?? [])
        }
    }
}

// MARK: - Settings

/// The settings window (⌘,).
struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Picker(L("Sprache"), selection: $model.chosenLanguage) {
                Text(L("Systemsprache (\(Language.system.displayName))")).tag(Language?.none)
                Divider()
                ForEach(Language.allCases) { language in
                    Text(language.displayName).tag(Language?.some(language))
                }
            }
            .pickerStyle(.menu)
            Text(L("Gilt für Oberfläche, Meldungen und Protokoll. Was schon im Protokoll steht, bleibt in seiner Sprache."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }
}
