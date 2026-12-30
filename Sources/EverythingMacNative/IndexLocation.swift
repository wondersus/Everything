import Foundation
import CNative

enum AppProfile {
  static let displayName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Everything"

  static func argument(_ name: String) -> String? {
    let args = CommandLine.arguments
    return args.firstIndex(of: name).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
  }

  static let directory: String = {
    let profile = argument("--profile")
      ?? ProcessInfo.processInfo.environment["EVERYTHING_PROFILE"]
      ?? ProcessInfo.processInfo.environment["WANXUN_PROFILE"]
    if let profile, !profile.isEmpty {
      return URL(fileURLWithPath: (profile as NSString).expandingTildeInPath).standardizedFileURL.path
    }
    let support = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
    let result = try? decode(cn_default_profile(support.path))
    return result?.root ?? support.appendingPathComponent("local.everything.finder").path
  }()
  static let index = directory + "/" + IndexLocation.filename
  static let preferences = URL(fileURLWithPath: directory + "/preferences.json")
}

enum IndexLocation {
  static let filename = "everything-mac.db"
  // Compatibility with EverythingMac versions that used the upstream Cardinal filename.
  static let legacyFilename = "cardinal.db"

  static func existingIndex(in directory: String) -> String {
    let root = URL(fileURLWithPath: directory, isDirectory: true)
    let current = root.appendingPathComponent(filename).path
    let legacy = root.appendingPathComponent(legacyFilename).path
    let files = FileManager.default
    return !files.fileExists(atPath: current) && files.fileExists(atPath: legacy) ? legacy : current
  }

  // Call only after taking the app instance lock. Snapshot and diagnostic modes never migrate.
  static func migrate(in directory: String) throws {
    let root = URL(fileURLWithPath: directory, isDirectory: true)
    let current = root.appendingPathComponent(filename)
    let legacy = root.appendingPathComponent(legacyFilename)
    let files = FileManager.default
    guard !files.fileExists(atPath: current.path), files.fileExists(atPath: legacy.path) else { return }
    try files.moveItem(at: legacy, to: current)
  }
}
