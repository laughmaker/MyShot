import AppKit
import UniformTypeIdentifiers

// Keep placements in source pixels. An expanded page may extend left of or below the first image.
struct ImageLayout {
    struct Item {
        let image: CGImage
        var frame: CGRect
    }
    let base: CGImage
    var items: [Item] = []
    var expand = true
    var snapping = true
    var original: CGRect { CGRect(origin: .zero, size: base.dimensions) }
    var page: CGRect { expand ? items.reduce(original) { $0.union($1.frame) }.integral : original }
    var pixelCount: Int { items.reduce(base.width * base.height) { $0 + $1.image.width * $1.image.height } }
    var valid: Bool {
        guard items.count <= 64, pixelCount <= 145_000_000,
            items.allSatisfy({ item in
                let r = item.frame
                return r.origin.x.isFinite && r.origin.y.isFinite && abs(r.origin.x) <= 65535
                    && abs(r.origin.y) <= 65535
                    && (1...65535).contains(r.size.width) && (1...65535).contains(r.size.height)
                    && r == r.integral
            })
        else { return false }
        let r = page
        return r.width <= 65535 && r.height <= 65535 && r.width * r.height <= 145_000_000
    }
    mutating func append(_ image: CGImage) throws {
        let r = page
        var target = CGRect(origin: .zero, size: image.dimensions)
        if expand {
            target.origin = CGPoint(x: r.maxX, y: r.maxY - target.height)
        } else {
            let factor = min(1, 0.72 * r.width / target.width, 0.72 * r.height / target.height)
            target.size = CGSize(
                width: max(1, (target.width * factor).rounded()),
                height: max(1, (target.height * factor).rounded()))
            target.origin = CGPoint(
                x: (r.midX - target.width / 2).rounded(), y: (r.midY - target.height / 2).rounded())
        }
        items.append(Item(image: image, frame: target))
        guard valid else {
            items.removeLast()
            throw ShotError("图片数量或画布尺寸超限，请缩小图片。")
        }
    }
    mutating func move(_ i: Int, to proposed: CGPoint, tolerance: CGFloat) {
        guard items.indices.contains(i) else { return }
        var rect = items[i].frame
        rect.origin = proposed
        if snapping && tolerance > 0 {
            let frames = [original] + items.indices.filter { $0 != i }.map { items[$0].frame }
            func offset(_ values: [CGFloat], _ guides: [CGFloat]) -> CGFloat {
                var gap = CGFloat.infinity
                for v in values { for g in guides where abs(g - v) < abs(gap) { gap = g - v } }
                return abs(gap) <= tolerance ? gap : 0
            }
            let dx = offset(
                [rect.minX, rect.midX, rect.maxX], frames.flatMap { [$0.minX, $0.midX, $0.maxX] })
            let dy = offset(
                [rect.minY, rect.midY, rect.maxY], frames.flatMap { [$0.minY, $0.midY, $0.maxY] })
            rect = rect.offsetBy(dx: dx, dy: dy)
        }
        if !expand {
            rect.origin.x = min(original.maxX - 1, max(1 - rect.width, rect.minX))
            rect.origin.y = min(original.maxY - 1, max(1 - rect.height, rect.minY))
        }
        rect.origin = CGPoint(x: rect.minX.rounded(), y: rect.minY.rounded())
        items[i].frame = rect
    }
    mutating func resize(_ i: Int, percent: Double) {
        guard items.indices.contains(i), percent.isFinite, percent > 0 else { return }
        let item = items[i]
        let w = max(1, (Double(item.image.width) * percent / 100).rounded())
        let h = max(1, (Double(item.image.height) * percent / 100).rounded())
        items[i].frame = CGRect(x: item.frame.minX, y: item.frame.maxY - h, width: w, height: h)
    }
    func drawImages() {
        blit(base, original)
        for item in items { blit(item.image, item.frame) }
    }
    func rendered() -> CGImage? {
        guard valid else { return nil }
        if items.isEmpty { return base }
        let page = page
        return raster(page.size) {
            NSGraphicsContext.current?.cgContext.translateBy(x: -page.minX, y: -page.minY)
            drawImages()
        }
    }
}

