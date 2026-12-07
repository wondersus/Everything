import CNative
import Foundation
import Security

enum PersonalFolder: UInt8, CaseIterable, Hashable, Identifiable {
  case desktop, documents, downloads
  var id: UInt8 { rawValue }
  var key: String {
    switch self {
    case .desktop: return "Desktop"
    case .documents: return "Documents"
    case .downloads: return "Downloads"
    }
  }
  var title: String {
    switch self {
    case .desktop: return "桌面"
    case .documents: return "文稿"
    case .downloads: return "下载"
    }
  }

  /// Identify a standard directory named in a path query without opening it.
  static func addressed(in query: String, directory: String) -> Self? {
    var text = (directory.isEmpty ? query : directory).trimmingCharacters(in: .whitespacesAndNewlines)
    for prefix in ["path:", "parent:", "infolder:"] where text.lowercased().hasPrefix(prefix) {
      text = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
      break
    }
    text = text.trimmingCharacters(in: CharacterSet(charactersIn: "\"")).lowercased()
    let home = NSHomeDirectory().lowercased()
    return allCases.first { folder in
      let name = folder.key.lowercased()
      return [name, "~/" + name, home + "/" + name].contains { path in
        text.hasPrefix(path + "/") || (!directory.isEmpty && text == path)
      }
    }
  }
}

enum PersonalFolderAccess {
  private static var record: URL {
    URL(fileURLWithPath: AppProfile.directory + "/local-folder-access.json")
  }

  private static let signingIdentity: String? = {
    var code: SecCode?
    var staticCode: SecStaticCode?
    var information: CFDictionary?
    guard SecCodeCopySelf(SecCSFlags(), &code) == errSecSuccess, let code,
      SecCodeCopyStaticCode(code, SecCSFlags(), &staticCode) == errSecSuccess, let staticCode,
      SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
      let fields = information as? [String: Any],
      let codeHash = fields[kSecCodeInfoUnique as String] as? Data, !codeHash.isEmpty
    else { return nil }
    return codeHash.map { String(format: "%02x", $0) }.joined()
  }()

  private static func saved() -> [String: String] {
    guard let data = try? Data(contentsOf: record) else { return [:] }
    return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
  }

  /// A relocated or newly signed app waits for another explicit selection.
  static func confirmedMask() -> UInt8 {
    let choices = saved()
    guard !choices.isEmpty, let signingIdentity else { return 0 }
    return PersonalFolder.allCases.reduce(into: 0) { mask, folder in
      if choices[folder.key] == signingIdentity { mask |= 1 << folder.rawValue }
    }
  }

  /// Call only from a user action. This is the single place that can invoke the
  /// system permission dialog for a folder that was absent at startup.
  static func request(_ folder: PersonalFolder, completion: @escaping (Result<Void, Error>) -> Void) {
    DispatchQueue.global(qos: .userInitiated).async {
      let result = Result {
        try check(cn_request_personal_folder(folder.rawValue), folder: folder)
        guard let signingIdentity else { throw messageError("无法确认当前安装的签名，请从「应用程序」打开 Everything。") }
        var choices = saved()
        choices[folder.key] = signingIdentity
        try JSONEncoder().encode(choices).write(to: record, options: .atomic)
      }
      DispatchQueue.main.async { completion(result) }
    }
  }

  static func activate(_ folder: PersonalFolder) throws {
    try check(cn_activate_personal_folder(folder.rawValue), folder: folder)
  }

  private static func check(_ status: Int32, folder: PersonalFolder) throws {
    switch status {
    case 0: return
    case 1: throw messageError("\(folder.title)目录不存在。")
    case 2: throw messageError("\(folder.title)已重定向或由云端同步。")
    default: throw messageError("macOS 未允许访问\(folder.title)。请在系统的「文件与文件夹」权限中查看 Everything。")
    }
  }
}
