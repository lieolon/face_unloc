// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FaceUnlock",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "FaceUnlock", targets: ["FaceUnlock"]),
        .library(name: "FaceUnlockCore", targets: ["FaceUnlockCore"]),
    ],
    targets: [
        // Чистая логика без AppKit/AV/Vision: математика, решения, хранилище. Покрыта тестами.
        .target(
            name: "FaceUnlockCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // Приложение: строка меню, камера, Vision, CoreML, Keychain, ввод пароля.
        .executableTarget(
            name: "FaceUnlock",
            dependencies: ["FaceUnlockCore"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate", "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist", "-Xlinker", "Resources/Info.plist",
                ])
            ]
        ),
        .testTarget(
            name: "FaceUnlockCoreTests",
            dependencies: ["FaceUnlockCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
