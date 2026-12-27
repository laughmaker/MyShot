import AppKit

// Model artwork is rendered from geometry. No screen content is captured until the user chooses a model.
final class ShellWindow: NSObject {
    static let models = DeviceFrame.all.map(\.name)
    let scroll = NSScrollView(frame: CGRect(x: 28, y: 10, width: 744, height: 555))
    let panel = makeUtilityWindow("带壳截图", size: CGSize(width: 800, height: 620))
    let delay = NSPopUpButton(frame: CGRect(x: 634, y: 575, width: 138, height: 27), pullsDown: false)
    var tiles = [NSButton]()
    var target: NSScreen?
    override init() {
        super.init()
        panel.styleMask.remove(.resizable)
        guard let root = panel.contentView else { return }
        let heading = NSTextField(labelWithString: "选择设备外壳")
        heading.font = .systemFont(ofSize: 17, weight: .semibold)
        heading.frame = CGRect(x: 30, y: 576, width: 290, height: 24)
        root.addSubview(heading)
        let auto = ActionButton("自动匹配") { [weak self] in self?.match() }
        let control = root.capsule(CGRect(x: 502, y: 570, width: 120, height: 36))
        auto.textAction()
        auto.image = NSImage(systemSymbolName: "display", accessibilityDescription: nil)
        auto.imagePosition = .imageLeading
        auto.contentTintColor = .labelColor
        auto.frame = CGRect(x: 4, y: 2, width: 112, height: 32)
        auto.toolTip = "选择适合当前显示器的外壳"
        control.content.addSubview(auto)
        delay.addItems(withTitles: (0...20).map { $0 == 0 ? "无倒计时" : "延时 \($0) 秒" })
        delay.setAccessibilityLabel("倒计时")
        root.addSubview(delay)
        let height = CGFloat((Self.models.count + 3) / 4) * 138
        let grid = NSView(frame: CGRect(x: 0, y: 0, width: 738, height: height))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.documentView = grid
        root.addSubview(scroll)
        grid.scroll(NSPoint(x: 0, y: height - 555))
        for (i, model) in Self.models.enumerated() {
            let tile = ActionButton(model) { [weak self] in self?.choose(model) }
            tile.setAccessibilityLabel(model)
            tile.textAction()
            let title = NSMutableAttributedString(
                string: model,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                    .foregroundColor: NSColor.labelColor,
                ])
            if title.size().width > 147 {
                title.addAttribute(
                    .font, value: NSFont.systemFont(ofSize: 10.5, weight: .medium),
                    range: NSRange(location: 0, length: title.length))
            }
            tile.attributedTitle = title
            tile.lineBreakMode = .byTruncatingMiddle
            tile.imagePosition = .imageAbove
            tile.imageScaling = .scaleProportionallyDown
            tile.wantsLayer = true
            tile.layer?.cornerCurve = .continuous
            tile.layer?.cornerRadius = 16
            tile.layer?.borderColor = NSColor.controlAccentColor.cgColor
            tile.frame = CGRect(
                x: CGFloat(10 + (i % 4) * 184), y: height - CGFloat((i / 4 + 1) * 138) + 10, width: 160,
                height: 120)
            if let bitmap = Self.preview(model) {
                let factor = min(128 / CGFloat(bitmap.width), 72 / CGFloat(bitmap.height))
                let size = CGSize(
                    width: CGFloat(bitmap.width) * factor, height: CGFloat(bitmap.height) * factor)
                tile.image = NSImage(size: CGSize(width: 138, height: 86), flipped: false) { bounds in
                    blit(
                        bitmap,
                        CGRect(
                            x: (bounds.width - size.width) / 2, y: 3, width: size.width, height: size.height))
                    return true
                }
            }
            tile.toolTip = DeviceFrame.all[i].full ? "使用 \(model) 截取屏幕" : "为图片添加 \(model) 外框…"
            grid.addSubview(tile)
            tiles.append(tile)
        }
    }
    static func preview(_ model: String) -> CGImage? {
        let device = DeviceFrame.find(model)
        let box = CGRect(
            origin: .zero, size: CGSize(width: 400, height: 400 * device.screen.height / device.screen.width))
        guard
            let picture = raster(
                box.size,
                paint: {
                    NSGradient(colors: [
                        NSColor(code: "#1c45bc"), NSColor(code: "#9098ff"), NSColor(code: "#f3818e"),
                    ])?
                    .draw(in: box, angle: 40)
                    let curve = NSBezierPath()
                    curve.move(to: CGPoint(x: 0, y: 22))
                    curve.curve(
                        to: CGPoint(x: 400, y: 158), controlPoint1: CGPoint(x: 148, y: 290),
                        controlPoint2: CGPoint(x: 250, y: -25))
                    curve.line(to: CGPoint(x: 400, y: 0))
                    curve.line(to: .zero)
                    curve.close()
                    NSGradient(starting: NSColor(code: "#111a7b"), ending: NSColor(code: "#39b7fa"))?.draw(
                        in: curve, angle: 55)
                })
        else { return nil }
        return device.compose(picture, preview: true)
    }
    func show() {
        target = screenAtCursor()
        delay.selectItem(at: min(20, max(0, prefs.int("shellDelay"))))
        select(Self.models.firstIndex(of: DeviceFrame.find(prefs.text("shell")).name) ?? 0)
        if let frame = target?.visibleFrame {
            panel.setFrameOrigin(
                CGPoint(x: frame.midX - panel.frame.width / 2, y: frame.midY - panel.frame.height / 2))
        }
        activate()
        panel.makeKeyAndOrderFront(nil)
    }
    func select(_ index: Int) {
        if tiles.indices.contains(index) { tiles[index].scrollToVisible(tiles[index].bounds) }
        for (i, button) in tiles.enumerated() {
            button.setAccessibilitySelected(i == index)
            button.layer?.backgroundColor =
                i == index ? NSColor.controlAccentColor.withAlphaComponent(0.10).cgColor : nil
            button.layer?.borderWidth = i == index ? 1.5 : 0
            button.keyEquivalent = i == index ? "\r" : ""
        }
    }
    func match() {
        guard let screen = target else { return }
        let laptop = CGDisplayIsBuiltin(screen.displayID) != 0
        let candidates = DeviceFrame.all.indices.filter {
            DeviceFrame.all[$0].full && DeviceFrame.all[$0].name.hasPrefix("MacBook") == laptop
        }
        func score(_ i: Int) -> Double {
            let rect = DeviceFrame.all[i].screen
            return abs(log(rect.width / screen.frame.width)) + 4
                * abs(log((rect.width / rect.height) / (screen.frame.width / screen.frame.height)))
        }
        select(candidates.min { score($0) < score($1) } ?? 0)
    }
    func choose(_ model: String) {
        let device = DeviceFrame.find(model)
        event("device", model)
        if !device.full {
            let open = NSOpenPanel()
            open.title = "选择要添加设备外框的图片"
            open.allowedContentTypes = [.image]
            open.canChooseDirectories = false
            open.beginSheetModal(for: panel) { [weak self] result in
                guard result == .OK, let url = open.url else { return }
                guard
                    let image = NSImage(contentsOf: url)?.cgImage(
                        forProposedRect: nil, context: nil, hints: nil), let composed = device.compose(image)
                else {
                    engine.tip("无法读取或处理这张图片")
                    return
                }
                self?.panel.orderOut(nil)
                engine.deliver(composed, action: "shell")
            }
            return
        }
        panel.orderOut(nil)
        engine.request("shell", screen: target, shell: model, delaySeconds: delay.indexOfSelectedItem)
    }
}
