// swift-tools-version: 6.2
import PackageDescription
let package = Package(
    name: "VorkursCore",
    platforms: [.macOS("27.0")],
    products: [.library(name: "VorkursCore", targets: ["VorkursCore"]), .library(name: "VorkursArrivalInbox", targets: ["VorkursArrivalInbox"])],
    dependencies: [
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", exact: "0.12.1"),
        .package(url: "https://github.com/hummingbird-project/hummingbird.git", exact: "2.29.0")
    ],
    targets: [
        .systemLibrary(name: "CSQLite", pkgConfig: "sqlite3"),
        .target(name: "VorkursArrivalInbox", dependencies: ["CSQLite"]),
        .testTarget(name: "VorkursArrivalInboxTests", dependencies: ["VorkursArrivalInbox"]),
        .target(name: "VorkursCore", dependencies: ["CSQLite", "VorkursArrivalInbox", .product(name: "MCP", package: "swift-sdk"), .product(name: "Hummingbird", package: "hummingbird")], resources: [.copy("Mail/Mail.applescript"), .copy("Automation/Notes.applescript"), .copy("Automation/Things.applescript")]),
        .testTarget(name: "VorkursCoreTests", dependencies: ["VorkursCore"])
    ]
)
