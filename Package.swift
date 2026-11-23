// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "iCrashDiag",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "iCrashDiag",
            path: "iCrashDiag",
            resources: [
                .copy("Resources/knowledge"),
                .copy("Resources/samples"),
                .process("Resources/en.lproj"),
                .process("Resources/fr.lproj"),
                .process("Resources/de.lproj"),
                .process("Resources/es.lproj"),
                .process("Resources/it.lproj"),
                .process("Resources/pt.lproj"),
                .process("Resources/nl.lproj"),
                .process("Resources/ja.lproj"),
                .process("Resources/ko.lproj"),
                .process("Resources/zh-Hans.lproj"),
                .process("Resources/ar.lproj"),
            ],
            linkerSettings: [
                .linkedFramework("IOKit"),
                // ScreenMirror: the iPhone's screen over USB (CoreMediaIO switch + AVCapture).
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreMediaIO"),
                .linkedFramework("CoreMedia"),
            ]
        ),
        .testTarget(
            name: "iCrashDiagTests",
            dependencies: ["iCrashDiag"],
            path: "Tests/iCrashDiagTests",
            // Plist test fixtures are read by path relative to #filePath (see Fixtures.swift),
            // not through a bundle: keep SwiftPM from warning about "unhandled" files.
            exclude: ["Fixtures"]
        ),
    ]
)
