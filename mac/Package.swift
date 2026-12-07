// swift-tools-version:5.10
import PackageDescription

// Faro para macOS: mismo contrato que la versión de Windows (src/), mismos comandos y mismo protocolo.
let package = Package(
    name: "Faro",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "faro", targets: ["faro"]),
        .executable(name: "FaroDaemon", targets: ["FaroDaemon"]),
    ],
    targets: [
        .target(name: "FaroKit"),
        .executableTarget(name: "faro", dependencies: ["FaroKit"]),
        .executableTarget(name: "FaroDaemon", dependencies: ["FaroKit"]),
    ]
)
