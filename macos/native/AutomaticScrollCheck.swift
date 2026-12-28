import AppKit
import ScreenCaptureKit

extension SelfCheck {
    static func wheelChecks() throws {
        let area = CGRect(x: -2100, y: -60, width: 650, height: 425)
        let bar = CGRect(x: -2090, y: -56, width: 500, height: 48)
        let preview = CGRect(x: -1600, y: 30, width: 146, height: 280)
        func inside(_ point: CGPoint) -> Bool {
            AutomaticScroll.accepts(point, in: area, controls: bar, preview: preview)
        }
        try expect(
            inside(CGPoint(x: -2000, y: 60)) && !inside(CGPoint(x: 10, y: 80))
                && !inside(CGPoint(x: -2080, y: -35)) && !inside(CGPoint(x: -1500, y: 150)),
            "负坐标屏幕只允许选区内滚动，避开另一屏、操作条和预览")
        var wheel = AutomaticScroll()
        let outside = (0..<8).map { _ in wheel.step(delta: 0, target: 7, underPointer: nil, settled: true) }
        try expect(
            outside.allSatisfy { $0 == .wait } && wheel.waiting,
            "工具栏开启后在选区外等待八帧，未发送滚轮，也不判定到底")
        func tick(_ delta: Int = 0, _ hit: Int? = 7, settled: Bool = true) -> AutomaticScroll.Step {
            wheel.step(delta: delta, target: 7, underPointer: hit, settled: settled)
        }
        try expect(
            tick() == .send && tick(80) == .send && tick(0, nil) == .wait && wheel.waiting
                && tick(settled: false) == .wait && tick() == .send && !wheel.waiting,
            "移出或指针未停稳时暂停，回到原窗口继续")
        try expect(
            tick(0, 8) == .lostWindow
                && wheel.step(delta: 0, target: 0, underPointer: 0, settled: true) == .lostWindow,
            "目标被其他窗口遮挡或已消失时不向新窗口滚动")
        wheel = AutomaticScroll()
        try expect(
            tick() == .send && tick() == .send && tick(20) == .send && tick() == .send
                && tick() == .send && tick() == .send && tick() == .end,
            "有效滚动重置计数，发出滚轮后连续四帧未移动才停止")
        for (horizontal, reverse, dx, dy) in [
            (false, false, 0, -75), (false, true, 0, 75),
            (true, false, -134, 0), (true, true, 134, 0),
        ] {
            // A physically moving pointer may cross the sample interval. Only compare stable samples.
            var checked = 0
            for _ in 0..<32 {
                let before = NSEvent.mouseLocation
                guard
                    let event = AutomaticScroll.event(
                        size: CGSize(width: 320, height: 180),
                        horizontal: horizontal, reverse: reverse)
                else { throw ShotError("未能创建自动滚轮事件") }
                guard NSEvent.mouseLocation == before else { continue }
                guard event.unflippedLocation == before,
                    event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == dy,
                    event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2) == dx
                else { throw ShotError("滚轮篡改了指针坐标或滚动轴") }
                checked += 1
            }
            try expect(checked > 0, "原生滚轮 (\(dx), \(dy)) 保留系统指针位置且另一轴为零")
        }
    }

    private final class WheelDocument: NSView {
        override var isFlipped: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            for y in 0..<Int(bounds.height) {
                let value = CGFloat((y * y * 37 + y * 17) % 347) / 347
                fill(CGRect(x: 0, y: y, width: Int(bounds.width), height: 1), NSColor(white: value, alpha: 1))
            }
            for x in 0..<Int(bounds.width) {
                let value = CGFloat((x * x * 31 + x * 11) % 601) / 601
                fill(
                    CGRect(x: x, y: 0, width: 1, height: Int(bounds.height)),
                    NSColor(white: value, alpha: 0.5))
            }
        }
    }

    // Exercise the production wheel events with a real NSScrollView. Never post to the desktop.
    @available(macOS 14.4, *)
    static func liveWheelChecks(_ window: NSPanel, _ screen: NSScreen, _ filter: SCContentFilter) async throws
    {
        let rect = window.frame.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        let view = NSScrollView(frame: CGRect(origin: .zero, size: rect.size))
        view.verticalScrollElasticity = .none
        view.horizontalScrollElasticity = .none
        view.documentView = WheelDocument(frame: CGRect(x: 0, y: 0, width: 570, height: 330))
        let original = window.contentView
        let oldLevel = window.level
        let ignored = window.ignoresMouseEvents
        window.contentView = view
        window.ignoresMouseEvents = false
        window.level = .floating
        let center = CGPoint(x: window.frame.midX, y: window.frame.midY)
        let control = NSPanel(
            contentRect: CGRect(x: center.x - 45, y: center.y - 14, width: 90, height: 28),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        control.level = .statusBar
        control.hidesOnDeactivate = false
        control.contentView = ActionButton("自动滚轮") {}
        control.orderFrontRegardless()
        defer {
            control.orderOut(nil)
            window.ignoresMouseEvents = ignored
            window.level = oldLevel
            window.contentView = original
        }
        try await Task.sleep(for: .milliseconds(140))
        let target = LongShot.windowBehindControls(at: center, controls: [nil, control])
        try expect(
            NSWindow.windowNumber(at: center, belowWindowWithWindowNumber: 0) == control.windowNumber
                && target == window.windowNumber, "自动滚轮按钮覆盖选区时锁定按钮下方的测试窗口")
        control.orderOut(nil)
        window.ignoresMouseEvents = true
        let scale = screen.backingScaleFactor
        let config = SCStreamConfiguration()
        config.width = Int(rect.width * scale)
        config.height = Int(rect.height * scale)
        config.ignoreShadowsSingleWindow = true
        config.showsCursor = false
        func frame() async throws -> CGImage {
            window.displayIfNeeded()
            try await Task.sleep(for: .milliseconds(130))
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        }
        for horizontal in [false, true] {
            var forward: Data?
            for reverse in [false, true] {
                let shot = LongShot(screen: screen, rect: rect, horizontal: horizontal)
                defer { shot.finish("cancel") }
                try shot.ingest(try await frame())
                for _ in 0..<3 {
                    guard
                        let event = AutomaticScroll.event(
                            size: rect.size, horizontal: horizontal, reverse: reverse),
                        let ns = NSEvent(cgEvent: event)
                    else { throw ShotError("不能转换滚轮事件") }
                    let before = view.contentView.bounds.origin
                    view.scrollWheel(with: ns)
                    let delta = try shot.ingest(try await frame())
                    let after = view.contentView.bounds.origin
                    let offset = horizontal ? after.x - before.x : after.y - before.y
                    guard delta == Int((abs(offset) * scale).rounded()),
                        horizontal ? before.y == after.y : before.x == after.x
                    else { throw ShotError("自动滚轮拼接偏移 \(delta) px 与实际移动 \(offset) pt 不符") }
                }
                let expected = Int((horizontal ? 250 : 150) * scale)
                let png = try shot.stitch.result()?.encoded("PNG")
                let direction = horizontal ? (reverse ? "向左" : "向右") : (reverse ? "向上" : "向下")
                try expect(
                    shot.stitch.addedPixels == expected && shot.stitch.reverse == reverse
                        && shot.stitch.parts.count == 3 && shot.preview?.snapshot?.addedPixels == expected
                        && png != nil && (!reverse || png == forward),
                    "实窗滚轮\(direction)拼接 +\(expected) px，边界去重、预览和正反向图像核对")
                forward = png
            }
        }
    }
}
