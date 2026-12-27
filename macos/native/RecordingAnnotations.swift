import AppKit
import ScreenCaptureKit

extension Recorder {
    func toggleInk() {
        if inkPanel != nil {
            endInk()
            return
        }
        guard !singleWindow else {
            engine.tip("仅在区域录制时可用屏幕标注")
            return
        }
        guard kind != "audio", phase == .live || phase == .paused, let screen,
            let base = raster(CGSize(width: 4, height: 4), paint: {})
        else {
            engine.tip("开始录屏后可以进行屏幕标注")
            return
        }
        let r = area.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY)
        let p = FloatPanel(contentRect: r, styleMask: [.borderless], backing: .buffered, defer: false)
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.acceptsMouseMovedEvents = true
        let pad = Overlay(screen: screen, source: base, mode: "ink", windows: [])
        pad.frame = CGRect(origin: .zero, size: r.size)
        pad.frameOfImage = pad.bounds
        pad.selection = pad.bounds
        pad.panel = p
        p.contentView = pad
        p.makeFirstResponder(pad)
        inkPanel = p
        pad.addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved],
                owner: pad))
        p.makeKeyAndOrderFront(nil)
        inkButton?.title = "结束标注"
        pad.choose(.pen)
        // An extra clean frame is needed only for a lens, a blurred region or a pixel brush.
        inkRefresh = Task { [weak self, weak pad] in
            do {
                let available = try await SCShareableContent.excludingDesktopWindows(
                    false, onScreenWindowsOnly: true)
                guard let display = available.displays.first(where: { $0.displayID == screen.displayID }),
                    let app = available.applications.first(where: { $0.processID == getpid() })
                else { throw ShotError("无法获取放大镜画面。") }
                let filter = SCContentFilter(
                    display: display, excludingApplications: [app], exceptingWindows: [])
                let cfg = SCStreamConfiguration()
                cfg.showsCursor = false
                cfg.sourceRect = CGRect(
                    x: r.minX - screen.frame.minX, y: screen.frame.maxY - r.maxY, width: r.width,
                    height: r.height)
                let size = Self.pixelSize(rect: r, scale: screen.backingScaleFactor)
                cfg.width = Int(size.width)
                cfg.height = Int(size.height)
                while !Task.isCancelled, let pad, self?.inkPanel === pad.panel {
                    if pad.needsLiveFrame {
                        let picture = try await SCScreenshotManager.captureImage(
                            contentFilter: filter, configuration: cfg)
                        try Task.checkCancellation()
                        pad.windowLayer = picture
                        pad.needsDisplay = true
                    }
                    try await Task.sleep(for: .milliseconds(110))
                }
            } catch { if !Task.isCancelled { engine.tip("暂时无法更新放大镜和马赛克") } }
        }
    }
    func endInk() {
        inkRefresh?.cancel()
        inkRefresh = nil
        guard let inkPanel else { return }
        (inkPanel.contentView as? Overlay)?.dismiss()
        self.inkPanel = nil
        inkButton?.title = "标注"
        if let hud {
            let f = hud.frame
            hud.setFrame(CGRect(x: f.minX, y: f.maxY - 48, width: 350, height: 48), display: true)
        }
    }
    // The controller window is already excluded from the recorded stream. Keep the palette there too.
    func showInkControls(_ overlay: Overlay) {
        guard let hud, let root = hud.contentView?.controls, let screen, inkPanel?.contentView === overlay,
            let bar = overlay.toolbar
        else { return }
        let palette = overlay.palette
        let w = max(350, bar.frame.width + 8, (palette?.frame.width ?? 0) + 8)
        let h: CGFloat = palette == nil ? 98 : 146
        let f = CGRect(x: hud.frame.minX, y: hud.frame.maxY - h, width: w, height: h).bounded(
            screen.visibleFrame)
        hud.setFrame(f, display: true)
        for v in root.subviews { v.frame.origin.y = v === label ? h - 35 : h - 39 }
        bar.setFrameOrigin(CGPoint(x: (w - bar.frame.width) / 2, y: h - 95))
        root.addSubview(bar)
        if let palette {
            palette.setFrameOrigin(CGPoint(x: (w - palette.frame.width) / 2, y: 3))
            root.addSubview(palette)
        }
        hud.orderFrontRegardless()
    }
}

