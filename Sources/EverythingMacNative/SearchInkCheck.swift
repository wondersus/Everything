import AppKit

/// Read the composited pixels in window coordinates. Bitmap row zero is the top of the image.
@available(macOS 14, *)
@MainActor enum SearchInkCheck {
  struct Sample {
    let contrast: Double
    let top: CGFloat
    let bottom: CGFloat
    let trailingEdge: CGFloat
    var offset: CGFloat { (top - bottom) / 2 }
  }

  static func measure(_ host: QueryInputView, window: NSWindow, png: URL) throws -> Sample {
    guard let source = CGImageSourceCreateWithURL(png as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else { throw messageError("窗口图像缺失") }
    let scale = CGFloat(image.width) / window.frame.width
    let control = host.convert(host.bounds, to: nil)
    let field = host.editor.convert(host.editor.bounds, to: nil)
    let topEdge = CGFloat(image.height) - control.maxY * scale
    let crop = CGRect(
      x: (field.minX - 5) * scale, y: topEdge,
      width: min(151, field.width) * scale, height: control.height * scale
    ).integral
    guard let region = image.cropping(to: crop),
      let space = CGColorSpace(name: CGColorSpace.sRGB)
    else { throw messageError("无法定位搜索文字") }
    let width = region.width, height = region.height
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    try pixels.withUnsafeMutableBytes { buffer in
      guard let context = CGContext(
        data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
        bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { throw messageError("无法读取窗口像素") }
      context.draw(region, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    let linear = (0...255).map { byte -> Double in
      let value = Double(byte) / 255
      return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }
    func luma(_ x: Int, _ y: Int) -> Double {
      let i = 4 * (width * y + x)
      return 0.2126 * linear[Int(pixels[i])] + 0.7152 * linear[Int(pixels[i + 1])]
        + 0.0722 * linear[Int(pixels[i + 2])]
    }
    let inset = Int(4 * scale)
    guard width > Int(11 * scale), height > 2 * inset else { throw messageError("搜索输入区域过小") }
    var rows: [Int] = [], contrasts: [Double] = []
    var lastInkX = 0
    for y in inset..<(height - inset) {
      // The gutter is on the same glass and the same scanline as the glyphs.
      let background = luma(Int(2 * scale), y)
      var strokes = 0
      for x in Int(10 * scale)..<width {
        let value = luma(x, y)
        let contrast = (max(value, background) + 0.05) / (min(value, background) + 0.05)
        if contrast >= 2.4 {
          strokes += 1
          contrasts.append(contrast)
          lastInkX = max(lastInkX, x)
        }
      }
      // A blinking insertion point or an isolated antialiased pixel cannot define a text edge.
      if strokes >= max(3, Int(2 * scale)) { rows.append(y) }
    }
    guard let first = rows.first, let last = rows.last, last > first, contrasts.count >= 20
    else { throw messageError("未找到可测量的搜索文字笔画") }
    contrasts.sort()
    let top = (crop.minY + CGFloat(first) - topEdge) / scale
    let bottom = control.height - (crop.minY + CGFloat(last + 1) - topEdge) / scale
    let trailingEdge = (crop.minX + CGFloat(lastInkX + 1)) / scale - field.minX
    return Sample(contrast: contrasts[contrasts.count * 9 / 10], top: top, bottom: bottom,
                  trailingEdge: trailingEdge)
  }
}
