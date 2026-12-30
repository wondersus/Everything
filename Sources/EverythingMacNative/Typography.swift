import AppKit
import CoreText
import SwiftUI

enum BrandFace: String, CaseIterable {
  case regular = "Regular"
  case medium = "Medium"
  case bold = "Bold"
  var postScriptName: String { "SmartisanCompactCNS-" + rawValue }
}

// In an unattended session SwiftUI can omit its accessibility tree until a
// client attaches. Window inspections need the same real elements as VoiceOver.
private let inspectAccessibility = CommandLine.arguments.contains {
  $0 == "--ui-check" || $0 == "--feature-check"
}

enum BrandType {
  static func register() {
    for face in BrandFace.allCases {
      guard
        let url = Bundle.main.url(
          forResource: "Smartisan_Compact-" + face.rawValue,
          withExtension: "ttf", subdirectory: "Fonts")
      else { continue }
      CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }
  }

  static let availableFaces = Set(BrandFace.allCases.compactMap { face in
    NSFont(name: face.postScriptName, size: 14) == nil ? nil : face.postScriptName
  })

  static func native(_ size: CGFloat, _ face: BrandFace = .regular) -> NSFont {
    NSFont(name: face.postScriptName, size: size)
      ?? NSFont.systemFont(
        ofSize: size, weight: face == .bold ? .bold : face == .medium ? .medium : .regular)
  }

  static func font(
    _ size: CGFloat, _ face: BrandFace = .regular, relativeTo style: Font.TextStyle = .body
  ) -> Font {
    if availableFaces.contains(face.postScriptName) {
      return .custom(face.postScriptName, size: size, relativeTo: style)
    }
    return .system(size: size, weight: face == .bold ? .bold : face == .medium ? .medium : .regular)
  }

  // Match the two Chinese glyphs to the visible artwork inside the padded icon.
  static func wordmarkSize(iconSize: CGFloat, standard: CGFloat) -> CGFloat {
    AppProfile.displayName.count == 2 ? (iconSize * 0.86).rounded() : standard
  }

  static let body = font(14)
  static let strong = font(14, .medium)
  static let caption = font(12, .regular, relativeTo: .caption)
  static let captionStrong = font(12, .medium, relativeTo: .caption)
  static let title = font(28, .bold, relativeTo: .title)
  static let panel = font(21, .bold, relativeTo: .title2)
  static let heading = font(16, .medium, relativeTo: .headline)
  @available(macOS 12, *)
  static let accent = Color(
    nsColor: NSColor(name: "EverythingOrange") { appearance in
      if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
        return NSColor(srgbRed: 1.0, green: 0.71, blue: 0.39, alpha: 1)
      }
      return NSColor(srgbRed: 0.56, green: 0.26, blue: 0.075, alpha: 1)
    })

  // Preserve the font's built-in Chinese advances. Add leading only for multiline passages.
  static let bodyLeading = max(0, 20 - NSLayoutManager().defaultLineHeight(for: native(14)))
}

@available(macOS 14, *)
extension View {
  func everythingTypography() -> some View {
    font(BrandType.body).tracking(0).lineSpacing(BrandType.bodyLeading)
      .transformEnvironment(\.accessibilityEnabled) { enabled in
        if inspectAccessibility { enabled = true }
      }
  }
}
