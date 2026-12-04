// swift-tools-version: 6.0
import PackageDescription
let package = Package(
  name: "Everything",
  platforms: [.macOS("27.0")],
  products: [.executable(name: "Everything", targets: ["Everything"])],
  targets: [
    .systemLibrary(name: "CNative"),
    .executableTarget(name: "Everything", dependencies: ["CNative"], path: "Sources/EverythingMacNative",
      linkerSettings: [.linkedLibrary("everything_native"), .linkedFramework("CoreServices"),
        .linkedFramework("CoreFoundation"), .linkedFramework("Security"), .linkedLibrary("iconv"), .linkedLibrary("resolv")])
  ],
  swiftLanguageModes: [.v5]
)
