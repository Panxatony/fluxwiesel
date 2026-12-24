// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Fluxwiesel",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "FluxCore", targets: ["FluxCore"]),
        .library(name: "FluxHardware", targets: ["FluxHardware"]),
        .executable(name: "fluxwiesel-cli", targets: ["fluxwiesel-cli"]),
        .executable(name: "Fluxwiesel", targets: ["Fluxwiesel"]),
    ],
    targets: [
        // Pure logic: flux data model, PLL, codecs, flux and image file formats.
        .target(name: "FluxCore"),
        // Greaseweazle driver (CDC-ACM serial) and device discovery.
        .target(
            name: "FluxHardware",
            dependencies: ["FluxCore"],
            linkerSettings: [.linkedFramework("IOKit")]
        ),
        .executableTarget(name: "fluxwiesel-cli", dependencies: ["FluxCore", "FluxHardware"]),
        .executableTarget(name: "Fluxwiesel", dependencies: ["FluxCore", "FluxHardware"]),
        .testTarget(name: "FluxCoreTests", dependencies: ["FluxCore", "FluxHardware"]),
        // The app model and the command line, tested without windows or a drive.
        .testTarget(
            name: "FrontendTests", dependencies: ["FluxCore", "FluxHardware", "Fluxwiesel", "fluxwiesel-cli"]),
    ],
    swiftLanguageModes: [.v6]
)
