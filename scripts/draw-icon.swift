import AppKit

// Core Graphics artwork in a 1024-point design space. Draw each icon size independently.
let destination = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
  CGColor(srgbRed: r, green: g, blue: b, alpha: a)
}
for points in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let pixels = points * scale
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let c = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: CGFloat(pixels)/1024, y: CGFloat(pixels)/1024)
    let tile = CGRect(x: 78, y: 78, width: 868, height: 868)
    let squircle = CGPath(roundedRect: tile, cornerWidth: 206, cornerHeight: 206, transform: nil)
    c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -13), blur: 28, color: rgb(0.20,0.09,0.03,0.30))
    c.setFillColor(rgb(0.87,0.45,0.11)); c.addPath(squircle); c.fillPath(); c.restoreGState()
    c.addPath(squircle); c.clip()
    let bg = CGGradient(colorsSpace: space, colors: [rgb(1,0.83,0.39),rgb(0.98,0.55,0.16),rgb(0.70,0.26,0.075)] as CFArray,
      locations: [0,0.52,1])!
    c.drawLinearGradient(bg,start:CGPoint(x:140,y:960),end:CGPoint(x:850,y:46),options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
    let center = CGPoint(x:512,y:515)
    for diameter in [778, 693, 613] {
      let d=CGFloat(diameter)
      c.setStrokeColor(rgb(1,0.94,0.73,0.18)); c.setLineWidth(3)
      c.strokeEllipse(in:CGRect(x:center.x-d/2,y:center.y-d/2,width:d,height:d))
    }
    c.saveGState()
    c.setShadow(offset: CGSize(width:0,height:-11),blur:15,color:rgb(0.41,0.16,0.02,0.4))
    c.setStrokeColor(rgb(1,0.97,0.86)); c.setLineCap(.round); c.setLineWidth(43)
    c.strokeEllipse(in:CGRect(x:283,y:286,width:458,height:458))
    for (x,y,dx,dy) in [(512,770,0,-81),(512,258,0,81),(256,515,81,0),(768,515,-81,0)] {
      c.move(to:CGPoint(x:x,y:y)); c.addLine(to:CGPoint(x:x+dx,y:y+dy)); c.strokePath()
    }
    c.setFillColor(rgb(1,0.98,0.91));c.fillEllipse(in:CGRect(x:474,y:477,width:76,height:76));c.restoreGState()
    let rep=NSBitmapImageRep(cgImage:c.makeImage()!)
    let filename="icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
    try rep.representation(using:.png,properties:[:])!.write(to:destination.appendingPathComponent(filename))
  }
}
