import Foundation

/// Keep foreign EFU spelling intact. A backslash is a valid character in a local Mac filename.
enum DisplayPath {
  static func name(_ path: String, offline: Bool) -> String {
    if offline { return parts(path, offline: true).name }
    return path == "/" ? "/" : (path as NSString).lastPathComponent
  }

  static func parent(_ path: String, offline: Bool) -> String {
    if offline { return parts(path, offline: true).parent }
    return path == "/" ? "/" : (path as NSString).deletingLastPathComponent
  }

  static func parts(_ path: String, offline: Bool) -> (name: String, parent: String) {
    if offline, path.hasPrefix(#"\\"#) || path.dropFirst().hasPrefix(#":\"#),
      let slash = path.lastIndex(of: "\\")
    {
      let name = String(path[path.index(after: slash)...])
      let prefix = String(path[..<slash])
      return (name.isEmpty ? path : name, prefix.hasSuffix(":") ? prefix + "\\" : prefix)
    }
    return (name(path, offline: false), parent(path, offline: false))
  }

  static func readable(_ parent: String, root: String, offline: Bool) -> String {
    guard !offline else { return parent }
    if root != "/", !root.isEmpty, parent == root || parent.hasPrefix(root + "/") {
      return (root as NSString).lastPathComponent + String(parent.dropFirst(root.count))
    }
    return (parent as NSString).abbreviatingWithTildeInPath
  }
}
