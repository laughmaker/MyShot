import AppKit

// Use the same ordered strips for the side view and the full-resolution export. Round cumulative
// edges rather than individual strip heights to avoid hairlines on a scaled-down long image.
extension Stitcher {
    var pixelSize: CGSize {
        guard let first = parts.first else { return .zero }
        return horizontal
            ? CGSize(width: extent, height: first.height) : CGSize(width: first.width, height: extent)
    }
    var addedPixels: Int { extent - (last?.length ?? 0) }
    func drawStrips(in rect: CGRect, scale: CGFloat) {
        guard extent > 0, !rect.isEmpty else { return }
        let length = horizontal ? rect.width : rect.height
        var offset = 0
        var previous: CGFloat = 0
        for part in parts {
            offset += horizontal ? part.width : part.height
            let next = (CGFloat(offset) * length * scale / CGFloat(extent)).rounded() / scale
            guard next > previous else { continue }
            let target =
                horizontal
                ? CGRect(x: rect.minX + previous, y: rect.minY, width: next - previous, height: rect.height)
                : CGRect(x: rect.minX, y: rect.maxY - next, width: rect.width, height: next - previous)
            blit(part, target)
            previous = next
        }
    }
}

struct ScrollPreviewLayout {
    static let footer: CGFloat = 34
    static let minWidth: CGFloat = 226
    let frame: CGRect
    let image: CGRect

    init(selection r: CGRect, visible: CGRect, controls: CGRect, pixels: CGSize, scale: CGFloat) {
        let safe = visible.insetBy(dx: 6, dy: 6)
        let blocked = controls.insetBy(dx: -6, dy: -6)
        let gap: CGFloat = 10
        enum Side { case right, left, above, below, corner }
        var best: (Side, CGRect, CGFloat)?
        // Keep the chosen side stable as strips arrive. Only the image size depends on the new extent.
        func consider(_ side: Side, _ x: CGFloat, _ y: CGFloat, _ maxX: CGFloat, _ maxY: CGFloat) {
            guard maxX > x, maxY > y else { return }
            let area = CGRect(x: x, y: y, width: maxX - x, height: maxY - y)
            func offer(_ zone: CGRect) {
                guard zone.width >= Self.minWidth, zone.height >= Self.footer + 48 else { return }
                let fit = min(1, zone.width / r.width, (zone.height - Self.footer) / r.height)
                if best == nil || fit > (best?.2 ?? 0) + 0.01 { best = (side, zone, fit) }
            }
            let overlap = area.intersection(blocked)
            guard !overlap.isEmpty else {
                offer(area)
                return
            }
            offer(CGRect(x: x, y: overlap.maxY, width: area.width, height: maxY - overlap.maxY))
            offer(CGRect(x: x, y: y, width: area.width, height: overlap.minY - y))
            offer(CGRect(x: overlap.maxX, y: y, width: maxX - overlap.maxX, height: area.height))
            offer(CGRect(x: x, y: y, width: overlap.minX - x, height: area.height))
        }
        consider(.right, max(safe.minX, r.maxX + gap), safe.minY, safe.maxX, safe.maxY)
        consider(.left, safe.minX, safe.minY, min(safe.maxX, r.minX - gap), safe.maxY)
        consider(.above, safe.minX, max(safe.minY, r.maxY + gap), safe.maxX, safe.maxY)
        consider(.below, safe.minX, safe.minY, safe.maxX, min(safe.maxY, r.minY - gap))
        if best == nil {
            // A full-screen region has no outside margin. The capture filter also excludes this panel.
            let width = max(Self.minWidth, min(380, safe.width * 0.28))
            let height = max(124, safe.height * 0.42)
            for x in [safe.maxX - width, safe.minX] {
                for y in [safe.maxY - height, safe.minY] { consider(.corner, x, y, x + width, y + height) }
            }
        }
        let (side, zone, _) = best ?? (.corner, safe, 0)
        let factor = min(1 / scale, zone.width / pixels.width, (zone.height - Self.footer) / pixels.height)
        let w = max(1, floor(pixels.width * factor))
        let h = max(1, floor(pixels.height * factor))
        let width = min(zone.width, max(Self.minWidth, w))
        let height = h + Self.footer
        var x = r.midX - width / 2
        var y = r.minY - Self.footer
        switch side {
        case .right: x = zone.minX
        case .left: x = zone.maxX - width
        case .above: y = zone.minY
        case .below: y = zone.maxY - height
        case .corner:
            x = zone.maxX - width
            y = zone.maxY - height
        }
        frame = CGRect(x: x.rounded(), y: y.rounded(), width: width, height: height).bounded(zone)
        image = CGRect(x: floor((width - w) / 2), y: Self.footer, width: w, height: h)
    }
}

