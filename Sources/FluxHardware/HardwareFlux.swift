import FluxCore
import Foundation

/// Presents a Greaseweazle as both a flux source and a flux sink.
public final class HardwareFlux: FluxSource, FluxSink {
    public let device: FloppyDevice
    private let settings: DriveSettings
    private var measuredRotationNs: Double?

    public init(device: FloppyDevice, settings: DriveSettings) {
        self.device = device
        self.settings = settings
    }

    /// Opens the device described by `info`.
    public convenience init(_ info: DeviceInfo, settings: DriveSettings) throws {
        self.init(device: try GreaseweazleDevice(path: info.path, settings: settings), settings: settings)
    }

    public var canRetry: Bool { true }
    public var driveDensity: TrackDensity? { settings.density }
    public var availableTracks: [CylinderHead]? { nil }

    /// Measures the drive speed (once); needed before encoding for a write.
    public func measureRotation() throws -> Double {
        if let measuredRotationNs { return measuredRotationNs }
        let period = try device.rotationalPeriodNs()
        measuredRotationNs = period
        return period
    }

    public var rotationNs: Double? { measuredRotationNs }

    public func readFlux(_ location: CylinderHead) throws -> Fluxmap {
        try device.readFlux(location, revolutions: settings.revolutions)
    }

    /// Steps to the neighbouring cylinder, so the following seek comes back
    /// onto the track from a fresh position.
    public func prepareRetry(_ location: CylinderHead) throws {
        try device.seek(cylinder: location.cylinder > 0 ? location.cylinder - 1 : location.cylinder + 1)
    }

    public func writeFlux(_ location: CylinderHead, _ fluxmap: Fluxmap) throws {
        try device.writeFlux(location, fluxmap)
    }

    public func erase(_ location: CylinderHead) throws {
        try device.erase(location)
    }

    public func close() {
        device.close()
    }
}
