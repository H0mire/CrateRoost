import AppKit

// Render a crate with an open lid at each native icon size.
let output = URL(fileURLWithPath: CommandLine.arguments[1])
for size in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let pixels = size * scale
    let image = NSImage(size: NSSize(width: pixels, height: pixels))
    image.lockFocus()
    let transform = NSAffineTransform()
    transform.scale(by: CGFloat(pixels) / 1024)
    transform.concat()
    let panel = NSBezierPath(
      roundedRect: NSRect(x: 70, y: 70, width: 884, height: 884), xRadius: 195, yRadius: 195)
    NSGradient(
      starting: NSColor(srgbRed: 0.11, green: 0.25, blue: 0.27, alpha: 1),
      ending: NSColor(srgbRed: 0.19, green: 0.50, blue: 0.46, alpha: 1))!.draw(in: panel, angle: 62)
    func face(_ vertices: [(Int, Int)], _ color: NSColor) {
      let path = NSBezierPath()
      for (index, point) in vertices.enumerated() {
        let p = NSPoint(x: point.0, y: point.1)
        if index == 0 { path.move(to: p) } else { path.line(to: p) }
      }
      path.close()
      color.setFill()
      path.fill()
    }
    let ivory = NSColor(srgbRed: 0.96, green: 0.92, blue: 0.77, alpha: 1)
    let mint = NSColor(srgbRed: 0.55, green: 0.79, blue: 0.70, alpha: 1)
    face([(238, 559), (495, 453), (495, 226), (238, 343)], ivory)
    face([(520, 453), (786, 566), (786, 343), (520, 226)], mint)
    face(
      [(238, 596), (509, 710), (786, 598), (508, 484)],
      NSColor(srgbRed: 0.08, green: 0.22, blue: 0.22, alpha: 1))
    face([(260, 671), (511, 784), (758, 682), (505, 570)], ivory)
    image.unlockFocus()
    let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
    let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
    try bitmap.representation(using: .png, properties: [:])!.write(
      to: output.appendingPathComponent(name))
  }
}
