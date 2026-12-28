import AppKit
import CoreImage
import UniformTypeIdentifiers
import Vision

let engine = Engine.shared
var prefs: Preferences { engine.preferences }
let ciContext = CIContext(options: [.cacheIntermediates: false])
func raster(_ size: CGSize, scale: CGFloat = 1, paint: () -> Void) -> CGImage? {
    let w = Int((size.width * scale).rounded())
    let h = Int((size.height * scale).rounded())
    guard w > 0, h > 0, w <= 65535, h <= 65535, w * h <= 145_000_000,
        let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    ctx.scaleBy(x: scale, y: scale)
    ctx.interpolationQuality = .high
    paint()
    return ctx.makeImage()
}
func draw(_ image: CGImage, in rect: CGRect) { NSGraphicsContext.current?.cgContext.draw(image, in: rect) }
func fill(_ rect: CGRect, _ color: NSColor, _ radius: CGFloat = 0) {
    color.setFill()
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
}
func stroke(_ rect: CGRect, _ color: NSColor, _ width: CGFloat = 1, _ radius: CGFloat = 0) {
    let p = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    color.setStroke()
    p.lineWidth = width
    p.stroke()
}
func printAt(_ s: String, _ p: CGPoint, _ size: CGFloat = 12, _ color: NSColor = .white, bold: Bool = false) {
    (s as NSString).draw(
        at: p,
        withAttributes: [
            .font: NSFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular),
            .foregroundColor: color,
        ])
}
extension NSColor {
    convenience init(code: String) {
        let v = Int(code.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0xff3b30
        self.init(
            srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255,
            blue: CGFloat(v & 255) / 255,
            alpha: 1)
    }
}
extension CGImage {
    var dimensions: CGSize { CGSize(width: width, height: height) }
    // NSBitmapImageRep.colorAt can relabel sRGB samples as device RGB. Render in a tagged space before converting to the requested profile.
    func pixel(at point: CGPoint, in frame: CGRect) -> NSColor {
        let x = min(width - 1, max(0, Int((point.x - frame.minX) * CGFloat(width) / frame.width)))
        let y = min(height - 1, max(0, Int((frame.maxY - point.y) * CGFloat(height) / frame.height)))
        guard let tile = cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) else { return .black }
        let original =
            colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard
            let context = CGContext(
                data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: original,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            ),
            let bytes = context.data?.assumingMemoryBound(to: UInt8.self)
        else { return .black }
        context.draw(tile, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let a = CGFloat(max(1, bytes[3]))
        let rgb = [CGFloat(bytes[0]) / a, CGFloat(bytes[1]) / a, CGFloat(bytes[2]) / a, 1]
        guard let encoded = CGColor(colorSpace: original, components: rgb),
            let color = NSColor(cgColor: encoded)
        else { return .black }
        return color
    }
    func section(_ rect: CGRect, in frame: CGRect) -> CGImage? {
        let x = CGFloat(width) / frame.width
        let y = CGFloat(height) / frame.height
        let crop = CGRect(
            x: (rect.minX - frame.minX) * x, y: (frame.maxY - rect.maxY) * y, width: rect.width * x,
            height: rect.height * y
        ).integral.intersection(CGRect(origin: .zero, size: dimensions))
        return crop.isEmpty ? nil : cropping(to: crop)
    }
    func resized(_ size: CGSize) -> CGImage? {
        raster(size) { draw(self, in: CGRect(origin: .zero, size: size)) }
    }
    func outputImage(forClipboard: Bool, pixelScale: CGFloat) -> CGImage {
        let fileQuality = prefs.text("scale", "高清")
        let quality = forClipboard ? prefs.text("copyScale", fileQuality) : fileQuality
        guard pixelScale > 1, quality == "标清" else { return self }
        let size = CGSize(
            width: max(1, CGFloat(width) / pixelScale), height: max(1, CGFloat(height) / pixelScale))
        return resized(size) ?? self
    }
    func encoded(_ format: String) throws -> Data {
        let type: UTType =
            switch format.uppercased() {
            case "JPG", "JPEG": .jpeg
            case "HEIC": .heic
            case "TIFF", "TIF": .tiff
            default: .png
            }
        let bytes = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(bytes, type.identifier as CFString, 1, nil) else {
            throw ShotError("系统不支持 \(format) 输出。")
        }
        CGImageDestinationAddImage(
            dest, self,
            [
                kCGImageDestinationLossyCompressionQuality: 0.96,
                kCGImageDestinationBackgroundColor: NSColor.white.cgColor,
            ] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw ShotError("无法编码 \(format) 图片，请尝试其他格式。") }
        return bytes as Data
    }
    func framed(_ model: String) -> CGImage? {
        DeviceFrame.find(model).compose(self)
    }
    func decorate(_ scale: CGFloat, radiusOverride: CGFloat? = nil) -> CGImage {
        let radius = (radiusOverride ?? (prefs.flag("rounded") ? prefs.number("radius", 18) : 0)) * scale
        let shadow = prefs.flag("shadow") ? prefs.number("shadowSize", 18) * scale : 0
        if radius == 0 && shadow == 0 { return self }
        let pad = ceil(shadow * 1.75)
        let rect = CGRect(x: pad, y: pad, width: CGFloat(width), height: CGFloat(height))
        return raster(CGSize(width: rect.width + pad * 2, height: rect.height + pad * 2)) {
            let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
            if shadow > 0 {
                NSGraphicsContext.saveGraphicsState()
                let s = NSShadow()
                s.shadowBlurRadius = shadow
                s.shadowOffset = CGSize(width: 0, height: -shadow / 3)
                s.shadowColor = (prefs.text("shadowColor") == "白色" ? NSColor.white : NSColor.black)
                    .withAlphaComponent(0.45)
                s.set()
                NSColor.black.setFill()
                path.fill()
                NSGraphicsContext.restoreGraphicsState()
            }
            path.addClip()
            draw(self, in: rect)
        } ?? self
    }
}
struct Sample {
    let rgb: String, hex: String, custom: String, color: NSColor
    init(color value: NSColor) {
        let space: NSColorSpace =
            switch prefs.text("profile") {
            case "Display P3": .displayP3
            case "Adobe RGB": .adobeRGB1998
            case "普通 RGB": .genericRGB
            case "原生": .deviceRGB
            default: .sRGB
            }
        let c = value.usingColorSpace(space) ?? .black
        color = c
        let comp = [c.redComponent, c.greenComponent, c.blueComponent].map {
            min(255, max(0, Int(($0 * 255).rounded())))
        }
        rgb = comp.map(String.init).joined(separator: ", ")
        hex =
            (prefs.flag("hash", true) ? "#" : "") + String(format: "%02X%02X%02X", comp[0], comp[1], comp[2])
        custom = prefs.text("customColor", "rgb({r}, {g}, {b})").replacingOccurrences(
            of: "{r}", with: String(comp[0])
        ).replacingOccurrences(of: "{g}", with: String(comp[1])).replacingOccurrences(
            of: "{b}", with: String(comp[2])
        ).replacingOccurrences(of: "{hex}", with: hex)
            .replacingOccurrences(of: "_R", with: String(comp[0]))
            .replacingOccurrences(of: "_G", with: String(comp[1]))
            .replacingOccurrences(of: "_B", with: String(comp[2]))
    }
}

extension Engine {
    func saveAs(_ image: CGImage) -> URL? {
        activate()
        let panel = NSSavePanel()
        let ext = prefs.text("format", "PNG").lowercased()
        panel.nameFieldStringValue = "截图.\(ext)"
        panel.canCreateDirectories = true
        let types: [UTType] = [.png, .jpeg, .tiff, .heic]
        panel.allowedContentTypes = types.sorted { a, b in
            a.preferredFilenameExtension == ext && b.preferredFilenameExtension != ext
        }
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        do {
            try image.encoded(url.pathExtension).write(to: url, options: .atomic)
            return url
        } catch {
            fail(error.localizedDescription)
            return nil
        }
    }
    @discardableResult func deliver(
        _ image: CGImage, action: String, source: PinPanel? = nil, pixelScale: CGFloat = 1,
        stitched: Bool = false
    ) -> Bool {
        let requested = action == "quick" ? prefs.text("quickAction") : prefs.text("action")
        let result: [String: String] = ["保存至本地": "save", "保存至本地和剪贴板": "both", "保存至剪贴板": "copy"]
        let op = ["quick", "direct", "shell"].contains(action) ? result[requested] ?? "copy" : action
        if op == "updatePin", let source {
            if source.update(image) { tip("已更新原贴图") }
            return true
        }
        if op == "edit" {
            edit(image, source: source, stitched: stitched)
            return true
        }
        if ["ocr", "translate", "inline"].contains(op) {
            recognize(image, mode: op, stitched: stitched)
            return true
        }
        if op == "pin" {
            newPin(image, stitched: stitched)
            if let extra = result[prefs.text("pinCapture")] {
                deliver(image, action: extra, pixelScale: pixelScale, stitched: stitched)
            }
            return true
        }
        let content = prefs.text("copyContent", "仅图像")
        let save =
            (op == "copy" && content != "仅图像") || op == "save" || op == "both" || op == "preview"
            || op == "saveAs"
            || (op == "copy" && prefs.flag("copySave"))
        let copy = op == "copy" || op == "both" || (save && prefs.flag("saveCopy"))
        guard save || copy else { return false }
        let fileImage = save ? image.outputImage(forClipboard: false, pixelScale: pixelScale) : image
        let clipboardImage: CGImage
        if !copy || content == "仅文件" || (save && prefs.text("scale") == prefs.text("copyScale")) {
            clipboardImage = fileImage
        } else {
            clipboardImage = image.outputImage(forClipboard: true, pixelScale: pixelScale)
        }
        do {
            var url: URL?
            if op == "saveAs" || (save && prefs.flag("askSave")) {
                guard let chosen = saveAs(fileImage) else { return false }
                url = chosen
            } else if save {
                let format = prefs.text("format", "PNG")
                let file = try preferences.output("saveDir", "截图", format)
                try fileImage.encoded(format).write(to: file, options: .withoutOverwriting)
                url = file
            }
            let copyFailed = copy && !copyImage(
                clipboardImage, file: content == "仅图像" ? nil : url,
                includeImage: content != "仅文件" || url == nil, stitched: stitched)
            if copyFailed && url == nil {
                tip("未能复制到剪贴板，请重试")
                return false
            }
            var partial = false
            if prefs.flag("history") {
                do { try archive(save ? fileImage : clipboardImage, in: "history", stitched: stitched) }
                catch { partial = true }
            }
            if !copyFailed && !partial && prefs.flag("sound") { playCaptureSound() }
            if let url, op == "preview" {
                NSWorkspace.shared.open(
                    [url],
                    withApplicationAt: URL(
                        fileURLWithPath: prefs.text("opener").isEmpty
                            ? "/System/Applications/Preview.app" : prefs.text("opener")),
                    configuration: NSWorkspace.OpenConfiguration()
                ) { _, error in
                    if let error { Task { @MainActor in engine.tip("打开图片失败，\(error.localizedDescription)") } }
                }
            }
            if copyFailed {
                tip(partial ? "已保存文件，但未能复制到剪贴板或写入历史副本" : "已保存文件，但未能复制到剪贴板")
            } else if partial {
                tip("已完成输出，但没有写入历史副本")
            } else if let url {
                tip(copy ? "已保存文件并复制到剪贴板" : "已保存到 \(url.deletingLastPathComponent().lastPathComponent)")
            } else {
                tip("已复制到剪贴板")
            }
            return true
        } catch {
            if privateBoard == nil { fail(error.localizedDescription) }
            return false
        }
    }
}
