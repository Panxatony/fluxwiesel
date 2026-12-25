# Fluxwiesel

Fluxwiesel is a native macOS app (Swift/SwiftUI) that reads and writes floppy disks at flux level
with a [Greaseweazle](https://github.com/keirf/greaseweazle): it images disks and writes images
back, archives raw flux, detects the disk format, and shows the files on Amiga and PC disks. It
comes with a command line tool, `fluxwiesel-cli`.

![Fluxwiesel after decoding a flux file of an Amiga disk: the disk map with all sectors good, the files on the disk and the log](docs/screenshot.png)

Fluxwiesel is a partial port of David Given's [FluxEngine](https://github.com/davidgiven/fluxengine)
client to Swift and, like FluxEngine, is licensed under the GPL 2.0. It is an independent project:
it is not affiliated with FluxEngine or Greaseweazle, and their authors have not reviewed it.
[Origins and sources](#origins-and-sources) lists where each part comes from.

- **Requirements:** macOS 27, Swift 6.2 (Xcode 27), a Greaseweazle with firmware 0.31 or later.
- **Status:** early version. Tested with one Greaseweazle F4 (firmware 1.6) and a 3.5" drive;
  see [What has been tested](#what-has-been-tested).
- **Language:** German or English. The app follows the system language and can be switched in
  its settings (⌘,); `fluxwiesel-cli` takes `--lang de|en`. The menu and button names quoted below are
  the German ones.

The name is German for "flux weasel".

## Why this exists

Pure selfishness. I had a box of old floppies, a Greaseweazle and FluxEngine, and I was very
happy with all three. Then, at some point, FluxEngine stopped working the way I knew it. The
sensible reaction would have been to find out why. I wrote my own app instead.

I make no claim to being a serious software developer, and Fluxwiesel makes no claim to being
serious software. It does what I need, in the way I like it, on the one drive I own. It is
public anyway, in the hope that somebody finds an idea worth borrowing here – or at least a
reassuring example of how far stubbornness and a weekend or two can get you.

Suggestions are welcome. Promises are not included.

## Structure

| Target | Contents |
|:-------|:---------|
| `FluxCore` | Flux data model, PLL, codecs (IBM FM/MFM, Amiga), flux files (SCP, FL2, KryoFlux), sector images, filesystems (AmigaDOS, FAT12), format detection, read and write operations |
| `FluxHardware` | Greaseweazle serial protocol (after `usb.py` of the host tools), device discovery through IOKit |
| `fluxwiesel-cli` | Command line tool |
| `Fluxwiesel` | SwiftUI app: disk map, flux histogram, sector view, file list, log |

## Building

```sh
swift build -c release        # build everything
swift test                    # run the tests; takes about two minutes
./Scripts/make-app.sh         # creates build/Fluxwiesel.app
```

`Package.swift` also opens directly in Xcode.

`make-app.sh` signs the app ad hoc, which is enough to run it on the Mac that built it. For a
release, give it a Developer ID certificate and a `notarytool` keychain profile; it then signs
the app and `fluxwiesel-cli` with the hardened runtime, has Apple notarise both and leaves
`Fluxwiesel-<version>.zip` and `fluxwiesel-cli-<version>.zip` in `build/`:

```sh
xcrun notarytool store-credentials fluxwiesel --apple-id <apple-id> --team-id <team-id>   # once
SIGN_IDENTITY="Developer ID Application: <name> (<team-id>)" NOTARY_PROFILE=fluxwiesel ./Scripts/make-app.sh
```

`VERSION` sets the release name (default: the one in the script).

The app icon lives in `Resources/`; `swift Scripts/make-icon.swift Resources/AppIcon.png` redraws it.

## Command line

```sh
fluxwiesel-cli formats
fluxwiesel-cli devices
fluxwiesel-cli rpm
fluxwiesel-cli detect                                          # detect the format of the disk in the drive
fluxwiesel-cli read  -o disk.img                               # detect the format, then read
fluxwiesel-cli read  -f ibm.1440 -o disk.img                   # from the drive
fluxwiesel-cli read  -f amiga -s disk.scp -o disk.adf          # from a flux file
fluxwiesel-cli read  -f ibm.720_135 -o disk.img --copy-flux disk.scp
fluxwiesel-cli read  -f amiga -o disk.adf --passes 5           # re-read bad tracks up to 5 times
fluxwiesel-cli write -f ibm.1440 -i disk.img                   # to the drive, with verification
fluxwiesel-cli write -f amiga -i disk.adf -d disk.scp          # into a flux file
fluxwiesel-cli rawread -o disk.scp -c 0-79                     # flux archive without decoding
fluxwiesel-cli ls -i disk.adf -o files                         # list the contents and copy them out
fluxwiesel-cli inspect -s disk.scp -c 0 -h 0
```

The drive is chosen as in `gw`: `--drive a` or `b` on a PC cable with a twist, `--drive 0`, `1` or
`2` on a straight Shugart cable. A PC drive without jumpers on a straight cable is drive 1.

## Working with the Greaseweazle host tools

- Fluxwiesel speaks the Greaseweazle protocol itself; `gw` does not need to be installed.
  Firmware 0.31 or later is required, as with the host tools.
- SCP files are the interchange format: the output of `gw read disk.scp` can be decoded here, and
  SCP files created here can be written with `gw write disk.scp`.
- KryoFlux streams (`gw read track00.0.raw`) can be read.

## Supported formats

The current support state is as follows.

- ✅ means read from, or written to, a real disk in a real drive and compared bit for bit.
- 🔎 means the format of a real disk was detected, but the disk was not read in full.
- 🧪 means tested only against synthetic flux: the encoder's output is decoded again in the
  tests. Nobody has yet tried it on a physical disk.

If a filesystem is listed, the app and `fluxwiesel-cli ls` can show and copy out the files, and
the app can also change them.

| Format | Description | Read? | Write? | Filesystem? |
|:-------|:------------|:-----:|:------:|:------------|
| `ibm.1440` | IBM PC: 1440 kB 3.5" 80-track 18-sector DSHD | 🧪 | 🧪 | FAT12 |
| `ibm.720_135` | IBM PC: 720 kB 3.5" 80-track 9-sector DSDD | 🔎 | 🧪 | FAT12 |
| `ibm.1680` | IBM PC: 1680 kB 3.5" 80-track 21-sector DSHD (DMF) | 🧪 | 🧪 | FAT12 |
| `ibm.1200` | IBM PC: 1200 kB 5.25" 80-track 15-sector DSHD | 🧪 | 🧪 | FAT12 |
| `ibm.1232` | IBM PC: 1232 kB 5.25" 77-track 8-sector DSHD (1024-byte sectors) | 🧪 | 🧪 | FAT12 |
| `ibm.720_96` | IBM PC: 720 kB 5.25" 80-track 9-sector DSDD | 🧪 | 🧪 | FAT12 |
| `ibm.360` | IBM PC: 360 kB 5.25" 40-track 9-sector DSDD | 🧪 | 🧪 | FAT12 |
| `ibm.320` | IBM PC: 320 kB 5.25" 40-track 8-sector DSDD | 🧪 | 🧪 | FAT12 |
| `ibm.180` | IBM PC: 180 kB 5.25" 40-track 9-sector SSDD | 🧪 | 🧪 | FAT12 |
| `ibm.160` | IBM PC: 160 kB 5.25" 40-track 8-sector SSDD | 🧪 | 🧪 | FAT12 |
| `amiga` | Amiga: 880 kB 3.5" 80-track 11-sector DSDD | ✅ | ✅ | AmigaDOS OFS/FFS |
| `atarist.360` | Atari ST: 360 kB 3.5" 80-track 9-sector SSDD | 🧪 | 🧪 | FAT12 |
| `atarist.370` | Atari ST: 370 kB 3.5" 82-track 9-sector SSDD | 🧪 | 🧪 | FAT12 |
| `atarist.400` | Atari ST: 400 kB 3.5" 80-track 10-sector SSDD | 🧪 | 🧪 | FAT12 |
| `atarist.410` | Atari ST: 410 kB 3.5" 82-track 10-sector SSDD | 🧪 | 🧪 | FAT12 |
| `atarist.720` | Atari ST: 720 kB 3.5" 80-track 9-sector DSDD | 🧪 | 🧪 | FAT12 |
| `atarist.740` | Atari ST: 740 kB 3.5" 82-track 9-sector DSDD | 🧪 | 🧪 | FAT12 |
| `atarist.800` | Atari ST: 800 kB 3.5" 80-track 10-sector DSDD | 🧪 | 🧪 | FAT12 |
| `atarist.820` | Atari ST: 820 kB 3.5" 82-track 10-sector DSDD | 🧪 | 🧪 | FAT12 |

Geometry and timing come from FluxEngine's `ibm`, `amiga` and `atarist` profiles.

Notes on Atari ST: the disks use the IBM scheme without an index address mark and with tighter
gaps. A 9-sector Atari disk cannot be told from a PC disk of the same size, so detection reports
the PC format first; both read it the same way. Formats with 82 tracks are recognised by
looking at cylinder 80, which not every PC drive can reach. A stray sector header numbered 66,
which some Atari formatters leave behind, is ignored. Images use the extension `.st`.

## Features

- **Format detection:** cylinder 0 is decoded with every known format. A format fits if exactly
  the expected sectors are found without errors on each of its sides (and on cylinder 80 for
  formats with more than 80 tracks). Whether the disk has 40 or
  80 tracks is read from the cylinder number in the sector headers on physical cylinder 2.
  Several matches are ranked by how far the bit rate is off.
- **Verification:** when writing to a drive, every track is read back and compared with the
  image; tracks that differ are written again (turn it off with `--no-verify` or in the app).
- **Re-reading:** after a read, only the tracks with bad sectors can be read again (`--passes N`,
  or "Nachlesen" in the app). Sectors already recovered are kept, so a sector needs to read
  cleanly only once across all passes. Before each new attempt the head approaches the track
  afresh from the neighbouring cylinder.
- **Firmware:** the app and `fluxwiesel-cli devices` show the installed Greaseweazle firmware and
  whether a newer one exists. For this the latest version is looked up on GitHub, which is the
  only time the software goes online. Updates are still installed with `gw update`.
- **Read speed:** for decoding, 1.25 revolutions are read per track (about 45 s for a disk). When
  the flux is to be kept as SCP (`--copy-flux`, "Flux in Archivqualität lesen", "Roh lesen"), two
  whole revolutions are read from index to index, which takes about twice as long.
- **Raw reading:** "Roh lesen" in the app and `fluxwiesel-cli rawread` save the flux of the whole disk
  as `.scp` or `.flux` without a format and without checking, for unknown or copy-protected disks.
- **Disk contents:** after a read the app shows the directory tree under "Dateien" and copies
  files to the Mac; `fluxwiesel-cli ls -i disk.adf [-o FOLDER]` does the same for an image. AmigaDOS
  (OFS/FFS) and FAT12 (PC, Atari ST, MSX) are supported.
- **Looking into an image:** "Öffnen" (⌘O) shows a sector image file (`.adf`, `.img`, `.st`) the
  same way, map and files, without touching the drive; a flux file (`.scp`, `.flux`) opened there
  becomes the source, and its format is detected and decoded. "Schreiben" then writes the opened image,
  after asking; with no image open it asks for a file.
- **Changing an image:** on FAT12 (PC, Atari ST) and AmigaDOS (OFS/FFS) volumes files and folders
  can be added, by dragging them in or with the buttons above the file list, and deleted; every
  step can be undone. Names must fit the DOS 8.3 pattern, or on AmigaDOS 30 Latin-1 characters. The
  result is saved with "Abbild sichern" or written to a disk; the file that was opened is never
  changed by itself. Left alone are damaged volumes, Amiga disks whose bitmap is wrong, and those
  with a directory cache or long file names. FAT12 was checked against macOS (`fsck_msdos`,
  mounting), AmigaDOS with a checker of its own on changed copies of real disk images; neither has
  been tried on a real PC, Atari or Amiga.
- **Disk map:** as a strip, or as the two sides of a disk with cylinder 0 outermost; the switch
  is at the right of the legend.

## What has been tested

- **Automated tests** (`swift test`): encoding and decoding of all formats, flux files, the
  Greaseweazle data stream, format detection, verification, re-reading and the filesystems, all
  against synthetic data.
- **On real hardware** (Greaseweazle F4, firmware 1.6, 3.5" drive on a PC cable): device
  discovery, measuring the rotation speed, format detection (Amiga and 720 kB PC disks), reading
  Amiga disks, writing and verifying an Amiga disk, raw reading to SCP, listing the contents of an AmigaDOS disk.
- **Not tested:** writing PC formats to real disks, HD disks, 5.25" and 40-track drives, other
  Greaseweazle models, SCP files produced by `gw`, raw writing (`rawwrite`) on a drive, and
  whether written disks boot in the original machine.

This software writes to storage media. Use it at your own risk, and make a flux archive of any
disk that matters before doing anything else with it.

## Not done yet

- FluxEngine hardware is deliberately not supported, only Greaseweazle.
- The remaining FluxEngine formats (Apple II, Macintosh GCR, Commodore, Brother, …).
- More image formats (IMD, D64, D88, DiskCopy, …) and A2R/HFE.
- More filesystems (CP/M, …); renaming and moving files, formatting an empty image.
- Write precompensation, hard-sectored disks.

## Origins and sources

Fluxwiesel contains no third-party code copied in its original language, but several parts are
translations of other people's work into Swift or follow other people's specifications:

| Part of Fluxwiesel | Source | Author | Licence of the source |
|:--|:--|:--|:--|
| Flux representation (12 MHz ticks), flux pattern matching, decoding loop, IBM FM/MFM and Amiga codecs, format parameters, the `.flux` file format (`Sources/FluxCore`: `Fluxmap`, `Codec`, `IBM`, `Amiga`, `Model`, `FluxFiles`) | [FluxEngine](https://github.com/davidgiven/fluxengine) (as of November 2026), ported to Swift | © The FluxEngine Authors, mostly David Given | GPL 2.0 only |
| PLL for clock recovery (`TrackDecoder` in `Codec.swift`) | `FluxDecoder` from [SAMdisk](https://github.com/simonowen/samdisk), by way of the version in FluxEngine | © 2002–2020 Simon Owen | MIT |
| Greaseweazle protocol: commands, flux stream encoding, device discovery (`Sources/FluxHardware`) | `usb.py` and `tools/util.py` of the [Greaseweazle host tools](https://github.com/keirf/greaseweazle) (as of December 2026), written anew | Keir Fraser | public domain (Unlicense) |
| Drive selection A/B/0–2, hints in error messages, the warning about 40-track disks | [Yann Serra's tutorial](https://github.com/keirf/greaseweazle/wiki/Yann-Serra-Tutorial) in the Greaseweazle wiki; facts only, own wording | Yann Serra | – |
| Ideas for format detection, verification after writing and targeted re-reading | [Ferriteweazle](https://github.com/hobbo91/Ferriteweazle); the ideas only, no code | Lee Hobson | MIT |
| SCP file format | SuperCard Pro's format description, as implemented in FluxEngine and the host tools | Jim Drew (CBM Stuff) | – |
| KryoFlux stream format (reading only) | as implemented in FluxEngine | format by KryoFlux Products & Services Ltd. | – |

Written for Fluxwiesel without a model are the format detection, verification, re-reading,
measuring the rotation period from the flux, reading and changing AmigaDOS (OFS/FFS) and FAT12
volumes (from the publicly documented on-disk formats; for AmigaDOS Laurent Clévy's ADF format FAQ), the firmware check, the user interface and the app icon.

SAMdisk's licence text is reproduced in [NOTICE.md](NOTICE.md). Names such as FluxEngine,
Greaseweazle, KryoFlux, SuperCard Pro and Amiga belong to their respective owners and are used
here only to describe compatibility.

## Written with Claude

This software was written with [Claude Code](https://claude.com/claude-code), Anthropic's coding
agent: Claude wrote the code, tests and documentation in conversation with the author, who
directed the work and tested it on real hardware. Read the code with that in mind, and please
report anything that looks wrong.

## Licence

Fluxwiesel is free software under the **GNU General Public License, version 2** (this version
only, not "or later"); see [LICENSE](LICENSE). This follows from the licence of FluxEngine, from
which substantial parts are derived. There is no warranty of any kind.

© 2026 Lars Vonhof-Hunold. Portions © The FluxEngine Authors and © Simon Owen, as listed above.
