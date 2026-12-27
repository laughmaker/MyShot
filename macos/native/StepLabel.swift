import AppKit

// A step is one layer. Its first point is the pin, its optional second point is the label's center.
// Storing both in canvas coordinates keeps them together through crop, zoom, layout and undo.
extension Mark {
    var stepAttributes: [NSAttributedString.Key: Any] {
        let ink = color.usingColorSpace(.sRGB) ?? .systemRed
        let outline: NSColor = ink.brightnessComponent < 0.38 ? .white : .black
        return [
            .font: font((12 + width * 2) * stepScale, .bold),
            .foregroundColor: color.withAlphaComponent(opacity),
            .strokeColor: outline.withAlphaComponent(opacity), .strokeWidth: -2.0,
        ]
    }
    var captionBox: CGRect? {
        guard tool == .number, points.count == 2, let caption, !caption.isEmpty else { return nil }
        let size = (caption as NSString).size(withAttributes: stepAttributes)
        return CGRect(origin: end, size: .zero).insetBy(
            dx: -ceil(size.width) / 2 - 1, dy: -ceil(size.height) / 2 - 1)
    }
    var occupiedBounds: CGRect { captionBox.map { area.union($0) } ?? area }
    func hitsCaption(_ point: CGPoint) -> Bool {
        captionBox?.insetBy(dx: -3, dy: -3).contains(point) == true && !area.contains(point)
    }
    mutating func placeCaption(_ value: String, center: CGPoint, within selection: CGRect) {
        if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            caption = nil
            points = [start]
            return
        }
        caption = value
        points = [start, center]
        constrainCaption(to: selection)
    }
    mutating func constrainCaption(to limit: CGRect) {
        guard let box = captionBox else { return }
        points[1] = end + (box.bounded(limit).origin - box.origin)
    }
    func connector(to box: CGRect) -> (CGPoint, CGPoint)? {
        let target = CGPoint(x: box.midX < start.x ? box.maxX : box.minX, y: box.midY)
        let targetPoint =
            (box.minX...box.maxX).contains(start.x)
            ? CGPoint(x: start.x, y: box.midY > start.y ? box.minY : box.maxY) : target
        let vector = targetPoint - start
        let radius = area.width / 2
        guard !box.intersects(area), vector.length > radius + 4 * stepScale else { return nil }
        let direction = vector.scaled(1 / vector.length)
        return (
            start + direction.scaled(radius + stepScale),
            targetPoint - direction.scaled(min(6 * stepScale, (vector.length - radius) * 0.28))
        )
    }
    func paintStep(editingBox: CGRect? = nil) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let r = area
        let radius = r.width / 2
        if let box = editingBox ?? captionBox {
            if let (a, b) = connector(to: box) {
                let line = NSBezierPath()
                line.move(to: a)
                line.line(to: b)
                line.lineWidth = max(stepScale, radius * 0.077)
                line.setLineDash([3 * line.lineWidth, 2 * line.lineWidth], count: 2, phase: 0)
                color.withAlphaComponent(opacity * 0.62).setStroke()
                line.stroke()
            }
            if editingBox == nil, let caption {
                // Put the stroke behind the glyphs so it never covers the fine strokes in Chinese text.
                let target = box.insetBy(dx: 0.5, dy: 0.5)
                let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
                var style = stepAttributes
                if box.maxX <= area.minX {
                    let paragraph = NSMutableParagraphStyle()
                    paragraph.alignment = .right
                    style[.paragraphStyle] = paragraph
                }
                style[.strokeWidth] = 7.5
                (caption as NSString).draw(with: target, options: options, attributes: style)
                style[.strokeWidth] = 0
                (caption as NSString).draw(with: target, options: options, attributes: style)
            }
        }
        let pin = NSBezierPath()
        if variant == "水滴形" {
            // The rounded point faces the annotated content at lower left.
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { start + CGPoint(x: x, y: y).scaled(radius) }
            pin.move(to: p(-0.99, -0.99))
            pin.curve(to: p(-0.68, 0.69), controlPoint1: p(-1.04, -0.77), controlPoint2: p(-1, 0.37))
            pin.curve(to: p(0.69, 0.69), controlPoint1: p(-0.3, 1.08), controlPoint2: p(0.31, 1.08))
            pin.curve(to: p(0.69, -0.68), controlPoint1: p(1.08, 0.31), controlPoint2: p(1.08, -0.3))
            pin.curve(to: p(-0.99, -0.99), controlPoint1: p(0.37, -1), controlPoint2: p(-0.77, -1.04))
            pin.close()
        } else {
            pin.appendOval(in: r)
        }
        pin.lineJoinStyle = .round
        pin.lineWidth = 1.6 * stepScale
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 1.6 * stepScale
        shadow.shadowOffset = CGSize(width: 0, height: -stepScale)
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.24 * opacity)
        shadow.set()
        color.withAlphaComponent(opacity).setFill()
        pin.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSColor.white.withAlphaComponent(opacity).setStroke()
        pin.stroke()
        let attr: [NSAttributedString.Key: Any] = [
            .font: font(r.width * min(0.59, 1.3 / CGFloat(max(1, text.count))), .bold),
            .foregroundColor: NSColor.white.withAlphaComponent(opacity),
        ]
        let size = (text as NSString).size(withAttributes: attr)
        (text as NSString).draw(
            at: CGPoint(x: start.x - size.width / 2, y: start.y - size.height / 2), withAttributes: attr)
    }
}
