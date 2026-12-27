import AppKit

// The HUD is a sibling of the tools. Its views never intercept a click or enter the exported bitmap.
final class SelectionHUD {
    let size = GlassSurface(frame: CGRect(x: 0, y: 0, width: 100, height: 30), radius: 15, interactive: false)
    let dimensions = NSTextField(labelWithString: "")
    let track = CornerTrack()
    let prompt = GlassSurface(frame: .zero, radius: 19, interactive: false)
    let loupe = GlassSurface(
        frame: CGRect(x: 0, y: 0, width: 184, height: 174), radius: 21, interactive: false)
    let color = PixelLoupe()
    func updateRatio(_ ratio: CGSize) {
        let info =
            ratio.width > 0
            ? "已锁定 \(Int(ratio.width))∶\(Int(ratio.height))    0 自由框选" : "自由框选    数字键 1–6 切换比例"
        (prompt.content.subviews.first as? NSTextField)?.stringValue = info
    }
    init(_ owner: Overlay) {
        dimensions.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        size.content.addSubview(dimensions)
        size.content.addSubview(track)
        color.host = owner
        color.frame = loupe.bounds
        loupe.content.addSubview(color)
        let message =
            owner.mode == "color"
            ? "单击复制 HEX    R 复制 RGB    Z 复制自定义格式    Esc 取消"
            : "拖动框选    0–6 比例    滚轮换层    ⇧ 多选窗口    ⌥ 选元素    F 全屏    D 上次选区    Esc 取消"
        let label = NSTextField(labelWithString: message)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.sizeToFit()
        let w = min(label.frame.width + 38, owner.bounds.width - 28)
        prompt.frame = CGRect(x: round(owner.bounds.midX - w / 2), y: 54, width: w, height: 38)
        label.frame = CGRect(x: 19, y: 10, width: w - 38, height: 18)
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        prompt.content.addSubview(label)
        for view in [size, prompt, loupe] {
            view.isHidden = true
            owner.addSubview(view)
        }
    }
    func layout(in owner: Overlay) {
        let selected = owner.hasSelection
        let spot = owner.viewport.onScreen(owner.spotlight)
        let limit = owner.bounds.insetBy(dx: 7, dy: 7)
        size.isHidden = spot.isEmpty
        owner.radiusTrack = .zero
        if !spot.isEmpty {
            let slider =
                selected && !owner.editing && !owner.recording && !["ocr", "translate"].contains(owner.mode)
            let imageSize = CGSize(
                width: (owner.spotlight.width * owner.scale).rounded(),
                height: (owner.spotlight.height * owner.scale).rounded())
            var pixels = "\(Int(imageSize.width)) × \(Int(imageSize.height))"
            if owner.editing, owner.canvasOutput.style != CanvasStyle() {
                if let output = owner.canvasOutput.style.size(for: imageSize) {
                    pixels += "   →   \(Int(output.width)) × \(Int(output.height))"
                } else {
                    pixels += "   输出超限"
                }
            }
            let text = owner.draggingRadius ? "圆角  \(Int(owner.corner)) pt" : pixels
            dimensions.stringValue = text
            let width = ceil((pixels as NSString).size(withAttributes: [.font: dimensions.font!]).width)
            let labelWidth = max(slider ? 92 : 0, width + 6)
            size.frame = CGRect(
                x: spot.minX, y: spot.maxY + 7, width: labelWidth + (slider ? 132 : 22), height: 30
            )
            .bounded(limit)
            if let zoom = owner.zoomControls, size.frame.intersects(zoom.frame.insetBy(dx: -6, dy: -6)) {
                size.setFrameOrigin(CGPoint(x: zoom.frame.minX - size.frame.width - 8, y: size.frame.minY))
            }
            dimensions.frame = CGRect(x: 11, y: 7, width: labelWidth, height: 17)
            track.isHidden = !slider
            if slider {
                let rect = CGRect(x: size.bounds.width - 107, y: 4, width: 94, height: 22)
                track.frame = rect
                track.fraction = min(1, owner.corner / max(1, min(100, spot.width / 2, spot.height / 2)))
                track.needsDisplay = true
                owner.radiusTrack = rect.insetBy(dx: 7, dy: 4).offsetBy(
                    dx: size.frame.minX, dy: size.frame.minY)
            }
        }
        let p = owner.cursorPoint
        let active = !selected && !owner.editing && owner.bounds.contains(p)
        loupe.isHidden = !active
        prompt.isHidden = !active || !prefs.flag("tips", true)
        if active {
            let proposed = CGRect(
                x: p.x + 214 > limit.maxX ? p.x - 204 : p.x + 20, y: p.y < 205 ? p.y + 18 : p.y - 194,
                width: 184,
                height: 174)
            loupe.frame = proposed.bounded(limit)
            color.needsDisplay = true
            prompt.setFrameOrigin(CGPoint(x: prompt.frame.minX, y: 54))
            if prompt.frame.intersects(loupe.frame) {
                prompt.setFrameOrigin(CGPoint(x: prompt.frame.minX, y: limit.maxY - 85))
            }
            if size.frame.intersects(loupe.frame) && !selected { size.isHidden = true }
        }
    }
}

