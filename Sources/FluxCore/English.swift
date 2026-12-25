// German source text → English. Keys are the German texts as written in the source,
// with "%@" for every interpolated value; use "%1$@", "%2$@" … to reorder.
extension L10n {
    static let english: [String: String] = [
        "Amiga-Sektoren müssen 512 oder 528 Byte groß sein":
            "Amiga sectors must be 512 or 528 bytes long",
        "Spur %@.%@: Daten passen nicht auf die Spur":
            "Track %@.%@: the data does not fit on the track",
        "Encoder nicht implementiert":
            "Encoder not implemented",
        "Beschädigter Verzeichniseintrag in Block %@":
            "Damaged directory entry in block %@",
        "%@ lässt sich nicht lesen":
            "%@ cannot be read",
        "%@: Datenblock liegt außerhalb der Diskette":
            "%@: data block lies outside the disk",
        "%@: leerer Datenblock":
            "%@: empty data block",
        "%@: Blockliste ist unvollständig":
            "%@: the block list is incomplete",
        "Fehlerhafte Clusterkette":
            "Broken cluster chain",
        "Verzeichnis %@ ist beschädigt":
            "Directory %@ is damaged",
        "%@ ist ein Verzeichnis":
            "%@ is a directory",
        "%@ ist unvollständig":
            "%@ is incomplete",
        "Unbekanntes Flux-Dateiformat: %@":
            "Unknown flux file format: %@",
        "In dieses Flux-Dateiformat kann nicht geschrieben werden: %@":
            "This flux file format cannot be written: %@",
        "Datei '%@' kann nicht gelesen werden: %@":
            "File '%@' cannot be read: %@",
        "'%@' ist keine SCP-Datei":
            "'%@' is not an SCP file",
        "SCP: nur 16-Bit-Zellen werden unterstützt":
            "SCP: only 16-bit cells are supported",
        "SCP: beschädigte Datei":
            "SCP: damaged file",
        "Diese Flux-Datei ist zu alt (SQLite-Format) und muss zuerst konvertiert werden":
            "This flux file is too old (SQLite format) and must be converted first",
        "'%@' ist keine gültige Flux-Datei":
            "'%@' is not a valid flux file",
        "Flux-Datei der Version %@ wird noch nicht unterstützt":
            "Flux files of version %@ are not supported yet",
        "Keine KryoFlux-Stream-Dateien in '%@' gefunden":
            "No KryoFlux stream files found in '%@'",
        "Formaterkennung: auf Spur 0 wurde kein Flux gefunden":
            "Format detection: no flux was found on track 0",
        "Formaterkennung: kein bekanntes Format passt zu dieser Diskette.":
            "Format detection: no known format fits this disk.",
        "Prüfsummenfehler":
            "checksum error",
        "nicht gefunden":
            "not found",
        "Kopf ohne Daten":
            "header without data",
        "widersprüchliche Daten":
            "conflicting data",
        "Ein 80-Spur-Format kann nicht in einem 40-Spur-Laufwerk verarbeitet werden":
            "An 80-track format cannot be handled in a 40-track drive",
        "1440 kB 3,5\" 80 Spuren, 18 Sektoren, DSHD":
            "1440 kB 3.5\" 80 tracks, 18 sectors, DSHD",
        "720 kB 3,5\" 80 Spuren, 9 Sektoren, DSDD":
            "720 kB 3.5\" 80 tracks, 9 sectors, DSDD",
        "1680 kB 3,5\" 80 Spuren, 21 Sektoren, DSHD (DMF)":
            "1680 kB 3.5\" 80 tracks, 21 sectors, DSHD (DMF)",
        "1200 kB 5,25\" 80 Spuren, 15 Sektoren, DSHD":
            "1200 kB 5.25\" 80 tracks, 15 sectors, DSHD",
        "1232 kB 5,25\" 77 Spuren, 8 Sektoren, DSHD":
            "1232 kB 5.25\" 77 tracks, 8 sectors, DSHD",
        "720 kB 5,25\" 80 Spuren, 9 Sektoren, DSDD":
            "720 kB 5.25\" 80 tracks, 9 sectors, DSDD",
        "360 kB 5,25\" 40 Spuren, 9 Sektoren, DSDD":
            "360 kB 5.25\" 40 tracks, 9 sectors, DSDD",
        "320 kB 5,25\" 40 Spuren, 8 Sektoren, DSDD":
            "320 kB 5.25\" 40 tracks, 8 sectors, DSDD",
        "180 kB 5,25\" 40 Spuren, 9 Sektoren, SSDD":
            "180 kB 5.25\" 40 tracks, 9 sectors, SSDD",
        "160 kB 5,25\" 40 Spuren, 8 Sektoren, SSDD":
            "160 kB 5.25\" 40 tracks, 8 sectors, SSDD",
        "880 kB 3,5\" DSDD, 11 Sektoren":
            "880 kB 3.5\" DSDD, 11 sectors",
        "Abbild '%@' kann nicht gelesen werden: %@":
            "Image '%@' cannot be read: %@",
        "%@ Spuren ließen sich nicht fehlerfrei schreiben. Oft ist die Diskettenoberfläche verschmutzt oder beschädigt; tritt es bei mehreren Disketten auf, die Köpfe des Laufwerks reinigen.":
            "%@ tracks could not be written without errors. Often the disk surface is dirty or damaged; if it happens with several disks, clean the drive's heads.",
        "Ein 80-Spur-Laufwerk schreibt nur halb so breite Spuren wie ein 40-Spur-Laufwerk. Wurde die Diskette früher in einem 40-Spur-Laufwerk beschrieben, bleiben Reste der alten Spuren stehen, ":
            "An 80-track drive writes tracks only half as wide as a 40-track drive does. If the disk was written in a 40-track drive before, remains of the old tracks stay behind, ",
        "und das Originalgerät kann sie dann oft nicht lesen. Am sichersten ist eine fabrikneue oder vollständig gelöschte Diskette – oder das Schreiben in einem 40-Spur-Laufwerk.":
            "and the original machine often cannot read the disk then. A brand-new or completely erased disk is safest – or writing in a 40-track drive.",
        "Nachlesen, Durchgang %@ von %@: %@ Spuren, %@ fehlerhafte Sektoren":
            "Re-reading, pass %@ of %@: %@ tracks, %@ bad sectors",
        "Spur %@.%@: Lesefehler, neuer Versuch (%@ übrig)":
            "Track %@.%@: read error, trying again (%@ left)",
        "Sektor %@.%@.%@ fehlt im Abbild":
            "Sector %@.%@.%@ is missing from the image",
        "Verifizieren fehlgeschlagen":
            "Verification failed",
        "Spur %@.%@: Verifizieren fehlgeschlagen, gebe nach %@ Versuchen auf":
            "Track %@.%@: verification failed, giving up after %@ attempts",
        "Spur %@.%@: Verifizieren fehlgeschlagen, schreibe erneut":
            "Track %@.%@: verification failed, writing again",
        "Firmware %@ (Update-Prüfung nicht möglich)":
            "Firmware %@ (could not check for updates)",
        "Firmware-Update verfügbar: %@ (installiert: %@). Einspielen mit „gw update“.":
            "Firmware update available: %@ (installed: %@). Install it with \"gw update\".",
        "Firmware %@ ist aktuell":
            "Firmware %@ is up to date",
        "Unerwartete Antwort bei der Firmware-Abfrage":
            "Unexpected answer to the firmware query",
        "Zeitüberschreitung bei der Firmware-Abfrage":
            "The firmware query timed out",
        "Die Firmware-Abfrage wurde abgelehnt":
            "The firmware query was refused",
        "A – PC-Kabel mit Dreher, Laufwerk am Kabelende":
            "A – PC cable with a twist, drive at the end of the cable",
        "B – PC-Kabel mit Dreher, Laufwerk in der Mitte":
            "B – PC cable with a twist, drive in the middle",
        "0 – gerades Kabel, Jumper DS0":
            "0 – straight cable, jumper DS0",
        "1 – gerades Kabel, Jumper DS1 (PC-Laufwerk ohne Jumper)":
            "1 – straight cable, jumper DS1 (PC drive without jumpers)",
        "2 – gerades Kabel, Jumper DS2":
            "2 – straight cable, jumper DS2",
        "Unbekanntes Kommando":
            "Unknown command",
        "Kein Indexsignal":
            "No index signal",
        "Spur 0 nicht gefunden":
            "Track 0 not found",
        "Flux-Überlauf":
            "Flux overflow",
        "Flux-Unterlauf":
            "Flux underflow",
        "Diskette ist schreibgeschützt":
            "Disk is write-protected",
        "Kein Laufwerk ausgewählt":
            "No drive selected",
        "Kein Bustyp (Shugart, IBM PC) festgelegt":
            "No bus type (Shugart, IBM PC) set",
        "Ungültige Laufwerksnummer":
            "Invalid drive number",
        "Ungültiger Pin":
            "Invalid pin",
        "Ungültiger Zylinder":
            "Invalid cylinder",
        "SRAM erschöpft":
            "Out of SRAM",
        "Flash erschöpft":
            "Out of flash",
        "Meist ist das falsche Laufwerk gewählt (A/B bei Kabel mit Dreher, 0–2 bei geradem Kabel). Sonst: Stromversorgung des Laufwerks, verdreht aufgestecktes Flachbandkabel oder keine Diskette eingelegt.":
            "Usually the wrong drive is selected (A/B on a cable with a twist, 0–2 on a straight cable). Otherwise: the drive's power supply, a ribbon cable plugged in the wrong way round, or no disk in the drive.",
        "Meist bekommt das Laufwerk zu wenig Strom: anderen USB-Port oder ein eigenes Netzteil verwenden. Bei mehreren Laufwerken am Kabel auch die Laufwerksauswahl prüfen.":
            "Usually the drive is not getting enough power: use another USB port or a separate power supply. With several drives on the cable, check the drive selection too.",
        "Die USB-Verbindung ist gestört: anderen USB-Port oder ein anderes Kabel verwenden.":
            "The USB connection is disturbed: use another USB port or another cable.",
        "Schreibschutz der Diskette aufheben.":
            "Remove the disk's write protection.",
        "Bitte ein Laufwerk auswählen.":
            "Please select a drive.",
        "Unbekannter Fehler %@":
            "Unknown error %@",
        "Greaseweazle: unbekannter Opcode %@ im Flux-Datenstrom":
            "Greaseweazle: unknown opcode %@ in the flux stream",
        "Greaseweazle F%@, Firmware %@.%@, %@ MHz Abtastrate":
            "Greaseweazle F%@, firmware %@.%@, %@ MHz sample rate",
        "Das Greaseweazle ist im Firmware-Update-Modus; bitte zuerst mit \"gw update\" aktualisieren":
            "The Greaseweazle is in firmware update mode; please update it with \"gw update\" first",
        "Greaseweazle-Firmware %@.%@ ist zu alt; bitte mit \"gw update\" aktualisieren":
            "Greaseweazle firmware %@.%@ is too old; please update it with \"gw update\"",
        "Greaseweazle: unerwartete Antwort (%02x statt %02x)":
            "Greaseweazle: unexpected answer (%02x instead of %02x)",
        "Umdrehungszeit kann nicht bestimmt werden (Diskette eingelegt?)":
            "The rotation period cannot be determined (is there a disk in the drive?)",
        "Serieller Port %@ kann nicht geöffnet werden: %@":
            "Serial port %@ cannot be opened: %@",
        "tcgetattr fehlgeschlagen":
            "tcgetattr failed",
        "tcsetattr fehlgeschlagen":
            "tcsetattr failed",
        "Baudrate %@ kann nicht gesetzt werden: %@":
            "Baud rate %@ cannot be set: %@",
        "Schreibfehler am seriellen Port: %@":
            "Write error on the serial port: %@",
        "Lesefehler am seriellen Port (Gerät getrennt?)":
            "Read error on the serial port (device unplugged?)",
        "Zeitüberschreitung: das Gerät antwortet nicht":
            "Timeout: the device does not answer",
        "poll fehlgeschlagen: %@":
            "poll failed: %@",
        "Fertig: %@ Spuren, %@ fehlerhafte Sektoren.":
            "Done: %@ tracks, %@ bad sectors.",
        "Erkannt: %@ – %@":
            "Detected: %@ – %@",
        "Ebenfalls passend: %@":
            "Also fitting: %@",
        "Kein bekanntes Format passt zu dieser Diskette.":
            "No known format fits this disk.",
        "Schreiben abgeschlossen.":
            "Writing finished.",
        "Abgebrochen.":
            "Cancelled.",
        "Bitte zuerst ein Gerät oder eine Flux-Datei auswählen.":
            "Please select a device or a flux file first.",
        "Erkenne Format von %@ …":
            "Detecting the format of %@ …",
        "Lese %@ von %@ …":
            "Reading %@ from %@ …",
        "Lese fehlerhafte Spuren von %@ nach …":
            "Re-reading bad tracks from %@ …",
        "Schreibe %@ als %@ nach %@ …":
            "Writing %@ as %@ to %@ …",
        "Umdrehungszeit: %.2f ms":
            "Rotation period: %.2f ms",
        "Messe Umdrehungszeit …":
            "Measuring the rotation period …",
        "Umdrehungszeit: %.2f ms (%.1f U/min)":
            "Rotation period: %.2f ms (%.1f rpm)",
        "Zum rohen Lesen bitte ein Greaseweazle auswählen.":
            "Please select a Greaseweazle for raw reading.",
        "Lese Flux roh von %@ nach %@ …":
            "Reading raw flux from %@ to %@ …",
        "Flux gesichert: %@ (%@ Spuren, ungeprüft). Zum Prüfen die Datei als Quelle wählen und lesen.":
            "Flux saved: %@ (%@ tracks, unchecked). To check it, select the file as source and read it.",
        "Kein bekanntes Dateisystem gefunden (unterstützt: AmigaDOS, FAT12).":
            "No known filesystem found (supported: AmigaDOS, FAT12).",
        "Dateisystem: %@%@, %@ Dateien":
            "Filesystem: %@%@, %@ files",
        "Warnung: %@":
            "Warning: %@",
        "Achtung: Dateien in fehlerhaften Sektoren können beschädigt sein.":
            "Caution: files in bad sectors may be damaged.",
        "%@ Dateien nach %@ kopiert.":
            "%@ files copied to %@.",
        "Abbild gesichert: %@ (%@ kB)":
            "Image saved: %@ (%@ kB)",
        "Dieser Flux wurde schnell gelesen und enthält keine ganzen Umdrehungen, wie SCP sie braucht. Bitte „Flux in Archivqualität lesen“ einschalten und erneut lesen, „Roh lesen“ verwenden oder als .flux sichern.":
            "This flux was read quickly and does not hold whole revolutions, which SCP needs. Please turn on \"Read flux in archive quality\" and read again, use \"Raw read\", or save as .flux.",
        "Flux gesichert: %@ (%@ Spuren)":
            "Flux saved: %@ (%@ tracks)",
        "Diskette":
            "Disk",
        "Format erkennen":
            "Detect Format",
        "Lesen":
            "Read",
        "Roh lesen und als Flux sichern …":
            "Raw Read and Save as Flux …",
        "Fehlerhafte Spuren nachlesen":
            "Re-read Bad Tracks",
        "Abbild schreiben …":
            "Write Image …",
        "Stopp":
            "Stop",
        "Abbild sichern …":
            "Save Image …",
        "Alle Dateien exportieren …":
            "Export All Files …",
        "Flux sichern …":
            "Save Flux …",
        "Umdrehungszeit messen":
            "Measure Rotation Period",
        "Geräte neu suchen":
            "Search for Devices",
        "Flux-Datei öffnen":
            "Open flux file",
        "Abbild sichern":
            "Save Image",
        "Flux sichern (.scp oder .flux)":
            "Save flux (.scp or .flux)",
        "Zielordner für die Dateien wählen":
            "Choose the folder for the files",
        "Hierhin kopieren":
            "Copy Here",
        "Diskette roh als Flux sichern (.scp oder .flux)":
            "Save raw flux of the disk (.scp or .flux)",
        "Sektorabbild zum Schreiben wählen":
            "Choose the sector image to write",
        "%@ (%@ Bytes) passt zu keinem bekannten Format. Erwartet wird ein rohes Sektorabbild, z. B. 901120 Bytes für eine Amiga-Diskette.":
            "%@ (%@ bytes) fits no known format. A raw sector image is expected, e.g. 901120 bytes for an Amiga disk.",
        "Format nach der Abbilddatei gewählt: %@":
            "Format chosen from the image file: %@",
        "Diskette in %@ überschreiben?":
            "Overwrite the disk in %@?",
        "Alle Daten auf der eingelegten Diskette werden durch %@ ersetzt. Format: %@.":
            "All data on the disk in the drive will be replaced by %@. Format: %@.",
        "\n\nAchtung: %@":
            "\n\nCaution: %@",
        "Schreiben":
            "Write",
        "Abbrechen":
            "Cancel",
        "Flux-Datei als Ziel (.scp oder .flux)":
            "Flux file as destination (.scp or .flux)",
        "Ansicht":
            "View",
        "Spur":
            "Track",
        "Dateien":
            "Files",
        "Diskette oder Flux-Datei lesen und dekodieren (⌘R)":
            "Read and decode a disk or flux file (⌘R)",
        "Nachlesen":
            "Re-read",
        "Nur die Spuren mit fehlerhaften Sektoren erneut lesen":
            "Read only the tracks with bad sectors again",
        "Roh lesen":
            "Raw Read",
        "Flux der ganzen Diskette ohne Format und ohne Prüfung in eine Datei sichern":
            "Save the flux of the whole disk to a file, without a format and without checking",
        "Sektorabbild auf Diskette oder in eine Flux-Datei schreiben":
            "Write a sector image to a disk or into a flux file",
        "Dekodiertes Sektorabbild sichern (⌘S)":
            "Save the decoded sector image (⌘S)",
        "Flux sichern":
            "Save Flux",
        "Den zuletzt gelesenen Flux als .scp oder .flux sichern":
            "Save the flux read last as .scp or .flux",
        "Laufenden Vorgang abbrechen (⌘.)":
            "Cancel the running operation (⌘.)",
        "%@ von %@ gut":
            "%@ of %@ good",
        "Quelle / Ziel":
            "Source / Destination",
        "Gerät":
            "Device",
        "Keines":
            "None",
        "Flux-Datei …":
            "Flux File …",
        "Geräte suchen":
            "Search for devices",
        "Angeschlossene Greaseweazle-Geräte neu suchen":
            "Search again for attached Greaseweazle devices",
        "Zur Firmware-Seite":
            "Open the firmware page",
        "Kein Greaseweazle angeschlossen.":
            "No Greaseweazle attached.",
        "Probiert alle bekannten Formate an den ersten Spuren aus und wählt das passende":
            "Tries all known formats on the first tracks and picks the one that fits",
        "Laufwerk":
            "Drive",
        "Wie bei gw: A/B für ein PC-Kabel mit Dreher, 0–2 für ein gerades Shugart-Kabel":
            "As in gw: A/B for a PC cable with a twist, 0–2 for a straight Shugart cable",
        "Spuren":
            "Tracks",
        "80 Spuren":
            "80 tracks",
        "40 Spuren":
            "40 tracks",
        "Flux in Archivqualität lesen":
            "Read flux in archive quality",
        "Liest zwei ganze Umdrehungen pro Spur, damit sich der Flux als SCP sichern lässt. Dauert etwa doppelt so lange.":
            "Reads two whole revolutions per track, so that the flux can be saved as SCP. Takes about twice as long.",
        "Nach dem Schreiben verifizieren":
            "Verify after writing",
        "Liest jede geschriebene Spur zurück und vergleicht sie mit dem Abbild":
            "Reads every written track back and compares it with the image",
        "Umdrehungen: %@":
            "Revolutions: %@",
        "Wie viel pro Spur gelesen wird. 1,25 ist am schnellsten; mehr kann bei schlecht lesbaren Disketten helfen.":
            "How much is read per track. 1.25 is fastest; more can help with disks that read badly.",
        "Wiederholungen: %@":
            "Retries: %@",
        "Nachlese-Durchgänge: %@":
            "Re-read passes: %@",
        "Roh lesen bis Zylinder: %@":
            "Raw read up to cylinder: %@",
        "Die meisten Disketten enden bei 79 (oder 39); manche nutzen bis zu 83. Nicht jedes Laufwerk fährt so weit.":
            "Most disks end at 79 (or 39); some use up to 83. Not every drive goes that far.",
        "Zylinder 0 – %@ →":
            "Cylinders 0 – %@ →",
        "Sektoren":
            "Sectors",
        "Spur %@, Seite %@":
            "Track %@, side %@",
        "Keine Spur ausgewählt":
            "No track selected",
        "Lies eine Diskette oder Flux-Datei und klicke in die Karte.":
            "Read a disk or flux file and click in the map.",
        "%@/%@ Sektoren in Ordnung":
            "%@/%@ sectors good",
        "Takt %.2f µs":
            "Clock %.2f µs",
        "%.0f ms Flux":
            "%.0f ms of flux",
        "%@ Leseversuche":
            "%@ read attempts",
        "physisch %@.%@":
            "physical %@.%@",
        "Intervall (µs)":
            "Interval (µs)",
        "Anzahl":
            "Count",
        "Abstand zwischen Flusswechseln (µs)":
            "Distance between flux transitions (µs)",
        "Kein Flux für diese Spur":
            "No flux for this track",
        "Sektor %@":
            "Sector %@",
        "Sektor auswählen, um den Inhalt zu sehen.":
            "Select a sector to see its contents.",
        "Noch keine Meldungen":
            "No messages yet",
        "Ohne Namen":
            "No name",
        "%@ · %@ Dateien":
            "%@ · %@ files",
        "Auswahl exportieren …":
            "Export Selection …",
        "Alle exportieren …":
            "Export All …",
        "Kein Dateisystem":
            "No filesystem",
        "Nach dem Lesen einer Diskette erscheinen hier ihre Dateien.":
            "After reading a disk, its files appear here.",
        "Auf dieser Diskette wurde kein AmigaDOS- oder FAT12-Dateisystem gefunden.":
            "No AmigaDOS or FAT12 filesystem was found on this disk.",
        "Ungültige Sprache '%@'; erlaubt sind de und en":
            "Invalid language '%@'; de and en are allowed",
        "Ungültiges Laufwerk '%@'; erlaubt sind a, b, 0, 1 und 2":
            "Invalid drive '%@'; a, b, 0, 1 and 2 are allowed",
        "Unerwartetes Argument: %@":
            "Unexpected argument: %@",
        "Option %@ braucht einen Wert":
            "Option %@ needs a value",
        "Option --%@ fehlt":
            "Option --%@ is missing",
        "Unbekanntes Format '%@'; siehe \"fluxwiesel-cli formats\"":
            "Unknown format '%@'; see \"fluxwiesel-cli formats\"",
        "Ungültige Zylinderangabe '%@'":
            "Invalid cylinder range '%@'",
        "Kein Greaseweazle gefunden":
            "No Greaseweazle found",
        "Gerät: %@":
            "Device: %@",
        " (%@ Versuche)":
            " (%@ attempts)",
        "Kein bekanntes Format passt; bitte mit -f angeben":
            "No known format fits; please give one with -f",
        "Erkannt:  ":
            "Detected: ",
        "Auch möglich: ":
            "Also possible: ",
        " (Taktabweichung %.1f %%)":
            " (clock off by %.1f %%)",
        "Keine Geräte gefunden.":
            "No devices found.",
        "%@ kB nach %@ geschrieben, %@ fehlerhafte Sektoren":
            "%@ kB written to %@, %@ bad sectors",
        "Achtung: %@":
            "Caution: %@",
        "Fertig.":
            "Done.",
        "%@ Spuren nach %@ geschrieben.":
            "%@ tracks written to %@.",
        "Spur %@.%@ geschrieben":
            "Track %@.%@ written",
        "Kein bekanntes Dateisystem (AmigaDOS oder FAT12) in %@":
            "No known filesystem (AmigaDOS or FAT12) in %@",
        "%@, Name: %@":
            "%@, name: %@",
        "%@ Dateien, %@ Bytes":
            "%@ files, %@ bytes",
        "Spur %d.%d: %.1f ms, %d Impulse, %d Indexmarken, Taktschätzung %.2f µs":
            "Track %d.%d: %.1f ms, %d pulses, %d index marks, clock estimate %.2f µs",
        "Fehler: %@\n":
            "Error: %@\n",
        "360 kB 3,5\" 80 Spuren, 9 Sektoren, SSDD":
            "360 kB 3.5\" 80 tracks, 9 sectors, SSDD",
        "370 kB 3,5\" 82 Spuren, 9 Sektoren, SSDD":
            "370 kB 3.5\" 82 tracks, 9 sectors, SSDD",
        "400 kB 3,5\" 80 Spuren, 10 Sektoren, SSDD":
            "400 kB 3.5\" 80 tracks, 10 sectors, SSDD",
        "410 kB 3,5\" 82 Spuren, 10 Sektoren, SSDD":
            "410 kB 3.5\" 82 tracks, 10 sectors, SSDD",
        "740 kB 3,5\" 82 Spuren, 9 Sektoren, DSDD":
            "740 kB 3.5\" 82 tracks, 9 sectors, DSDD",
        "800 kB 3,5\" 80 Spuren, 10 Sektoren, DSDD":
            "800 kB 3.5\" 80 tracks, 10 sectors, DSDD",
        "820 kB 3,5\" 82 Spuren, 10 Sektoren, DSDD":
            "820 kB 3.5\" 82 tracks, 10 sectors, DSDD",
        "Sprache":
            "Language",
        "Systemsprache (%@)":
            "System Language (%@)",
        "Gilt für Oberfläche, Meldungen und Protokoll. Was schon im Protokoll steht, bleibt in seiner Sprache.":
            "Applies to the interface, messages and the log. What is already in the log stays in its language.",
        "Abbild geöffnet: %@ (%@, %@ kB)":
            "Image opened: %@ (%@, %@ kB)",
        "Abbild oder Flux-Datei öffnen":
            "Open image or flux file",
        "Öffnen":
            "Open",
        "Sektorabbild (.adf, .img, .st) oder Flux-Datei (.scp, .flux) öffnen und ansehen, ohne etwas zu schreiben (⌘O)":
            "Open a sector image (.adf, .img, .st) or a flux file (.scp, .flux) and look at it without writing anything (⌘O)",
        "%@ auf Diskette oder in eine Flux-Datei schreiben":
            "Write %@ to a disk or into a flux file",
        "Eine Flux-Aufnahme (.scp, .flux) statt eines Laufwerks als Quelle zum Lesen wählen":
            "Choose a flux capture (.scp, .flux) instead of a drive as the source to read from",
        "Lesen und Schreiben":
            "Reading and Writing",
        "Erweitert":
            "Advanced",
        "Protokoll":
            "Log",
        "Protokoll ein- oder ausklappen":
            "Show or hide the log",
        "Zylinder 0 außen, %@ innen":
            "Cylinder 0 outside, %@ inside",
        "Darstellung":
            "View",
        "Spurkarte als Streifen oder als Diskette zeigen":
            "Show the disk map as a strip or as a disk",
        "%@ wurde auf dem Datenträger nicht gefunden":
            "%@ was not found on the volume",
        "Das Dateisystem ist beschädigt und wird deshalb nicht verändert":
            "The filesystem is damaged and is therefore left unchanged",
        "Die Änderung hätte das Dateisystem unlesbar gemacht":
            "The change would have made the filesystem unreadable",
        "%@ ist kein Verzeichnis":
            "%@ is not a directory",
        "„%@“ passt nicht in einen DOS-Namen: höchstens 8 Zeichen, ein Punkt und 3 Zeichen Endung, ohne Leerzeichen und Umlaute":
            "“%@” does not fit a DOS name: at most 8 characters, a dot and an extension of 3, without spaces or accented letters",
        "„%@“ gibt es dort schon":
            "“%@” is already there",
        "Das Hauptverzeichnis ist voll":
            "The root directory is full",
        "Auf dem Datenträger ist nicht genug Platz":
            "There is not enough room on the volume",
        "Kein Dateisystem zum Ändern geöffnet":
            "No filesystem open to change",
        "AmigaDOS-Disketten mit Verzeichnis-Cache werden nicht verändert":
            "AmigaDOS disks with a directory cache are not changed",
        "AmigaDOS-Disketten mit langen Dateinamen werden nicht verändert":
            "AmigaDOS disks with long file names are not changed",
        "Die Belegungstabelle der Diskette stimmt nicht; sie wird deshalb nicht verändert":
            "The disk's bitmap of used blocks is wrong; the disk is therefore left unchanged",
        "%@ ist mit Links verbunden und wird deshalb nicht gelöscht":
            "%@ is connected to links and is therefore not deleted",
        "„%@“ passt nicht in einen AmigaDOS-Namen: höchstens 30 Zeichen aus dem westeuropäischen Zeichensatz, ohne Schrägstrich und Doppelpunkt":
            "“%@” does not fit an AmigaDOS name: at most 30 characters of the Western European character set, without slash or colon",
        "Mit fehlerhaften Sektoren wird nichts geändert":
            "Nothing is changed while there are bad sectors",
        "Abbild":
            "Image",
        "%@ (geändert)":
            "%@ (changed)",
        "%@ Dateien hinzugefügt. Frei: %@ kB":
            "%@ files added. Free: %@ kB",
        "Ordner %@ angelegt.":
            "Folder %@ created.",
        "Gelöscht: %@":
            "Deleted: %@",
        "Dateien und Ordner hinzufügen":
            "Add files and folders",
        "Hinzufügen":
            "Add",
        "Dateien hinzufügen …":
            "Add Files …",
        "Dateien hinzufügen":
            "Add Files",
        "Dateien und Ordner vom Mac nach %@ kopieren":
            "Copy files and folders from the Mac to %@",
        "Hauptverzeichnis":
            "root directory",
        "Neuer Ordner":
            "New Folder",
        "Ordner in %@ anlegen":
            "Create a folder in %@",
        "Löschen":
            "Delete",
        "Auswahl vom Datenträger löschen (⌫)":
            "Delete the selection from the volume (⌫)",
        "Widerrufen":
            "Undo",
        "Name":
            "Name",
        "Anlegen":
            "Create",
        "Der Ordner entsteht in %@.":
            "The folder is created in %@.",
        " · %@ kB frei":
            " · %@ kB free",
        " · geändert, nicht gesichert":
            " · changed, not saved",
        "%@ hat %@ Bytes, das Format %@ verlangt %@":
            "%@ has %@ bytes, the format %@ needs %@",
        "%@ Dateien ließen sich nicht lesen und fehlen:":
            "%@ files could not be read and are missing:",
        "Unbekanntes Kommando '%@'; siehe \"fluxwiesel-cli help\"":
            "Unknown command '%@'; see \"fluxwiesel-cli help\"",
        "Unbekannte Option: %@":
            "Unknown option: %@",
        "Ungültiger Wert '%@' für --%@":
            "Invalid value '%@' for --%@",
        "Sichere Flux nach %@ …":
            "Saving flux to %@ …",
        "Abbild mit %@ fehlerhaften Sektoren sichern?":
            "Save an image with %@ bad sectors?",
        "Fehlende Sektoren werden mit Nullen gefüllt, beschädigte so gesichert, wie sie gelesen wurden. Der Datei sieht man das später nicht an.":
            "Missing sectors are filled with zeros, damaged ones saved as they were read. The file will not show it later.",
        "Trotzdem sichern":
            "Save Anyway",
        "%@\n\nWird gerade geschrieben, bleibt die Diskette oder Datei unvollständig.":
            "%@\n\nIf something is being written, the disk or file stays incomplete.",
        "Keine Quelle gewählt":
            "No Source Selected",
        "Format nicht erkannt":
            "Format Not Detected",
        "Lesen fehlgeschlagen":
            "Reading Failed",
        "Nachlesen fehlgeschlagen":
            "Re-reading Failed",
        "Abbild nicht geöffnet":
            "Image Not Opened",
        "Schreiben fehlgeschlagen":
            "Writing Failed",
        "Messen fehlgeschlagen":
            "Measuring Failed",
        "Nicht alle Dateien exportiert":
            "Not All Files Exported",
        "Dateien nicht geändert":
            "Files Not Changed",
        "Abbild nicht gesichert":
            "Image Not Saved",
        "Flux nicht gesichert":
            "Flux Not Saved",
        "Widerrufen: %@":
            "Undo %@",
        "Rückgängig gemacht: %@":
            "Undone: %@",
        "Wiederholt: %@":
            "Redone: %@",
        "Wiederholen: %@":
            "Redo %@",
        "Wiederholen":
            "Redo",
        "Letzte Änderung an den Dateien widerrufen (⌘Z)":
            "Undo the last change to the files (⌘Z)",
        "Öffnen …":
            "Open …",
        "Änderungen an %@ sichern?":
            "Save the changes to %@?",
        "Ungesicherte Änderungen gehen verloren.":
            "Unsaved changes will be lost.",
        "Sichern …":
            "Save …",
        "Nicht sichern":
            "Don’t Save",
        "Trotz des laufenden Vorgangs beenden?":
            "Quit while an operation is running?",
        "Beenden":
            "Quit",
        "Spurkarte":
            "Track map",
        "Andere Seite":
            "Other side",
        "Leer":
            "Empty",
        "Alle Spuren gut":
            "All tracks good",
        "%@ Spuren mit Fehlern":
            "%@ tracks with errors",
    ]
}
