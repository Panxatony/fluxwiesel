# Fluxwiesel – notes for coding agents

Fluxwiesel is a native macOS app and command line tool that reads and writes floppy disks at
flux level through a Greaseweazle. It is a partial Swift port of the FluxEngine client.
Read `README.md` for what it does and where each part comes from.

## Build, test, run

```sh
swift build                   # debug build of everything
swift test                    # all tests; takes about two minutes
swift build -c release        # release build; fluxwiesel-cli ends up in .build/release/
./Scripts/make-app.sh         # release build wrapped as build/Fluxwiesel.app
swift Scripts/make-icon.swift Resources/AppIcon.png   # redraw the icon
```

- Swift tools 6.2, Swift 6 language mode, macOS 27. No external dependencies; keep it that way
  unless asked.
- After redrawing the icon, `Resources/AppIcon.icns` must be regenerated (`sips` + `iconutil`).
- There is no linter or formatter config. Match the surrounding code: 4 spaces, lines up to
  about 120 columns.

## Layout

| Path | Contents |
|:--|:--|
| `Sources/FluxCore` | Pure logic, no hardware, no UI: flux model and PLL (`Fluxmap`, `Codec`), codecs (`IBM`, `Amiga`), formats (`Model`), flux files (`FluxFiles`), operations (`Operations`), format detection (`FormatDetector`), filesystems (`Filesystems`), translation (`Localization`, `English`) |
| `Sources/FluxHardware` | Greaseweazle serial protocol (`Greaseweazle`), serial port and device discovery (`SerialPort`), firmware check (`Firmware`), `HardwareFlux` (device as `FluxSource`/`FluxSink`) |
| `Sources/fluxwiesel-cli` | Command line tool: `Arguments` (parsing and checking), `main.swift` (commands) |
| `Sources/Fluxwiesel` | SwiftUI app: `AppModel` (`@Observable @MainActor`), `Views`, `FluxwieselApp` (menus, panels) |
| `Tests/FluxCoreTests` | Swift Testing tests for both libraries |
| `Tests/FrontendTests` | Tests for `AppModel` and the command line arguments |

## Conventions

- **Language:** the software speaks German and English. Every user-visible text (UI strings,
  error messages, log lines, `fluxwiesel-cli` output) is written in German in the source, wrapped in
  `L("…")`, and has its English counterpart in `Sources/FluxCore/English.swift`. The key is the
  German text with `%@` for each interpolated value. A new or changed text needs its table
  entry in the same change; a missing one silently falls back to German. Texts held in static
  tables must be computed properties, or they freeze in the language of first use. Code,
  identifiers, comments and the documentation (`README.md`, `NOTICE.md`) are English.
- **Comments** say why, not what, and name the source when code follows an outside
  specification or project.
- **Blocking work** (anything touching the serial port or a whole disk) never runs on the main
  actor. In the app it goes through `AppModel.run`, which runs the closure in a detached task
  and feeds `OperationEvent`s back through an `AsyncStream`.
- **Core stays pure:** `FluxCore` must not import IOKit, AppKit or SwiftUI. Hardware is reached
  only through the `FluxSource` and `FluxSink` protocols, which is also how tests fake a drive.
- **New formats** go into `DiskFormat.all` in `Model.swift`; the round-trip and detection tests
  are parameterised over that list and pick them up automatically.
- **Tests:** every behaviour change comes with a test. Hardware behaviour is tested with
  in-memory fakes (`MemoryFlux`, `FlakyDrive`, `StubbornDrive` in the test file).

## Things that are easy to get wrong

- **Flux units:** a `Fluxmap` is in 12 MHz ticks (83.33 ns), one byte per event: low 6 bits are
  the interval, `0x80` a pulse, `0x40` an index mark. The Greaseweazle samples at its own
  frequency, which it reports (72 MHz on an F4); SCP files use 25 ns. Convert at the boundary.
- **Quick reads and archives differ:** up to 1.5 revolutions are read by the clock without
  waiting for the index (fast, enough for decoding). SCP needs whole revolutions between index
  marks, so anything that keeps flux uses `DriveSettings.forArchive`. Do not cut a quick read
  down to one revolution for SCP: the seam costs a sector on formats without gaps (Amiga).
- **40-track formats in 80-track drives** step two physical cylinders per logical one;
  `DiskLayout.trackLayout` does the mapping. Always go through it.
- **Drive selection** follows the Greaseweazle host tools: `a`/`b` mean the IBM PC bus (cable
  with a twist), `0`–`2` the Shugart bus.
- **Network:** the only network access is the firmware check in `Firmware.swift` (GitHub
  releases API). Do not add other network calls or any telemetry.

## Working with real hardware

- A Greaseweazle may be attached while you work. Reading (`fluxwiesel-cli devices`, `rpm`, `detect`,
  `read`, `rawread`) is harmless. **Never run `fluxwiesel-cli write`, `rawwrite` or anything else that
  writes to or erases a disk unless the user asked for exactly that in this conversation.**
- The serial port can be held by only one process. If it is busy, the app is probably using it:
  wait, do not kill the app.
- Say plainly in your report what was checked on hardware and what only against synthetic data.

## Licence and provenance

- The project is GPL 2.0-only because large parts of `FluxCore` are derived from FluxEngine.
  Do not change the licence, and do not add code whose licence is incompatible with GPL 2.0
  (GPL 3-only and Apache 2.0 are not compatible).
- When you port or adapt something from another project, add it to the table in
  `README.md` ("Origins and sources") and, if its licence requires a notice, to `NOTICE.md`.
- Use other projects as references, not as text to transcribe: Ferriteweazle (MIT) contributed
  ideas only, the Greaseweazle host tools (public domain) the protocol only.
- Never commit disk images or flux captures (`*.adf`, `*.img`, `*.scp`, `*.flux`); they usually
  contain copyrighted software. Tests build their data in memory.

## Git

- Commit only when the user asks. Do not push or open pull requests unasked.
- Keep generated output (`.build/`, `build/`) out of commits.
