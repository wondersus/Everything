import AppKit

/// Sample foreground strokes and adjacent background from the composited, window-only screenshot.
@MainActor enum SearchInkCheck {
  static func contrast(_ field: NSView, window: NSWindow, png: URL) throws -> Double {
    guard let source = CGImageSourceCreateWithURL(png as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else { throw messageError("窗口图像缺失") }
    let scale = CGFloat(image.width) / window.frame.width
    let rect = field.convert(field.bounds, to: nil)
    let crop = CGRect(
      x: (rect.minX + 2) * scale, y: CGFloat(image.height) - rect.maxY * scale,
      width: min(145, rect.width - 4) * scale, height: rect.height * scale
    ).integral
    guard let region = image.cropping(to: crop) else { throw messageError("无法定位搜索文字") }
    let bitmap = NSBitmapImageRep(cgImage: region)
    func linear(_ v: CGFloat) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
    var samples: [Double] = []
    for y in 0..<bitmap.pixelsHigh {
      for x in stride(from: 0, to: bitmap.pixelsWide, by: 2) {
        guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
        samples.append(
          0.2126 * linear(c.redComponent) + 0.7152 * linear(c.greenComponent) + 0.0722
            * linear(c.blueComponent))
      }
    }
    guard samples.count > 100 else { throw messageError("搜索文字采样不足") }
    samples.sort()
    return (samples[samples.count * 98 / 100] + 0.05) / (samples[samples.count * 2 / 100] + 0.05)
  }
}
