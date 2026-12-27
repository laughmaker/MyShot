import AppKit
import CoreImage

enum Tool: Int, CaseIterable {
    case box, oval, line, arrow, pen, pixel, text, number, light, measure, zoom
    case cutout = 18
    case erase = 19
    case repair = 22
    var label: String {
        if self == .erase { return "内容擦除" }
        if self == .cutout { return "智能抠图" }
        return self == .repair
            ? "去水印" : ["矩形", "椭圆", "直线", "箭头", "画笔", "马赛克", "文字", "步骤标注", "高亮", "测量", "放大镜"][rawValue]
    }
    var symbol: String {
        if self == .cutout { return "person.crop.rectangle" }
        if self == .erase { return "eraser" }
        return self == .repair
            ? "bandage"
            : [
                "rectangle", "circle", "line.diagonal", "arrow.up.right", "pencil.tip",
                "square.grid.3x3.fill",
                "textformat", "1.circle", "highlighter", "ruler", "plus.magnifyingglass",
            ][rawValue]
    }
}
struct Mark {
    let tool: Tool
    var points: [CGPoint]
    var color: NSColor
    var width: CGFloat
    var opacity: CGFloat = 1
    var text = ""
    var solid = false
    var variant = "", family = ""
    var styleColor: NSColor?, watermark: Watermark?
    var subject: CGImage?, subjectVisible = true
    var caption: String?, stepScale: CGFloat = 1
    func font(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
        (!family.isEmpty ? NSFont(name: family, size: size) : nil)
            ?? NSFont.systemFont(ofSize: size, weight: weight)
    }
    var bendHandle: CGPoint? {
        guard tool == .arrow, variant == "可弯箭头", points.count >= 2 else { return nil }
        return points.count == 3 ? points[1] : CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
    }
    mutating func setBend(_ p: CGPoint) { points = [start, p, end] }
    func curvePoint(_ t: CGFloat) -> CGPoint {
        let f = 4 * t * (1 - t)
        let bend = bendHandle ?? CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
        return CGPoint(
            x: start.x + (end.x - start.x) * t + f * (bend.x - (start.x + end.x) / 2),
            y: start.y + (end.y - start.y) * t + f * (bend.y - (start.y + end.y) / 2))
    }
    static func paintAll(
        _ marks: [Mark], on image: CGImage, frame: CGRect, clip: CGRect, editing: InlineText? = nil
    ) {
        for mark in marks where mark.tool == .erase || mark.tool == .repair {
            mark.paint(on: image, frame: frame)
        }
        let lights = marks.filter { $0.tool == .light && $0.area.width > 0 && $0.area.height > 0 }
        if let last = lights.last {
            NSGraphicsContext.saveGraphicsState()
            for light in lights {
                let mask = NSBezierPath(rect: clip)
                mask.windingRule = .evenOdd
                if light.variant == "椭圆" {
                    mask.appendOval(in: light.area)
                } else {
                    mask.appendRoundedRect(light.area, xRadius: 3, yRadius: 3)
                }
                mask.addClip()
            }
            fill(clip, .black.withAlphaComponent(last.opacity))
            NSGraphicsContext.restoreGraphicsState()
        }
        for (id, mark) in marks.enumerated()
        where mark.tool != .light && !mark.tool.retouches && mark.watermark == nil {
            if let editing, id == editing.existing {
                if mark.tool == .number { mark.paintStep(editingBox: editing.canvasBox) }
                continue
            }
            mark.paint(on: image, frame: frame)
        }
        for mark in marks { mark.watermark?.paint(mark, in: clip) }
    }
    var start: CGPoint { points.first ?? .zero }
    var end: CGPoint { points.last ?? .zero }
    var area: CGRect {
        if tool == .number {
            let r = max(12, 8 + width * 2) * stepScale
            return CGRect(x: start.x - r, y: start.y - r, width: r * 2, height: r * 2)
        }
        if tool == .text {
            let size = (text as NSString).size(withAttributes: attrs)
            return CGRect(
                origin: CGPoint(x: start.x - 4, y: start.y - size.height / 2 - 2),
                size: CGSize(width: ceil(size.width) + 8, height: ceil(size.height) + 4))
        }
        if tool == .pen || bendHandle != nil {
            return points.reduce(CGRect.null) {
                $0.union(CGRect(origin: $1, size: CGSize(width: 0.1, height: 0.1)))
            }
        }
        return start.rect(to: end)
    }
    var attrs: [NSAttributedString.Key: Any] {
        var values: [NSAttributedString.Key: Any] = [
            .font: font(max(13, 12 + width * 2), .semibold),
            .foregroundColor: (solid && styleColor == nil ? NSColor.white : color).withAlphaComponent(
                opacity),
        ]
        if variant == "描边" {
            values[.strokeColor] = (styleColor ?? color).withAlphaComponent(opacity)
            values[.foregroundColor] = (styleColor == nil ? NSColor.white : color).withAlphaComponent(opacity)
            values[.strokeWidth] = -5.0
        }
        return values
    }
    mutating func move(_ delta: CGPoint) { points = points.map { $0 + delta } }
    func hit(_ point: CGPoint) -> Bool {
        guard !tool.retouches, watermark == nil else { return false }
        if tool == .number {
            if area.insetBy(dx: -3, dy: -3).contains(point) || hitsCaption(point) { return true }
            guard let box = captionBox, let (a, b) = connector(to: box) else { return false }
            return (point - a).length + (point - b).length <= (b - a).length + 1.2
        }
        let tolerance = max(6, width * 0.5 + 2)
        guard area.insetBy(dx: -tolerance, dy: -tolerance).contains(point) else { return false }
        if tool == .light { return !area.insetBy(dx: tolerance, dy: tolerance).contains(point) }
        if tool == .pen && points.count == 1 { return (point - start).length <= tolerance }
        if [.line, .arrow, .pen, .measure].contains(tool) {
            let path = bendHandle != nil ? (0...32).map { curvePoint(CGFloat($0) / 32) } : points
            for (a, b) in zip(path, path.dropFirst()) {
                let d = b - a
                let toPoint = point - a
                let t = min(
                    1, max(0, (d.x * toPoint.x + d.y * toPoint.y) / max(0.001, d.x * d.x + d.y * d.y)))
                if (point - (a + CGPoint(x: t * d.x, y: t * d.y))).length < max(6, width) { return true }
            }
            return false
        }
        if tool == .oval {
            guard NSBezierPath(ovalIn: area.insetBy(dx: -tolerance, dy: -tolerance)).contains(point) else {
                return false
            }
            let inner = area.insetBy(dx: tolerance, dy: tolerance)
            return solid || inner.isEmpty || !NSBezierPath(ovalIn: inner).contains(point)
        }
        return solid || tool != .box || !area.insetBy(dx: tolerance, dy: tolerance).contains(point)
    }
    func paint(on source: CGImage, frame: CGRect) {
        guard !points.isEmpty else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let ink = color.withAlphaComponent(opacity)
        let p = NSBezierPath()
        let r = area
        p.lineCapStyle = .round
        p.lineJoinStyle = .round
        p.lineWidth = width
        ink.setStroke()
        ink.setFill()
        switch tool {
        case .box, .oval:
            if tool == .oval {
                p.appendOval(in: r)
            } else if variant.contains("圆角") {
                let radius = min(r.width / 2, r.height / 2, 6 + width * 2)
                p.appendRoundedRect(r, xRadius: radius, yRadius: radius)
            } else {
                p.appendRect(r)
            }
            if solid { p.fill() } else { p.stroke() }
        case .pen:
            p.move(to: start)
            for pt in points.dropFirst() { p.line(to: pt) }
            if points.count < 2 { p.line(to: start + CGPoint(x: 0.1, y: 0.1)) }
            if variant == "荧光笔" {
                p.lineWidth = width * 3.5
                ink.withAlphaComponent(0.34 * opacity).setStroke()
            }
            if variant == "马赛克" || variant == "高斯模糊" {
                let brush = max(8, width * 4)
                let clip = p.cgPath.copy(
                    strokingWithWidth: brush, lineCap: .round, lineJoin: .round, miterLimit: 2)
                let box = clip.boundingBoxOfPath.intersection(frame)
                NSGraphicsContext.current?.cgContext.addPath(clip)
                NSGraphicsContext.current?.cgContext.clip()
                Mark(
                    tool: .pixel, points: [box.origin, CGPoint(x: box.maxX, y: box.maxY)], color: color,
                    width: width, solid: variant == "高斯模糊"
                ).paint(on: source, frame: frame)
            } else {
                p.stroke()
            }
        case .arrow, .line, .measure:
            let delta = end - start
            let tail = bendHandle == nil ? delta : end - curvePoint(0.98)
            let a = atan2(tail.y, tail.x)
            if tool == .line && variant == "虚线" {
                p.setLineDash([width * 2.5, width * 2], count: 2, phase: 0)
            }
            p.move(to: start)
            if let bend = bendHandle {
                let control = CGPoint(
                    x: 2 * bend.x - (start.x + end.x) / 2, y: 2 * bend.y - (start.y + end.y) / 2)
                p.curve(
                    to: end, controlPoint1: start + (control - start).scaled(2 / 3),
                    controlPoint2: end + (control - end).scaled(2 / 3))
            } else {
                p.line(to: end)
            }
            if tool == .arrow {
                let length = min(delta.length * 0.5, width * 3.7 + 6)
                let normal = CGPoint(x: -sin(a), y: cos(a))
                let neck = end - CGPoint(x: cos(a), y: sin(a)).scaled(length * 0.82)
                if variant == "渐宽箭头" {
                    let shape = NSBezierPath()
                    shape.move(to: start)
                    shape.line(to: neck + normal.scaled(width))
                    shape.line(to: neck - normal.scaled(width))
                    shape.close()
                    shape.fill()
                } else {
                    p.stroke()
                }
                func drawTip(at tip: CGPoint, direction: CGFloat) {
                    let head = NSBezierPath()
                    head.move(to: tip)
                    for turn in [-0.43, 0.43] {
                        head.line(
                            to: tip
                                - CGPoint(
                                    x: length * cos(direction + turn), y: length * sin(direction + turn)))
                    }
                    head.close()
                    head.fill()
                }
                drawTip(at: end, direction: a)
                if variant == "双向箭头" { drawTip(at: start, direction: a + .pi) }
            } else if tool == .line {
                p.stroke()
            } else if tool == .measure {
                let d = CGPoint(x: sin(a) * 6, y: -cos(a) * 6)
                for pt in [start, end] {
                    p.move(to: pt + d)
                    p.line(to: pt - d)
                }
                p.stroke()
                let s =
                    variant == "角度"
                    ? String(format: "%.1f°", a * 180 / .pi)
                    : variant == "逻辑点"
                        ? String(format: "%.1f pt", delta.length)
                        : String(format: "%.1f px", delta.length * CGFloat(source.width) / frame.width)
                let rect = CGRect(x: r.midX - 57, y: r.midY + 5, width: 114, height: 22)
                fill(rect, .black.withAlphaComponent(0.8), 5)
                printAt(s, CGPoint(x: rect.minX + 6, y: rect.minY + 4), 11)
            }
        case .text:
            if solid { fill(r, (styleColor ?? color).withAlphaComponent(opacity), 4) }
            (text as NSString).draw(
                with: r.insetBy(dx: 4, dy: 2), options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: attrs)
        case .number: paintStep()
        case .light: fill(r, ink.withAlphaComponent(0.32 * opacity), 2)
        case .zoom:
            NSBezierPath(ovalIn: r).addClip()
            let ratio: CGFloat = variant == "4×" ? 4 : variant == "3×" ? 3 : 2
            let src = r.insetBy(dx: r.width * (1 - 1 / ratio) / 2, dy: r.height * (1 - 1 / ratio) / 2)
            if let region = source.section(src, in: frame) { draw(region, in: r) }
            p.appendOval(in: r.insetBy(dx: width / 2, dy: width / 2))
            p.stroke()
        case .cutout: break
        case .repair, .erase:
            // Interpolate strips immediately outside the selected band, keeping surrounding texture.
            let roi = r.intersection(frame)
            guard roi.width > 0, roi.height > 0 else { return }
            let horizontal = roi.width >= roi.height
            let dx = frame.width / CGFloat(source.width)
            let dy = frame.height / CGFloat(source.height)
            let a =
                horizontal
                ? CGRect(x: roi.minX, y: roi.minY - dy, width: roi.width, height: dy)
                : CGRect(x: roi.minX - dx, y: roi.minY, width: dx, height: roi.height)
            let b =
                horizontal ? a.offsetBy(dx: 0, dy: roi.height + dy) : a.offsetBy(dx: roi.width + dx, dy: 0)
            guard let first = source.section(a.bounded(frame), in: frame),
                let last = source.section(b.bounded(frame), in: frame)
            else { return }
            let unit =
                horizontal ? CGSize(width: first.width, height: 1) : CGSize(width: 1, height: first.height)
            let strip =
                horizontal ? CGSize(width: first.width, height: 2) : CGSize(width: 2, height: first.height)
            if let patch = raster(
                strip,
                paint: {
                    draw(first, in: CGRect(origin: .zero, size: unit))
                    draw(
                        last,
                        in: CGRect(origin: horizontal ? CGPoint(x: 0, y: 1) : CGPoint(x: 1, y: 0), size: unit)
                    )
                })
            {
                NSGraphicsContext.current?.imageInterpolation = .high
                draw(patch, in: roi)
            }
        case .pixel:
            guard let region = source.section(r, in: frame) else { return }
            let image = CIImage(cgImage: region)
            let result: CIImage
            if solid {
                result = image.clampedToExtent().applyingFilter(
                    "CIGaussianBlur", parameters: [kCIInputRadiusKey: max(6, width * 4)]
                ).cropped(to: image.extent)
            } else {
                result = image.clampedToExtent().applyingFilter(
                    "CIPixellate", parameters: [kCIInputScaleKey: max(8, width * 4)]
                ).cropped(to: image.extent)
            }
            if let pixel = ciContext.createCGImage(result, from: image.extent) { draw(pixel, in: r) }
        }
    }
}
extension CGPoint {
    func scaled(_ k: CGFloat) -> Self { Self(x: x * k, y: y * k) }
    static func + (_ l: Self, _ r: Self) -> Self { Self(x: l.x + r.x, y: l.y + r.y) }
    static func - (_ l: Self, _ r: Self) -> Self { Self(x: l.x - r.x, y: l.y - r.y) }
    var length: CGFloat { hypot(x, y) }
    func rect(to p: Self) -> CGRect {
        CGRect(x: min(x, p.x), y: min(y, p.y), width: abs(p.x - x), height: abs(p.y - y))
    }
    func clamped(to r: CGRect) -> Self {
        Self(x: min(max(x, r.minX), r.maxX), y: min(max(y, r.minY), r.maxY))
    }
}
extension CGRect {
    func bounded(_ limit: CGRect) -> CGRect {
        CGRect(
            x: max(limit.minX, min(minX, limit.maxX - width)),
            y: max(limit.minY, min(minY, limit.maxY - height)),
            width: min(width, limit.width), height: min(height, limit.height))
    }
    var knobs: [CGPoint] {
        [
            .init(x: minX, y: minY), .init(x: midX, y: minY), .init(x: maxX, y: minY),
            .init(x: maxX, y: midY),
            .init(x: maxX, y: maxY), .init(x: midX, y: maxY), .init(x: minX, y: maxY),
            .init(x: minX, y: midY),
        ]
    }
    func resizing(at i: Int, to pt: CGPoint) -> CGRect {
        let l = [0, 6, 7].contains(i) ? min(pt.x, maxX - 3) : minX
        let r = [2, 3, 4].contains(i) ? max(pt.x, minX + 3) : maxX
        let b = [0, 1, 2].contains(i) ? min(pt.y, maxY - 3) : minY
        let t = [4, 5, 6].contains(i) ? max(pt.y, minY + 3) : maxY
        return CGRect(x: l, y: b, width: r - l, height: t - b)
    }
}
