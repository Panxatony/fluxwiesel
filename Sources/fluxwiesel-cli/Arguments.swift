import FluxCore
import FluxHardware
import Foundation

/// Ends the program with a status after everything opened has been closed;
/// what there is to say has been printed already.
struct ExitStatus: Error {
    var code: Int32
}

/// The command line, taken apart and checked. Anything not understood is an
/// error: a mistyped option that was ignored could write to the wrong drive.
struct Arguments {
    var command = ""
    var values: [String: String] = [:]
    var flags: Set<String> = []

    static let aliases = [
        "-f": "format", "-s": "source", "-d": "dest", "-i": "input", "-o": "output", "-c": "cylinder",
        "-h": "head",
    ]
    static let flagNames: Set<String> = ["hd", "40", "help", "no-verify"]
    static let valueNames: Set<String> = [
        "format", "source", "dest", "input", "output", "copy-flux", "device", "drive", "revs", "retries", "passes",
        "cylinder", "head", "lang",
    ]
    static let commands: Set<String> = [
        "formats", "devices", "rpm", "detect", "read", "write", "rawread", "rawwrite", "ls", "inspect", "help",
    ]

    func validate() throws {
        guard Self.commands.contains(command) else {
            throw FluxError(L("Unbekanntes Kommando '\(command)'; siehe \"fluxwiesel-cli help\""))
        }
        for name in ["retries", "passes"] {
            if let text = values[name], Int(text).map({ $0 >= 0 }) != true { throw invalid(text, name) }
        }
        if let text = values["head"], text != "0", text != "1" { throw invalid(text, "head") }
        if let text = values["revs"], Double(text).map({ $0 > 0 && $0 <= 10 }) != true { throw invalid(text, "revs") }
        _ = try cylinders(default: 0...0)
        if let language = values["lang"], Language(rawValue: language.lowercased()) == nil {
            throw FluxError(L("Ungültige Sprache '\(language)'; erlaubt sind de und en"))
        }
        if let drive = values["drive"], DriveSettings.Selection(rawValue: drive.lowercased()) == nil {
            throw FluxError(L("Ungültiges Laufwerk '\(drive)'; erlaubt sind a, b, 0, 1 und 2"))
        }
    }

    private func invalid(_ value: String, _ option: String) -> FluxError {
        FluxError(L("Ungültiger Wert '\(value)' für --\(option)"))
    }

    init(_ args: [String]) throws {
        var rest = args[...]
        command = rest.popFirst() ?? "help"
        if command == "--help" { command = "help" }
        while let arg = rest.popFirst() {
            let name = Self.aliases[arg] ?? (arg.hasPrefix("--") ? String(arg.dropFirst(2)) : nil)
            guard let name else { throw FluxError(L("Unerwartetes Argument: \(arg)")) }
            if Self.flagNames.contains(name) {
                flags.insert(name)
            } else {
                guard Self.valueNames.contains(name) else { throw FluxError(L("Unbekannte Option: \(arg)")) }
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
        let parts = text.split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
        switch parts.count {
        case 1:
            if let only = parts[0] { return only...only }
        case 2:
            if let first = parts[0], let last = parts[1], first <= last { return first...last }
        default: break
        }
        throw FluxError(L("Ungültige Zylinderangabe '\(text)'"))
    }
}