final class CornerTrack: NSView {
    var fraction: CGFloat = 0
    override func draw(_ dirtyRect: NSRect) {
        let bar = bounds.insetBy(dx: 7, dy: 9)
        let progress = bar.width * fraction
        fill(bar, .tertiaryLabelColor, 2)
        fill(CGRect(x: bar.minX, y: bar.minY, width: progress, height: 4), .controlAccentColor, 2)
        let thumb = CGRect(x: progress + 0.5, y: 4.5, width: 13, height: 13)
        fill(thumb, .white, 7)
        stroke(thumb, .black.withAlphaComponent(0.3), 0.75, 7)
    }
}

final class PixelLoupe: NSView {
    weak var host: Overlay?
    override func draw(_ dirtyRect: NSRect) {
        guard let host else { return }
        let p = host.cursorPoint
        let s = host.sample(p)
        let zoom = CGRect(x: 11, y: 58, width: 161, height: 105)
        let image = host.image
        let frame = host.frameOfImage
        let x = min(image.width - 1, max(0, Int((p.x - frame.minX) * CGFloat(image.width) / frame.width)))
        let y = min(image.height - 1, max(0, Int((frame.maxY - p.y) * CGFloat(image.height) / frame.height)))
        let region = CGRect(x: x - 11, y: y - 7, width: 23, height: 15)
        let source = region.intersection(CGRect(origin: .zero, size: image.dimensions))
        if let crop = image.cropping(to: source) {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: zoom, xRadius: 12, yRadius: 12).addClip()
            NSGraphicsContext.current?.imageInterpolation = .none
            let target = CGRect(
                x: zoom.minX + (source.minX - region.minX) * 7,
                y: zoom.minY + (region.maxY - source.maxY) * 7,
                width: source.width * 7, height: source.height * 7)
            fill(zoom, .underPageBackgroundColor)
            blit(crop, target)
            NSGraphicsContext.restoreGraphicsState()
        }
        let pixel = CGRect(x: zoom.midX - 3.5, y: zoom.midY - 3.5, width: 7, height: 7)
        for start in [zoom.minY, pixel.maxY] {
            fill(CGRect(x: zoom.midX - 0.5, y: start, width: 1, height: 49), .systemBlue)
        }
        for start in [zoom.minX, pixel.maxX] {
            fill(CGRect(x: start, y: zoom.midY - 0.5, width: 77, height: 1), .systemBlue)
        }
        stroke(pixel, .black, 2)
        stroke(pixel, .white)
        let swatch = CGRect(x: 14, y: 13, width: 32, height: 32)
        fill(swatch, s.color, 10)
        stroke(swatch, .separatorColor, 0.75, 10)
        printAt("H   " + s.hex, CGPoint(x: 56, y: 30), 12, .labelColor, bold: true)
        printAt("R   " + s.rgb, CGPoint(x: 56, y: 11), 11.5, .secondaryLabelColor)
    }
}
