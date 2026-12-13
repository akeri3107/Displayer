// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Displayer",
    platforms: [.macOS("27.2")],
    products: [
        .executable(name: "Displayer", targets: ["DisplayerApp"]),
    ],
    targets: [
        .target(name: "DiagnosticsCore"),
        .target(name: "PrivateDisplayBackend", dependencies: ["DiagnosticsCore"]),
        .target(name: "InputConfiguration", dependencies: ["DiagnosticsCore"]),
        .target(name: "InputSwitchCore", dependencies: ["DiagnosticsCore", "InputConfiguration"]),
        .target(name: "PrivateInputSwitchBackend", dependencies: ["DiagnosticsCore", "InputConfiguration", "InputSwitchCore", "PrivateDisplayBackend"]),
        .target(name: "DisplayAppCore", dependencies: ["DiagnosticsCore", "InputConfiguration", "InputSwitchCore"]),
        .target(name: "DisplayAppServices", dependencies: ["PrivateDisplayBackend", "DisplayAppCore", "DiagnosticsCore", "InputConfiguration", "InputSwitchCore", "PrivateInputSwitchBackend"]),
        .executableTarget(name: "DisplayerApp", dependencies: ["DisplayAppCore", "DisplayAppServices", "DiagnosticsCore", "InputConfiguration", "InputSwitchCore"]),
    ],
    swiftLanguageModes: [.v6]
)
