import AppKit

let directory = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let pixels = size * scale
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let transform = NSAffineTransform()
    transform.scale(by: CGFloat(pixels) / 1024)
    transform.concat()
    let tile = NSBezierPath(
      roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 188, yRadius: 188)
    let sky = NSColor(srgbRed: 0.16, green: 0.7, blue: 1, alpha: 1)
    let blue = NSColor(srgbRed: 0.14, green: 0.21, blue: 0.79, alpha: 1)
    NSGradient(starting: sky, ending: blue)!.draw(in: tile, angle: -65)
    for (x, y) in [(331, 578), (512, 423), (693, 611)] {
      let rail = NSBezierPath(
        roundedRect: NSRect(x: x - 27, y: 287, width: 54, height: 450), xRadius: 27, yRadius: 27)
      NSColor.white.withAlphaComponent(0.48).setFill()
      rail.fill()
      NSColor.white.setFill()
      NSBezierPath(ovalIn: NSRect(x: x - 68, y: y - 68, width: 136, height: 136)).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    let suffix = scale == 2 ? "@2x" : ""
    let name = "icon_\(size)x\(size)\(suffix).png"
    try rep.representation(using: .png, properties: [:])!.write(
      to: directory.appendingPathComponent(name))
  }
}