final class ArrangementView: NSView {
    var layoutModel: ImageLayout
    var selected: Int?
    var change: (() -> Void)?
    private var drag: (frame: CGRect, point: CGPoint, transform: CGAffineTransform, corner: Int?)?
    override var acceptsFirstResponder: Bool { true }
    init(_ model: ImageLayout) {
        layoutModel = model
        selected = model.items.indices.last
        super.init(frame: CGRect(x: 0, y: 108, width: 500, height: 236))
        setAccessibilityLabel("图片排版，可拖动图片或用方向键移动")
    }
    required init?(coder: NSCoder) { fatalError() }
    var mapping: CGAffineTransform {
        if let drag { return drag.transform }
        let page = layoutModel.page
        let ratio = min((bounds.width - 58) / page.width, (bounds.height - 40) / page.height)
        return CGAffineTransform(
            a: ratio, b: 0, c: 0, d: ratio, tx: bounds.midX - page.midX * ratio,
            ty: bounds.midY - page.midY * ratio)
    }
    override func draw(_ dirtyRect: NSRect) {
        fill(bounds, .quaternaryLabelColor, 10)
        let transform = mapping
        let page = layoutModel.page.applying(transform)
        fill(page, .underPageBackgroundColor)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: page).addClip()
        NSGraphicsContext.current?.cgContext.concatenate(transform)
        layoutModel.drawImages()
        NSGraphicsContext.restoreGraphicsState()
        stroke(page, .separatorColor, 1)
        if let selected, layoutModel.items.indices.contains(selected) {
            let r = layoutModel.items[selected].frame.applying(transform)
            stroke(r, .controlAccentColor, 2)
            for i in [0, 2, 4, 6] {
                let dot = CGRect(origin: r.knobs[i], size: .zero).insetBy(dx: -3, dy: -3)
                fill(dot, .white, 3)
                stroke(dot, .controlAccentColor, 1, 3)
            }
        }
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let transform = mapping
        let point = convert(event.locationInWindow, from: nil).applying(transform.inverted())
        var corner: Int?
        if let selected {
            let handles = layoutModel.items[selected].frame.knobs
            corner = [0, 2, 4, 6].first { (handles[$0] - point).length * transform.a <= 7 }
        }
        if corner == nil { selected = layoutModel.items.lastIndex { $0.frame.contains(point) } }
        if let selected { drag = (layoutModel.items[selected].frame, point, transform, corner) }
        change?()
    }
    override func mouseDragged(with event: NSEvent) {
        guard let drag, let selected else { return }
        let point = convert(event.locationInWindow, from: nil).applying(drag.transform.inverted())
        if let corner = drag.corner {
            let fixed = drag.frame.knobs[(corner + 4) % 8]
            let diagonal = drag.frame.knobs[corner] - fixed
            let delta = point - drag.point
            let factor =
                1 + (delta.x * diagonal.x + delta.y * diagonal.y)
                / max(1, diagonal.x * diagonal.x + diagonal.y * diagonal.y)
            let percent = min(
                300,
                max(1, 100 * factor * drag.frame.width / CGFloat(layoutModel.items[selected].image.width)))
            layoutModel.resize(selected, percent: percent)
            let size = layoutModel.items[selected].frame.size
            let origin = CGPoint(
                x: fixed.x - (diagonal.x < 0 ? size.width : 0),
                y: fixed.y - (diagonal.y < 0 ? size.height : 0))
            layoutModel.move(selected, to: origin, tolerance: 0)
        } else {
            layoutModel.move(
                selected, to: drag.frame.origin + (point - drag.point),
                tolerance: event.modifierFlags.contains(.option) ? 0 : 4 / drag.transform.a)
        }
        change?()
    }
    override func mouseUp(with event: NSEvent) {
        drag = nil
        change?()
    }
    override func keyDown(with event: NSEvent) {
        guard let selected, (123...126).contains(event.keyCode) else {
            super.keyDown(with: event)
            return
        }
        let d: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        let delta = CGPoint(
            x: event.keyCode == 123 ? -d : event.keyCode == 124 ? d : 0,
            y: event.keyCode == 125 ? -d : event.keyCode == 126 ? d : 0)
        layoutModel.move(selected, to: layoutModel.items[selected].frame.origin + delta, tolerance: 0)
        change?()
    }
}

