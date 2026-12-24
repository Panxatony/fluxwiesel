import FluxCore
import Foundation

/// A Greaseweazle firmware version, such as 1.6.
public struct FirmwareVersion: Sendable, Hashable, Comparable, CustomStringConvertible {
    public var major: Int
    public var minor: Int

    public init(major: Int, minor: Int) {
        self.major = major
        self.minor = minor
    }

    /// Parses a release tag such as "v1.6".
    public init?(tag: String) {
        let parts = tag.drop { !$0.isNumber }.split(separator: ".")
        guard parts.count >= 2, let major = Int(parts[0]), let minor = Int(parts[1]) else { return nil }
        self.init(major: major, minor: minor)
    }

    public var description: String { "\(major).\(minor)" }

    public static func < (a: Self, b: Self) -> Bool { (a.major, a.minor) < (b.major, b.minor) }
}

/// What is installed on a device against what has been released.
public struct FirmwareStatus: Sendable, Equatable {
    public var installed: FirmwareVersion
    /// Nil if the release server couldn't be asked.
    public var latest: FirmwareVersion?
    public var releasePage: URL?

    public init(installed: FirmwareVersion, latest: FirmwareVersion? = nil, releasePage: URL? = nil) {
        self.installed = installed
        self.latest = latest
        self.releasePage = releasePage
    }

    public var updateAvailable: Bool { latest.map { $0 > installed } ?? false }

    public var summary: String {
        guard let latest else { return L("Firmware \(installed) (Update-Prüfung nicht möglich)") }
        return updateAvailable
            ? L("Firmware-Update verfügbar: \(latest) (installiert: \(installed)). Einspielen mit „gw update“.")
            : L("Firmware \(installed) ist aktuell")
    }
}

/// Looks up the newest released firmware. This is the only place where the
/// software goes online; it sends nothing but the request itself.
public enum FirmwareCheck {
    public static let latestReleaseAPI = URL(
        string: "https://api.github.com/repos/keirf/greaseweazle-firmware/releases/latest")!
    public static let releasesPage = URL(string: "https://github.com/keirf/greaseweazle-firmware/releases")!

    /// Extracts version and page from GitHub's description of a release.
    public static func parseRelease(_ data: Data) throws -> (version: FirmwareVersion, page: URL) {
        struct Release: Decodable {
            var tag_name: String
            var html_url: String?
        }
        guard let release = try? JSONDecoder().decode(Release.self, from: data),
            let version = FirmwareVersion(tag: release.tag_name)
        else { throw FluxError(L("Unerwartete Antwort bei der Firmware-Abfrage")) }
        // Only ever link to the project's own pages.
        let page = release.html_url.flatMap(URL.init(string:)).flatMap {
            $0.absoluteString.hasPrefix(releasesPage.absoluteString) ? $0 : nil
        }
        return (version, page ?? releasesPage)
    }

    /// Asks GitHub for the newest release. Blocks; call it off the main thread.
    public static func latestRelease(timeout: TimeInterval = 10) throws -> (version: FirmwareVersion, page: URL) {
        final class Box: @unchecked Sendable {
            var result: Result<Data, Error> = .failure(FluxError(L("Zeitüberschreitung bei der Firmware-Abfrage")))
        }
        var request = URLRequest(url: latestReleaseAPI, timeoutInterval: timeout)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Fluxwiesel", forHTTPHeaderField: "User-Agent")
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        let task = URLSession(configuration: .ephemeral).dataTask(with: request) { data, response, error in
            if let data, (response as? HTTPURLResponse)?.statusCode == 200 {
                box.result = .success(data)
            } else if let error {
                box.result = .failure(error)
            } else {
                box.result = .failure(FluxError(L("Die Firmware-Abfrage wurde abgelehnt")))
            }
            done.signal()
        }
        task.resume()
        if done.wait(timeout: .now() + timeout + 1) == .timedOut { task.cancel() }
        return try parseRelease(try box.result.get())
    }

    /// Reads the installed version from the device and compares it with the
    /// newest release. Failing to reach the server is not an error.
    public static func status(of device: DeviceInfo) throws -> FirmwareStatus {
        status(installed: try GreaseweazleDevice.firmwareVersion(path: device.path))
    }

    /// Compares a version already read from a device with the newest release.
    public static func status(installed: FirmwareVersion) -> FirmwareStatus {
        var status = FirmwareStatus(installed: installed)
        if let release = try? latestRelease() {
            status.latest = release.version
            status.releasePage = release.page
        }
        return status
    }
}
