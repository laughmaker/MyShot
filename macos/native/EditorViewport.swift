import AppKit

/// A display-only transform. Crops, undo records, project layers and output stay in canvas coordinates.
struct EditorViewport {
    var zoom: CGFloat = 1
    var offset = CGPoint.zero
    var transform: CGAffineTransform {
        CGAffineTransform(a: zoom, b: 0, c: 0, d: zoom, tx: offset.x, ty: offset.y)
    }
    func onScreen(_ p: CGPoint) -> CGPoint { p.scaled(zoom) + offset }
    func onScreen(_ box: CGRect) -> CGRect {
        CGRect(origin: onScreen(box.origin), size: CGSize(width: box.width * zoom, height: box.height * zoom))
    }
    func inCanvas(_ p: CGPoint) -> CGPoint { (p - offset).scaled(1 / zoom) }

    mutating func set(
        _ magnification: CGFloat, anchor: CGPoint, delta: CGPoint, image: CGRect, container: CGRect
    ) {
        // Fit is the exact identity, even with fractional dimensions on a Retina display.
        if magnification == 1 {
            self = EditorViewport()
            return
        }
        let fixed = inCanvas(anchor)
        zoom = magnification
        let proposed = anchor - fixed.scaled(zoom) + delta
        // Leave a margin for handles and keep both ends of a long capture accessible.
        func clamp(_ value: CGFloat, _ center: CGFloat, _ extent: CGFloat, _ available: CGFloat) -> CGFloat {
            let centered = center * (1 - zoom)
            let travel = max(0, (extent * zoom - available) / 2)
            return min(centered + travel, max(centered - travel, value))
        }
        offset = CGPoint(
            x: clamp(proposed.x, image.midX, image.width, container.width - 80),
            y: clamp(proposed.y, image.midY, image.height, container.height - 206))
    }
}

enum EditorZoom: String {
    case more = "放大"
    case less = "缩小"
    case actual = "实际大小"
    case fit = "适应窗口"
    static let shortcuts: [String: EditorZoom] = [
        "=": .more, "+": .more, "-": .less, "0": .actual, "9": .fit,
    ]
}

extension Overlay {
    var actualZoom: CGFloat { scale / screen.backingScaleFactor }
    var visibleSelection: CGRect { viewport.onScreen(selection) }
    var displayZoom: String {
        let percent = viewport.zoom / actualZoom * 100
        return percent < 1 ? String(format: "%.1f%%", percent) : "\(Int(percent.rounded()))%"
    }
    func adjustView(_ action: EditorZoom) {
        let desired: CGFloat =
            switch action {
            case .actual: actualZoom
            case .fit: 1
            case .less: viewport.zoom / 1.25
            case .more: viewport.zoom * 1.25
            }
        changeViewport(zoom: desired, anchor: CGPoint(x: frameOfImage.midX, y: frameOfImage.midY))
    }
    func changeViewport(zoom: CGFloat, anchor: CGPoint, delta: CGPoint = .zero) {
        guard editing, case .none = drag, textEditor == nil, zoom.isFinite else { return }
        let target = min(max(8, actualZoom * 4), max(0.25, zoom))
        viewport.set(target, anchor: anchor, delta: delta, image: frameOfImage, container: bounds)
        zoomControls?.update(self)
        resetHint()
        if let toolbar { positionBars(toolbar) }
        needsLayout = true
        needsDisplay = true
    }
    func panEditor(_ delta: CGPoint) {
        changeViewport(zoom: viewport.zoom, anchor: .zero, delta: delta)
    }
    func editorScroll(_ event: NSEvent) -> Bool {
        guard editing, textEditor == nil else { return false }
        let gain: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 14
        if event.modifierFlags.contains(.command) {
            let step = min(0.7, max(-0.7, event.scrollingDeltaY * gain / 100))
            changeViewport(zoom: viewport.zoom * exp(step), anchor: event.locationInWindow)
            return true
        }
        guard viewport.zoom > 1,
            event.hasPreciseScrollingDeltas || tool == nil && current == nil
                || event.modifierFlags.contains(.option)
        else { return false }
        let dx = event.scrollingDeltaX
        let dy = event.scrollingDeltaY
        let lateral = event.modifierFlags.contains(.shift) && dx == 0
        panEditor(CGPoint(x: lateral ? dy : dx, y: lateral ? 0 : -dy).scaled(gain))
        return true
    }
}

final class EditorZoomControls: GlassSurface {
    let actual: ActionButton
    init(_ host: Overlay) {
        actual = ActionButton("") { [weak host] in host?.adjustView(.actual) }
        super.init(frame: CGRect(x: 0, y: 0, width: 191, height: 38), radius: 19)
        actual.frame = CGRect(x: 42, y: 4, width: 63, height: 30)
        actual.toolTip = "实际大小  ⌘0"
        content.addSubview(actual)
        for (op, glyph, shortcut, x) in [
            (EditorZoom.less, "minus.magnifyingglass", "⌘−", 6), (.more, "plus.magnifyingglass", "⌘+", 105),
            (.fit, "arrow.up.left.and.arrow.down.right", "⌘9", 150),
        ] {
            let item = ActionButton("", symbol: glyph) { [weak host] in host?.adjustView(op) }
            item.frame = CGRect(x: x, y: 4, width: 35, height: 30)
            item.tool(op.rawValue)
            item.toolTip = "\(op.rawValue)  \(shortcut)"
            content.addSubview(item)
        }
        let rule = NSBox(frame: CGRect(x: 144, y: 10, width: 1, height: 18))
        rule.boxType = .separator
        content.addSubview(rule)
        update(host)
    }
    required init?(coder: NSCoder) { fatalError() }
    func update(_ host: Overlay) {
        let box = host.frameOfImage
        let x =
            host.viewport.zoom == 1
            ? max(host.bounds.midX, box.maxX - frame.width) : host.bounds.maxX - frame.width - 24
        let y = host.viewport.zoom == 1 ? box.maxY + 7 : host.bounds.maxY - frame.height - 22
        setFrameOrigin(
            CGRect(x: x, y: y, width: frame.width, height: frame.height).bounded(
                host.bounds.insetBy(dx: 16, dy: 16)
            ).origin)
        guard actual.title != host.displayZoom else { return }
        actual.title = host.displayZoom
        actual.textAction()
        actual.setAccessibilityLabel("实际大小，当前缩放 \(host.displayZoom)")
    }
}