final class ScrollPreview: NSView {
    private(set) var snapshot: Stitcher?
    private(set) var imageRect = CGRect.zero
    private(set) var dimensions = "", growth = ""
    private var displayScale: CGFloat = 1
    static func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: CGRect(x: 0, y: 0, width: 1, height: 1),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "长截图预览"
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .floating
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = ScrollPreview(frame: panel.contentRect(forFrameRect: panel.frame))
        return panel
    }
    func update(_ stitch: Stitcher, layout: ScrollPreviewLayout, scale: CGFloat) {
        snapshot = stitch
        imageRect = layout.image
        displayScale = scale
        dimensions = "\(Int(stitch.pixelSize.width)) × \(Int(stitch.pixelSize.height)) px"
        growth = (stitch.horizontal ? "↔" : "↕") + " +\(stitch.addedPixels) px"
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("长截图预览，\(dimensions)，\(growth)")
        setFrameSize(layout.frame.size)
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.current?.cgContext.clear(bounds)
        guard let snapshot else { return }
        snapshot.drawStrips(in: imageRect, scale: displayScale)
        let primary: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        var accent = primary
        accent[.foregroundColor] = NSColor(code: "#6FE5CE")
        let size = (dimensions as NSString).size(withAttributes: primary)
        let growSize = (growth as NSString).size(withAttributes: accent)
        let width = size.width + 10 + growSize.width
        let badgeWidth = min(bounds.width, max(226, ceil(width) + 24))
        let badge = CGRect(x: floor((bounds.width - badgeWidth) / 2), y: 1, width: badgeWidth, height: 27)
        fill(badge, NSColor(code: "#191920").withAlphaComponent(0.96), 8)
        stroke(badge.insetBy(dx: 0.25, dy: 0.25), .white.withAlphaComponent(0.27), 0.5, 8)
        let x = floor(badge.midX - width / 2)
        let y = (badge.midY - size.height / 2).rounded()
        (dimensions as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: primary)
        (growth as NSString).draw(at: CGPoint(x: x + size.width + 10, y: y), withAttributes: accent)
    }
}

// The cutout stays transparent to both the mouse and the app underneath. It is never part of Stitcher.
final class ScrollOutline: NSView {
    let selection: CGRect
    init(size: CGSize, selection: CGRect) {
        self.selection = selection
        super.init(frame: CGRect(origin: .zero, size: size))
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.current?.cgContext.clear(bounds)
        let shade = NSBezierPath(rect: bounds)
        shade.windingRule = .evenOdd
        shade.appendRect(selection)
        NSColor.black.withAlphaComponent(0.45).setFill()
        shade.fill()
        let blue = NSColor(code: "#0878FF")
        stroke(selection.insetBy(dx: -0.5, dy: -0.5), blue, 1)
        let len = min(16, selection.width / 3, selection.height / 3)
        for corner in selection.knobs.enumerated() where corner.offset.isMultiple(of: 2) {
            let p = corner.element
            let sx: CGFloat = p.x < selection.midX ? 1 : -1
            let sy: CGFloat = p.y < selection.midY ? 1 : -1
            let l = NSBezierPath()
            let origin = p - CGPoint(x: sx, y: sy)
            l.move(to: origin + CGPoint(x: len * sx, y: 0))
            l.line(to: origin)
            l.line(to: origin + CGPoint(x: 0, y: len * sy))
            l.lineWidth = 3.5
            blue.setStroke()
            l.stroke()
        }
        let label = "\(Int(selection.width.rounded())) × \(Int(selection.height.rounded()))" as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let size = label.size(withAttributes: attributes)
        let tag = CGRect(x: selection.minX, y: selection.maxY + 10, width: ceil(size.width) + 22, height: 25)
        if bounds.contains(tag) {
            fill(tag, blue, 3)
            label.draw(
                at: CGPoint(x: tag.minX + 11, y: tag.midY - size.height / 2), withAttributes: attributes)
        }
    }
}
