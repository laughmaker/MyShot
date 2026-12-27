import AppKit

func tile(_ name: String, _ length: Int, _ paint: () -> Void) throws {
    let size = NSSize(width: length, height: length)
    guard
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: length, pixelsHigh: length, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
        let gc = NSGraphicsContext(bitmapImageRep: rep)
    else { throw CocoaError(.fileWriteUnknown) }
    rep.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = gc
    paint()
    gc.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "assets/\(name).png"))
}
func glyph(_ name: String, _ rect: CGRect, weight: NSFont.Weight = .semibold) {
    guard let original = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { fatalError(name) }
    let config = NSImage.SymbolConfiguration(pointSize: rect.height, weight: weight).applying(
        .init(paletteColors: [.white]))
    let image = original.withSymbolConfiguration(config) ?? original
    let f = min(rect.width / image.size.width, rect.height / image.size.height)
    let w = image.size.width * f
    let h = image.size.height * f
    image.draw(in: CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h))
}
if !CommandLine.arguments.contains("--navigation") {
let icons = [
    ("capture", "viewfinder", 0x008cff), ("paint", "pencil.tip", 0xff9225), ("pin", "pin.fill", 0xef465a),
    ("video", "video.fill", 0x26b968), ("audio", "waveform", 0xf5474c), ("ocr", "text.viewfinder", 0x2485f6),
    ("translate", "translate", 0x6255de), ("general", "gearshape.fill", 0x888c95),
    ("history", "clock.arrow.circlepath", 0x00a8ba), ("help", "questionmark.circle", 0x248bfb),
    ("keys", "keyboard", 0x8170dc),
]
for (id, name, hex) in icons {
    try tile(id, 88) {
        let c = NSColor(
            srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
        let shape = NSBezierPath(roundedRect: NSRect(x: 1, y: 1, width: 86, height: 86), xRadius: 21, yRadius: 21)
        NSGradient(colors: [
            c.blended(withFraction: 0.29, of: .white)!, c, c.blended(withFraction: 0.12, of: .black)!,
        ])?.draw(in: shape, angle: -78)
        NSColor.white.withAlphaComponent(0.32).setStroke()
        shape.lineWidth = 2
        shape.stroke()
        glyph(name, CGRect(x: 12, y: 12, width: 64, height: 64), weight: .medium)
    }
}
try tile("AppIcon", 1024) {
    let bounds = CGRect(x: 72, y: 72, width: 880, height: 880)
    let base = NSBezierPath(roundedRect: bounds, xRadius: 210, yRadius: 210)
    NSGradient(colors: [
        NSColor(srgbRed: 0.18, green: 0.78, blue: 0.99, alpha: 1),
        NSColor(srgbRed: 0.02, green: 0.42, blue: 0.96, alpha: 1),
        NSColor(srgbRed: 0.18, green: 0.22, blue: 0.77, alpha: 1),
    ])?.draw(in: base, angle: -65)
    NSGraphicsContext.saveGraphicsState()
    base.addClip()
    let light = NSGradient(
        starting: NSColor.white.withAlphaComponent(0.34), ending: NSColor.white.withAlphaComponent(0))
    light?.draw(in: NSBezierPath(ovalIn: CGRect(x: -165, y: 406, width: 1250, height: 640)), angle: -60)
    NSGraphicsContext.restoreGraphicsState()
    base.lineWidth = 8
    NSColor.white.withAlphaComponent(0.32).setStroke()
    base.stroke()
    let shadow = NSShadow()
    shadow.shadowBlurRadius = 23
    shadow.shadowOffset = NSSize(width: 0, height: -14)
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.26)
    shadow.set()
    NSColor.white.setStroke()
    for x in [CGFloat(1), -1] {
        for y in [CGFloat(1), -1] {
            let corner = NSBezierPath()
            func point(_ a: CGFloat, _ b: CGFloat) -> CGPoint { CGPoint(x: 512 + a * x, y: 512 + b * y) }
            corner.move(to: point(144, 294))
            corner.line(to: point(218, 294))
            corner.curve(to: point(294, 218), controlPoint1: point(260, 294), controlPoint2: point(294, 260))
            corner.line(to: point(294, 144))
            corner.lineWidth = 42
            corner.lineCapStyle = .round
            corner.stroke()
        }
    }
    func lens(_ size: CGFloat, _ colors: [String], _ angle: CGFloat) {
        let shape = NSBezierPath(ovalIn: bounds.insetBy(dx: (880 - size) / 2, dy: (880 - size) / 2))
        let stops = colors.map { code -> NSColor in
            let hex = Int(code, radix: 16)!
            return NSColor(
                srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        NSGradient(colors: stops)?.draw(in: shape, angle: angle)
    }
    lens(424, ["FFFFFF", "BFEAFF", "FFFFFF"], -52)
    NSShadow().set()
    lens(346, ["187CDF", "052B97", "25CDFF"], -67)
    lens(278, ["40DBFF", "0757DE", "072A87"], -62)
    lens(199, ["060F47", "06358A", "02216A"], -55)
    light?.draw(in: NSBezierPath(ovalIn: CGRect(x: 392, y: 487, width: 241, height: 151)), angle: -65)
    NSColor.white.setFill()
    NSBezierPath(ovalIn: CGRect(x: 435, y: 535, width: 53, height: 53)).fill()
}

}
// Opaque template symbols in the NSH view layer take their tint from the active color scheme.
let templates = [
    ("area", "viewfinder"), ("quick", "bolt"), ("preset", "rectangle.dashed"),
    ("last", "arrow.counterclockwise"), ("under", "macwindow"), ("delay", "timer"),
    ("shell", "laptopcomputer"), ("paste", "pin"), ("library", "square.grid.2x2"), ("hide", "eye.slash"),
    ("record", "record.circle"), ("pause", "pause.circle"), ("ink", "pencil.tip"), ("audio", "waveform"),
    ("ocr", "text.viewfinder"), ("translate", "translate"), ("history", "clock.arrow.circlepath"),
    ("run", "play.fill"), ("more", "chevron.up.chevron.down"), ("next", "chevron.right"),
    ("check", "checkmark"), ("stop", "stop.fill"), ("shield", "lock.shield"), ("folder", "folder"),
]
try FileManager.default.createDirectory(atPath: "assets/symbols", withIntermediateDirectories: true)
let navigation = [("gear","gearshape"),("learn","questionmark.circle"),("picker","eyedropper"),("movie","video"),("sidebar","sidebar.left"),("search","magnifyingglass"),("clear","xmark.circle.fill"),("handle","line.3.horizontal"),("quit","power"),("up","chevron.up"),("down","chevron.down"),("command","ellipsis.circle"),("arrange","slider.horizontal.3")]
for (key, symbol) in (CommandLine.arguments.contains("--navigation") ? navigation : templates + navigation) {
    try tile("symbols/" + key, 72) { glyph(symbol, CGRect(x: 0, y: 0, width: 72, height: 72), weight: .medium) }
}
