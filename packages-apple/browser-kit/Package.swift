// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BrowserKit",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [
        .library(name: "BrowserCore", targets: ["BrowserCore"]),
        .library(name: "Suggest", targets: ["Suggest"]),
        .library(name: "BrowserEngine", targets: ["BrowserEngine"]),
        .library(name: "WebKitEngine", targets: ["WebKitEngine"]),
        .library(name: "Extensibility", targets: ["Extensibility"]),
    ],
    dependencies: [
        .package(url: "https://github.com/vezham/vx-apple-pkgs.git", exact: "27.5.0"),
    ],
    targets: [
        // Pure Swift + Foundation. No UIKit/WebKit so it can be unit-tested anywhere.
        .target(
            name: "Suggest",
            dependencies: [.product(name: "VxCommands", package: "vx-apple-pkgs")],
            resources: [.copy("Resources/seed-sites.json")]
        ),
        .testTarget(name: "SuggestTests", dependencies: ["Suggest"]),

        // WebKit + models. Depends on Suggest for the history/favourites stores it feeds.
        .target(
            name: "BrowserCore",
            dependencies: [
                "Suggest",
                .product(name: "VxUI", package: "vx-apple-pkgs"),
                .product(name: "VxCommands", package: "vx-apple-pkgs"),
                .product(name: "VxSync", package: "vx-apple-pkgs"),
                .product(name: "VxMarkup", package: "vx-apple-pkgs"),
                .product(name: "VxShare", package: "vx-apple-pkgs"),
            ],
            resources: [
                .copy("Resources/blocklist.json"),
                .copy("Resources/css-overview.js"),
                .copy("Resources/autoconsent.js"),
                .copy("Resources/autoconsent-frames.js"),
                .copy("Resources/autoconsent-LICENSE.txt"),
                .copy("Resources/Readability.js"),
                .copy("Resources/Readability-LICENSE.txt"),
            ]
        ),
        .testTarget(name: "BrowserCoreTests", dependencies: ["BrowserCore"]),

        // The engine-neutral page API the Mac app is written against. No WebKit here, so a
        // Chromium (CEF) engine can sit beside WebKit later. See Apple Docs under /docs/ark/engines.
        .target(name: "BrowserEngine"),

        // WKWebView behind BrowserEngine. macOS for now; iOS still uses BrowserCore's TabSession.
        .target(
            name: "WebKitEngine",
            dependencies: ["BrowserEngine", "BrowserCore"],
            resources: [.copy("Resources/dark-pages.js"), .copy("Resources/dark-pages-LICENSE.txt"), .copy("Resources/extension-compat.js"), .copy("Resources/extension-storage-guard.js"), .copy("Resources/extension-diagnostics.js"), .copy("Resources/external-message.js"),
                        .copy("Resources/call-audio.js"), .copy("Resources/call-audio-apm.wasm")]
        ),
        .testTarget(name: "WebKitEngineTests", dependencies: ["WebKitEngine", "BrowserEngine"]),

        // Extensions, plugins, Margin notes and the agent (MCP) toolbox. Foundation only, no
        // engine, so it's testable on its own. See Apple Docs under /docs/ark/extensibility.
        .target(name: "Extensibility"),
        .testTarget(name: "ExtensibilityTests", dependencies: ["Extensibility"]),
    ]
)
