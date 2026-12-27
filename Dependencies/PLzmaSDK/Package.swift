// swift-tools-version: 6.1

import PackageDescription

let package = Package(
    name: "PLzmaSDK",
    products: [
        .library(name: "PLzmaSDK", targets: ["PLzmaSDK"]),
        .library(name: "PLzmaSDK-Static", type: .static, targets: ["PLzmaSDK"]),
        .library(name: "PLzmaSDK-Dynamic", type: .dynamic, targets: ["PLzmaSDK"])
    ],
    targets: [
        // Apple platforms already compile PIC. Avoid unsafeFlags so Xcode can
        // depend on this package (versioned SPM rejects unsafe flags).
        .target(name: "libplzma",
                path: "src",
                cSettings: [
                    .define("LIBPLZMA_VERSION_BUILD", to: "1448"),
                    .define("LIBPLZMA_QOL_MT"),
                    .define("LIBPLZMA_QOL_ASM", .when(platforms: [.iOS, .macOS]))
                ],
                cxxSettings: [
                    .define("LIBPLZMA_VERSION_BUILD", to: "1448"),
                    .define("LIBPLZMA_QOL_MT"),
                    .define("LIBPLZMA_QOL_ASM", .when(platforms: [.iOS, .macOS]))
                ]),
        .target(name: "PLzmaSDK",
                dependencies: [
                    .target(name: "libplzma")
                ],
                path: "swift",
                resources: [
                    .copy("../resources/PrivacyInfo.xcprivacy")
                ])
    ],
    swiftLanguageModes: [.v5, .v6],
    cLanguageStandard: .c11,
    cxxLanguageStandard: .cxx11
)
