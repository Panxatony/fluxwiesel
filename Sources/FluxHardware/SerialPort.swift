import Darwin
import FluxCore
import Foundation
import IOKit
import IOKit.serial

/// A raw 8N1 serial port with blocking, timeout-guarded I/O.
final class SerialPort {
    private var fd: Int32 = -1
    let path: String

    init(path: String) throws {
        self.path = path
        fd = open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard fd >= 0 else {
            throw FluxError(L("Serieller Port \(path) kann nicht geöffnet werden: \(String(cString: strerror(errno)))"))
        }
        // Stop anybody else from opening the port while we use it.
        _ = ioctl(fd, TIOCEXCL)
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) & ~O_NONBLOCK)
        try configure(baud: 9600)
    }

    deinit { close() }

    func close() {
        if fd >= 0 {
            Darwin.close(fd)
            fd = -1
        }
    }

    private func configure(baud: speed_t) throws {
        var tty = termios()
        guard tcgetattr(fd, &tty) == 0 else { throw FluxError(L("tcgetattr fehlgeschlagen")) }
        cfmakeraw(&tty)
        tty.c_cflag |= tcflag_t(CLOCAL | CREAD)
        tty.c_cflag &= ~tcflag_t(CRTSCTS)
        withUnsafeMutablePointer(to: &tty.c_cc) {
            $0.withMemoryRebound(to: cc_t.self, capacity: Int(NCCS)) { cc in
                cc[Int(VMIN)] = 0
                cc[Int(VTIME)] = 0
            }
        }
        cfsetspeed(&tty, 9600)
        guard tcsetattr(fd, TCSANOW, &tty) == 0 else { throw FluxError(L("tcsetattr fehlgeschlagen")) }
        if baud != 9600 { try setSpeed(baud) }
    }

    /// Sets an arbitrary baud rate. The Greaseweazle uses baud-rate changes
    /// as an out-of-band control channel.
    func setSpeed(_ baud: speed_t) throws {
        var speed = baud
        // IOSSIOSPEED = _IOW('T', 2, speed_t)
        let request: UInt = 0x8000_0000 | (UInt(MemoryLayout<speed_t>.size) << 16) | (0x54 << 8) | 2
        guard ioctl(fd, request, &speed) == 0 else {
            throw FluxError(L("Baudrate \(baud) kann nicht gesetzt werden: \(String(cString: strerror(errno)))"))
        }
    }

    func flushInput() { tcflush(fd, TCIFLUSH) }
    func flushOutput() { tcflush(fd, TCOFLUSH) }

    func write(_ bytes: [UInt8], timeout: TimeInterval = 10) throws {
        var offset = 0
        while offset < bytes.count {
            try wait(for: Int16(POLLOUT), timeout: timeout)
            let n = bytes.withUnsafeBytes {
                Darwin.write(fd, $0.baseAddress! + offset, bytes.count - offset)
            }
            if n < 0 {
                if errno == EAGAIN || errno == EINTR { continue }
                throw FluxError(L("Schreibfehler am seriellen Port: \(String(cString: strerror(errno)))"))
            }
            offset += n
        }
    }

    /// Reads exactly `count` bytes.
    func read(_ count: Int, timeout: TimeInterval = 5) throws -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(count)
        while out.count < count {
            out += try readAvailable(max: count - out.count, timeout: timeout)
        }
        return out
    }

    /// Reads whatever is available (at least one byte).
    func readAvailable(max: Int = 65536, timeout: TimeInterval = 5) throws -> [UInt8] {
        var buffer = [UInt8](repeating: 0, count: max)
        while true {
            try wait(for: Int16(POLLIN), timeout: timeout)
            let n = Darwin.read(fd, &buffer, max)
            if n > 0 { return Array(buffer[0..<n]) }
            if n < 0 && (errno == EAGAIN || errno == EINTR) { continue }
            throw FluxError(L("Lesefehler am seriellen Port (Gerät getrennt?)"))
        }
    }

    private func wait(for events: Int16, timeout: TimeInterval) throws {
        var pfd = pollfd(fd: fd, events: events, revents: 0)
        while true {
            let r = poll(&pfd, 1, Int32(timeout * 1000))
            if r > 0 { return }
            if r == 0 { throw FluxError(L("Zeitüberschreitung: das Gerät antwortet nicht")) }
            if errno != EINTR { throw FluxError(L("poll fehlgeschlagen: \(String(cString: strerror(errno)))")) }
        }
    }
}

/// A Greaseweazle found on the system.
public struct DeviceInfo: Sendable, Hashable, Identifiable {
    /// Path of its serial port.
    public var path: String
    public var serialNumber: String
    public var product: String

    public var id: String { "\(path):\(serialNumber)" }
    public var displayName: String {
        serialNumber.isEmpty ? L("Greaseweazle") : L("Greaseweazle (\(serialNumber))")
    }
}

public enum DeviceFinder {
    static let greaseweazleVID = 0x1209
    static let greaseweazlePID = 0x4d69

    public static func findAll() -> [DeviceInfo] {
        findGreaseweazles()
    }

    private static func property(_ entry: io_registry_entry_t, _ key: String, parents: Bool = true) -> Any? {
        let options = parents ? IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents) : 0
        return IORegistryEntrySearchCFProperty(entry, kIOServicePlane, key as CFString, kCFAllocatorDefault, options)
    }

    private static func forEachService(_ matching: CFDictionary?, _ body: (io_service_t) -> Void) {
        guard let matching else { return }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            body(service)
            IOObjectRelease(service)
        }
    }

    /// Finds Greaseweazles by looking at the USB parents of all serial ports,
    /// using the same criteria as the Greaseweazle host tools.
    static func findGreaseweazles() -> [DeviceInfo] {
        var found: [DeviceInfo] = []
        forEachService(IOServiceMatching(kIOSerialBSDServiceValue)) { service in
            guard let path = property(service, kIOCalloutDeviceKey, parents: false) as? String else { return }
            let vid = (property(service, "idVendor") as? NSNumber)?.intValue
            let pid = (property(service, "idProduct") as? NSNumber)?.intValue
            let product = property(service, "USB Product Name") as? String ?? ""
            let vendor = property(service, "USB Vendor Name") as? String ?? ""
            let serial = property(service, "USB Serial Number") as? String ?? ""

            let isOurs =
                (vendor == "Keir Fraser" && product == "Greaseweazle")
                || (vid == greaseweazleVID && pid == greaseweazlePID)
                || product.lowercased().contains("gw-compat")
                || (vid == 0x1209 && pid == 0x0001 && serial.uppercased().hasPrefix("GW"))
            if isOurs {
                found.append(DeviceInfo(path: path, serialNumber: serial, product: product))
            }
        }
        return found
    }
}
