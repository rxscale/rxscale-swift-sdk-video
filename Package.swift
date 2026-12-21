// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RxScalePatientVideo",
    defaultLocalization: "en",
    platforms: [
        .iOS(.v16),
    ],
    products: [
        .library(name: "RxScaleVideo", targets: ["RxScaleVideo"]),
    ],
    dependencies: [
        .package(url: "https://github.com/rxscale/rxscale-swift-sdk.git", exact: "0.1.0"),
        // The Jitsi Meet SDK 13.3.3, Lite build (no third-party SDKs). Jitsi publishes the Lite build
        // of a version under its "-lite" tag.
        .package(url: "https://github.com/jitsi/jitsi-meet-ios-sdk-releases.git", exact: "13.3.3-lite"),
    ],
    targets: [
        .target(
            name: "RxScaleVideo",
            dependencies: [
                .product(name: "RxScaleCore", package: "rxscale-swift-sdk"),
                .product(name: "RxScaleUI", package: "rxscale-swift-sdk"),
                .product(name: "JitsiMeetSDKLite", package: "jitsi-meet-ios-sdk-releases"),
            ],
            // The texts, and the privacy manifest: the data the target sends to the RxScale API.
            resources: [.process("Resources"), .copy("PrivacyInfo.xcprivacy")]
        ),
        .testTarget(
            name: "RxScaleVideoTests",
            dependencies: [
                "RxScaleVideo",
                .product(name: "RxScaleCore", package: "rxscale-swift-sdk"),
                .product(name: "RxScaleUI", package: "rxscale-swift-sdk"),
                // The adapter tests use the video SDK's types.
                .product(name: "JitsiMeetSDKLite", package: "jitsi-meet-ios-sdk-releases"),
            ],
            resources: [.copy("Resources/conformance")]
        ),
    ],
    // Swift 6 tools (Xcode 16 or later); the code is in the Swift 5 language mode.
    swiftLanguageModes: [.v5]
)
