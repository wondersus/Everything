import AppKit
import UniformTypeIdentifiers

final class FileIcons {
  static let side: CGFloat = 19
  static let filePlaceholder = NSImage(systemSymbolName: "doc", accessibilityDescription: nil)
  static let folderPlaceholder = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
  private let cache = NSCache<NSString, NSImage>()
  private let queue = DispatchQueue(label: "everything.mac.icons", qos: .utility)
  private var pending = Set<String>()

  // Keys represent file types, not individual paths. Two scales of 19 pt
  // RGBA pixels cost about 7 KiB per type, before bitmap alignment.
  init() { cache.countLimit = 160 }

  func image(_ row: Row, offline: Bool, completion: @escaping () -> Void) -> NSImage? {
    let name = offline ? DisplayPath.name(row.path, offline: true) : row.path
    let ext = (name as NSString).pathExtension.lowercased()
    // Avoid asking IconServices to resolve any package contents or cloud badges.
    let pathIcon = !offline && row.path == "/"
    let app = row.is_directory && ext == "app"
    let key = pathIcon ? "path:/" : app ? "app" : (row.is_directory ? "folder" : "type:" + ext)
    if let cached = cache.object(forKey: key as NSString) { return cached }
    guard pending.count < 64, pending.insert(key).inserted else { return nil }
    queue.async { [weak self] in
      let image: NSImage
      if !pathIcon {
        let type: UTType = app ? .applicationBundle : row.is_directory ? .folder : (UTType(filenameExtension: ext) ?? .data)
        image = NSWorkspace.shared.icon(for: type)
      } else {
        image = NSWorkspace.shared.icon(forFile: row.path)
      }
      // An IconServices-backed image can request placeholders, locales and badges when an
      // NSImageView receives it. Bake the actual artwork on this queue before it reaches a cell.
      let ready = Self.rasterized(image) ?? image
      DispatchQueue.main.async {
        guard let self else { return }
        self.pending.remove(key)
        self.cache.setObject(ready, forKey: key as NSString)
        completion()
      }
    }
    return nil
  }

  private static func rasterized(_ source: NSImage) -> NSImage? {
    let size = NSSize(width: side, height: side)
    let result = NSImage(size: size)
    let sourceSize = source.size
    guard sourceSize.width > 0, sourceSize.height > 0 else { return nil }
    let factor = min(side / sourceSize.width, side / sourceSize.height)
    let width = sourceSize.width * factor, height = sourceSize.height * factor
    let target = CGRect(x: (side - width) / 2, y: (side - height) / 2, width: width, height: height)
    for scale in [1, 2] {
      let edge = Int(side) * scale
      guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: edge, pixelsHigh: edge,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0), let graphics = NSGraphicsContext(bitmapImageRep: bitmap)
      else { return nil }
      bitmap.size = size
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = graphics
      graphics.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
      graphics.imageInterpolation = .high
      source.draw(in: target, from: .zero, operation: .copy, fraction: 1)
      NSGraphicsContext.restoreGraphicsState()
      result.addRepresentation(bitmap)
    }
    return result
  }
}
