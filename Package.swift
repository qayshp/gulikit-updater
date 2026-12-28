// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "GuliKitUpdater",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "NS58Core", targets: ["NS58Core"]),
        .library(name: "USBTransport", targets: ["USBTransport"]),
        .library(name: "FirmwareDownload", targets: ["FirmwareDownload"]),
        .library(name: "FirmwareCatalog", targets: ["FirmwareCatalog"]),
        .library(name: "AccessoryReproCore", targets: ["AccessoryReproCore"]),
        .library(name: "FatImageLab", targets: ["FatImageLab"]),
        .executable(name: "GuliKitUpdater", targets: ["GuliKitUpdater"]),
        .executable(name: "gulikit", targets: ["GuliKitCLI"]),
        .executable(name: "fatfs-copy-probe", targets: ["FatFsCopyProbe"]),
    ],
    dependencies: [
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.20"),
    ],
    targets: [
        .target(name: "NS58Core"),
        // FatFs only touches RAM. The app owns the separately gated USB transport.
        .target(name: "CFatFsPrototype", publicHeadersPath: "include"),
        .target(name: "FatImageLab", dependencies: ["CFatFsPrototype", "NS58Core"]),
        .executableTarget(name: "FatFsCopyProbe", dependencies: ["FatImageLab", "FirmwareDownload", "NS58Core"]),
        .testTarget(name: "FatImageLabTests", dependencies: ["FatImageLab", "NS58Core"]),
        .target(name: "AccessoryReproCore"),
        .target(name: "FirmwareCatalog"),
        .target(name: "FirmwareDownload", dependencies: [
            "NS58Core", .product(name: "ZIPFoundation", package: "ZIPFoundation"),
        ]),
        .target(name: "USBTransport", publicHeadersPath: "include", cSettings: [.unsafeFlags(["-fobjc-arc"])], linkerSettings: [
            .linkedFramework("Foundation"), .linkedFramework("IOKit"), .linkedFramework("IOUSBHost"),
        ]),
        .executableTarget(name: "GuliKitUpdater", dependencies: ["NS58Core", "USBTransport", "FirmwareDownload", "FirmwareCatalog", "FatImageLab"],
            linkerSettings: [.linkedFramework("AccessoryAccess"), .linkedFramework("AppKit")]),
        .executableTarget(name: "GuliKitCLI", dependencies: ["NS58Core", "FirmwareDownload", "FirmwareCatalog"]),
        .testTarget(name: "FirmwareDownloadTests", dependencies: ["FirmwareDownload", "NS58Core"]),
        .testTarget(name: "NS58CoreTests", dependencies: ["NS58Core"]),
        .target(name: "USBTransportTestSupport", dependencies: ["USBTransport"],
            path: "Tests/USBTransportTestSupport", publicHeadersPath: "include",
            cSettings: [.unsafeFlags(["-fobjc-arc"])]),
        .testTarget(name: "USBTransportTests", dependencies: ["USBTransport", "USBTransportTestSupport"]),
        .testTarget(name: "AccessoryReproCoreTests", dependencies: ["AccessoryReproCore"]),
        .testTarget(name: "FirmwareCatalogTests", dependencies: ["FirmwareCatalog"]),
    ]
)
