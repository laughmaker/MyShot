import AppKit
import CoreImage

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

// Keep the approved PNG shared with Windows and Linux. Render each Mac size directly
// from that master so the pencil and cap stay separate at Finder's smallest sizes.
func makeAppIcon() throws {
    let data = try Data(contentsOf: URL(fileURLWithPath: "../desktop/AppIcon.png"))
    guard let image = CIImage(data: data), image.extent.size == CGSize(width: 1024, height: 1024),
        let rgb = CGColorSpace(name: CGColorSpace.sRGB)
    else { throw CocoaError(.fileReadCorruptFile) }
    try data.write(to: URL(fileURLWithPath: "assets/AppIcon.png"), options: .atomic)
    let folder = URL(fileURLWithPath: ".nsh/AppIcon.iconset", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let context = CIContext(options: [.workingColorSpace: rgb, .useSoftwareRenderer: true])
    for size in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let pixels = size * scale
            let suffix = scale == 2 ? "@2x" : ""
            let file = folder.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
            if pixels == 1024 {
                try data.write(to: file, options: .atomic)
                continue
            }
            let reduced = image.applyingFilter("CILanczosScaleTransform", parameters: [
                kCIInputScaleKey: CGFloat(pixels) / image.extent.width, kCIInputAspectRatioKey: 1.0,
            ]).cropped(to: CGRect(x: 0, y: 0, width: pixels, height: pixels))
            try context.writePNGRepresentation(of: reduced, to: file, format: .RGBA8, colorSpace: rgb)
        }
    }
}

if !CommandLine.arguments.contains("--navigation") {
try makeAppIcon()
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