extension Overlay {
    var liveInk: Bool { mode == "ink" }
    var needsLiveFrame: Bool {
        func live(_ t: Tool?, _ style: String) -> Bool {
            t == .zoom || t == .pixel || (t == .pen && ["高斯模糊", "马赛克"].contains(style))
        }
        return live(tool, variant) || marks.contains { live($0.tool, $0.variant) }
    }
    func drawInk() {
        NSGraphicsContext.current?.cgContext.clear(bounds)
        fill(bounds, .black.withAlphaComponent(0.01))
        Mark.paintAll(marks, on: image, frame: frameOfImage, clip: bounds, editing: textEditor)
    }
}

// Observe button state only during an active area recording. No keyboard monitor or event tap.
final class ClickGuide {
    let panel: NSPanel, region: CGRect
    weak var hud: NSPanel?
    let options: Preferences
    var timer: Timer?, previous = 0
    init(in rect: CGRect, options: Preferences, hud: NSPanel?) {
        self.hud = hud
        region = rect
        self.options = options
        let width = max(20, min(110, options.number("clickSize", 50)))
        panel = NSPanel(
            contentRect: CGRect(x: 0, y: 0, width: width, height: width),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        let dot = ClickDot(frame: CGRect(x: 0, y: 0, width: width, height: width))
        dot.options = options
        panel.contentView = dot
    }
    func start(preview: Bool = false) {
        timer?.invalidate()
        if !preview { previous = NSEvent.pressedMouseButtons }
        let clock = Timer(timeInterval: 1.0 / 90, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if preview {
                    if !self.advance() { self.close() }
                } else {
                    self.update()
                }
            }
        }
        timer = clock
        RunLoop.main.add(clock, forMode: .common)
    }
    func update() {
        let flags = NSEvent.pressedMouseButtons
        let point = NSEvent.mouseLocation
        defer { previous = flags }
        if (flags & ~previous) != 0, region.contains(point), hud?.frame.contains(point) != true,
            engine.recorder.phase == .live
        {
            show(point)
        }
        _ = advance()
    }
    func advance() -> Bool {
        guard panel.isVisible, let dot = panel.contentView as? ClickDot else { return false }
        dot.progress = min(1, (CACurrentMediaTime() - dot.start) / 0.42)
        if dot.progress >= 1 {
            panel.orderOut(nil)
            return false
        }
        dot.needsDisplay = true
        return true
    }
    func show(_ point: CGPoint) {
        guard let dot = panel.contentView as? ClickDot else { return }
        dot.start = CACurrentMediaTime()
        dot.progress = 0
        dot.needsDisplay = true
        panel.setFrameOrigin(CGPoint(x: point.x - panel.frame.width / 2, y: point.y - panel.frame.height / 2))
        panel.orderFrontRegardless()
    }
    func close() {
        timer?.invalidate()
        timer = nil
        panel.orderOut(nil)
    }
}
final class ClickDot: NSView {
    var start = 0.0, progress = 0.0, options = Preferences()
    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.current?.cgContext.clear(bounds)
        let animated = options.flag("clickAnimate", true) && !DisplayOptions.current.still
        let tone = options.text("clickColor", "强调色")
        let choices: [String: NSColor] = [
            "蓝色": .systemBlue, "红色": .systemRed, "绿色": .systemGreen, "橙色": .systemOrange, "黄色": .systemYellow,
            "紫色": .systemPurple, "粉色": .systemPink, "灰色": .systemGray,
        ]
        let color = choices[tone] ?? .controlAccentColor
        let inset: CGFloat = 2 + (animated ? (1 - progress) * (1 - progress) * bounds.width * 0.28 : 0)
        let path = NSBezierPath(ovalIn: bounds.insetBy(dx: inset, dy: inset))
        path.lineWidth = 3
        let opacity = animated ? 1 - progress * progress : 1
        if options.text("clickStyle") == "实心" {
            color.withAlphaComponent(0.45 * opacity).setFill()
            path.fill()
        }
        color.withAlphaComponent(opacity).setStroke()
        path.stroke()
    }
}