final class ImageLayoutDialog: NSObject {
    let dialog = NSAlert()
    let form = NSView(frame: CGRect(x: 0, y: 0, width: 500, height: 386))
    let preview: ArrangementView
    let layers = NSPopUpButton()
    let zoom = NSSlider()
    let percent = NSTextField(labelWithString: "")
    let dimensions = NSTextField(labelWithString: "")
    let extend = NSButton(checkboxWithTitle: "自动扩展画布", target: nil, action: nil)
    let snap = NSButton(checkboxWithTitle: "对齐吸附", target: nil, action: nil)
    var remove: NSButton!, front: NSButton!
    init(_ model: ImageLayout) {
        preview = ArrangementView(model)
        super.init()
        dialog.messageText = "添加截图与排版"
        dialog.informativeText = "拖动图片排版，拖动四角等比缩放。按住 ⌥ 暂停吸附。应用后可继续标注或重新排版。"
        dialog.addButton(withTitle: "应用")
        dialog.addButton(withTitle: "取消")
        dialog.window.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        func put(_ v: NSView, _ x: Int, _ y: Int, _ w: Int, _ h: Int = 28) {
            v.frame = CGRect(x: x, y: y, width: w, height: h)
            form.addSubview(v)
        }
        put(ActionButton("添加图片…") { [weak self] in self?.insert() }, 0, 353, 114)
        put(ActionButton("从剪贴板粘贴") { [weak self] in self?.paste() }, 118, 353, 133)
        layers.setAccessibilityLabel("当前图片")
        layers.target = self
        layers.action = #selector(selectLayer)
        put(layers, 258, 353, 242)
        form.addSubview(preview)
        zoom.minValue = 1
        zoom.maxValue = 300
        zoom.isContinuous = true
        zoom.target = self
        zoom.action = #selector(resize)
        zoom.setAccessibilityLabel("图片缩放百分比")
        put(NSTextField(labelWithString: "缩放"), 0, 73, 41, 20)
        put(zoom, 44, 71, 198, 24)
        percent.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        put(percent, 250, 73, 60, 20)
        front = ActionButton("移到最前") { [weak self] in self?.raiseLayer() }
        remove = ActionButton("移除图片") { [weak self] in self?.removeLayer() }
        put(front, 312, 69, 92)
        put(remove, 408, 69, 92)
        for button in [extend, snap] {
            button.target = self
            button.action = #selector(options)
        }
        extend.state = model.expand ? .on : .off
        snap.state = model.snapping ? .on : .off
        put(extend, 0, 36, 129)
        put(snap, 134, 36, 112)
        dimensions.alignment = .right
        dimensions.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        put(dimensions, 248, 40, 252, 20)
        let hint = NSTextField(labelWithString: "关闭自动扩展时，超出底图的部分会被裁掉。方向键微调，⇧ 加方向键移动 10 像素。")
        hint.textColor = .secondaryLabelColor
        hint.font = .systemFont(ofSize: 11.5)
        put(hint, 0, 8, 500, 18)
        dialog.accessoryView = form
        preview.change = { [weak self] in self?.update() }
        reload()
    }
    func reload() {
        layers.removeAllItems()
        layers.addItem(withTitle: "底图（已固定）")
        for (index, item) in preview.layoutModel.items.enumerated() {
            layers.addItem(withTitle: "图片 \(index + 1)　\(item.image.width) × \(item.image.height)")
        }
        update()
    }
    func update() {
        let m = preview.layoutModel
        preview.needsDisplay = true
        let enabled = preview.selected != nil
        remove.isEnabled = enabled
        zoom.isEnabled = enabled
        front.isEnabled = enabled && preview.selected != m.items.indices.last
        if let i = preview.selected {
            layers.selectItem(at: i + 1)
            let item = m.items[i]
            let value = item.frame.width * 100 / CGFloat(item.image.width)
            zoom.doubleValue = value
            percent.stringValue = String(format: value < 1 ? "%.1f%%" : "%.0f%%", value)
        } else {
            layers.selectItem(at: 0)
            percent.stringValue = ""
        }
        let valid = m.valid
        dimensions.textColor = valid ? .secondaryLabelColor : .systemRed
        dimensions.stringValue = valid ? "画布  \(Int(m.page.width)) × \(Int(m.page.height)) px" : "画布过大，请调整排版"
        dialog.buttons.first?.isEnabled = valid
    }
    @objc private func selectLayer() {
        preview.selected = layers.indexOfSelectedItem > 0 ? layers.indexOfSelectedItem - 1 : nil
        update()
    }
    @objc private func options() {
        preview.layoutModel.expand = extend.state == .on
        preview.layoutModel.snapping = snap.state == .on
        update()
    }
    @objc private func resize() {
        if let i = preview.selected {
            preview.layoutModel.resize(i, percent: zoom.doubleValue.rounded())
            update()
        }
    }
    func raiseLayer() {
        guard let i = preview.selected else { return }
        let item = preview.layoutModel.items.remove(at: i)
        preview.layoutModel.items.append(item)
        preview.selected = preview.layoutModel.items.indices.last
        reload()
    }
    func removeLayer() {
        guard let i = preview.selected else { return }
        preview.layoutModel.items.remove(at: i)
        preview.selected = preview.layoutModel.items.indices.last
        reload()
    }
    func add(_ image: CGImage?) {
        guard let image else {
            dimensions.stringValue = "未找到可用图片"
            dimensions.textColor = .systemRed
            return
        }
        do {
            try preview.layoutModel.append(image)
            preview.selected = preview.layoutModel.items.indices.last
            reload()
        } catch {
            dimensions.stringValue = error.localizedDescription
            dimensions.textColor = .systemRed
        }
    }
    func paste() {
        add(NSImage(pasteboard: engine.pasteboard)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
    }
    func insert() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.image]
        picker.allowsMultipleSelection = true
        picker.level = NSWindow.Level(rawValue: dialog.window.level.rawValue + 1)
        guard picker.runModal() == .OK else { return }
        for url in picker.urls {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
                add(nil)
                break
            }
            let before = preview.layoutModel.items.count
            add(
                CGImageSourceCreateThumbnailAtIndex(
                    source, 0,
                    [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 16384,
                    ] as CFDictionary))
            if preview.layoutModel.items.count == before { break }
        }
    }
}
