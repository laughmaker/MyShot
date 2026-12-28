import AppKit
import ScreenCaptureKit

// Match a moving band away from fixed navigation bars. All offsets are integer image pixels.
nonisolated struct StripSample {
    let length: Int, columns = 48
    var values: [UInt8]
    init?(_ image: CGImage, horizontal: Bool) {
        length = horizontal ? image.width : image.height
        guard length >= 48 else { return nil }
        let w = horizontal ? length : columns
        let h = horizontal ? columns : length
        var bytes = [UInt8](repeating: 0, count: w * h)
        let ok = bytes.withUnsafeMutableBytes { storage -> Bool in
            guard
                let ctx = CGContext(
                    data: storage.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        values = bytes
        if horizontal {
            for i in 0..<length { for j in 0..<columns { values[i * columns + j] = bytes[j * length + i] } }
        }
    }
    func difference(_ next: Self, _ offset: Int, step: Int) -> Double {
        let margin = max(3, min(length / 10, (length - offset) / 5))
        var sum = 0
        var count = 0
        for i in stride(from: margin, to: length - offset - margin, by: step) {
            for x in stride(from: 3, to: columns - 3, by: 3) {
                let first = values[(i + offset) * columns + x]
                let second = next.values[i * columns + x]
                sum += min(64, abs(Int(first) - Int(second)))
                count += 1
            }
        }
        return Double(sum) / Double(max(count, 1))
    }
    struct Match {
        let distance: Int
        let error: Double
        func better(than other: Self) -> Bool {
            // Periodic backgrounds can match in either direction. Prefer the greater overlap on ties.
            abs(error - other.error) < 0.02 ? distance < other.distance : error < other.error
        }
    }
    func shift(to next: Self) -> Match? {
        guard next.length == length else { return nil }
        let base = difference(next, 0, step: max(1, length / 100))
        if base < 0.12 { return Match(distance: 0, error: base) }
        var best = Double.infinity
        var index = 0
        for i in 1...Int(Double(length) * 0.84) {
            let score = difference(next, i, step: max(1, (length - i) / 38))
            if score < best {
                index = i
                best = score
                if score == 0 { break }
            }
        }
        let full = difference(next, index, step: max(1, (length - index) / 260))
        guard full < max(0.3, min(8, base * 0.52)), index > 0 else { return nil }
        return Match(distance: index, error: full)
    }
}
struct Stitcher {
    var parts: [CGImage] = [], last: StripSample?, extent = 0, reverse: Bool?
    let horizontal: Bool
    init(horizontal: Bool) { self.horizontal = horizontal }
    mutating func add(_ frame: CGImage) throws -> Int {
        guard let sample = StripSample(frame, horizontal: horizontal) else {
            throw ShotError("选区过小，请扩大到至少 48 像素。")
        }
        guard let last else {
            parts = [frame]
            self.last = sample
            extent = sample.length
            return extent
        }
        let forward = reverse == true ? nil : last.shift(to: sample)
        if forward?.distance == 0 { return 0 }
        let backward = reverse == false ? nil : sample.shift(to: last)
        let prepend: Bool
        if let forward, let backward {
            prepend = backward.better(than: forward)
        } else {
            prepend = backward != nil
        }
        guard let match = prepend ? backward : forward else { return -1 }
        let delta = match.distance
        let cross = horizontal ? frame.height : frame.width
        if delta == 0 { return 0 }
        guard extent + delta < 65535, (extent + delta) * cross <= 120_000_000 else {
            throw ShotError("已达到单张图片上限，请完成当前长图。")
        }
        // The join lies inside the overlap, away from fixed headers and footers. Retain only the needed pixels.
        let edge = prepend ? 0 : parts.count - 1
        let old = parts[edge]
        let oldLength = horizontal ? old.width : old.height
        let inset = sample.length / 8
        let remaining = sample.length - inset
        let keep = oldLength + delta - remaining
        func slice(_ img: CGImage, from offset: Int, length: Int) -> CGImage? {
            let r =
                horizontal
                ? CGRect(x: offset, y: 0, width: length, height: img.height)
                : CGRect(x: 0, y: offset, width: img.width, height: length)
            guard length > 0, let cut = img.cropping(to: r) else { return nil }
            return cut.resized(cut.dimensions)
        }
        guard let retained = slice(old, from: prepend ? oldLength - keep : 0, length: keep),
            let added = slice(frame, from: prepend ? 0 : inset, length: remaining)
        else { return -1 }
        parts[edge] = retained
        if prepend { parts.insert(added, at: 0) } else { parts.append(added) }
        reverse = prepend
        self.last = sample
        extent += delta
        return delta
    }
    func result() -> CGImage? {
        let size = pixelSize
        guard size != .zero else { return nil }
        return raster(size) { drawStrips(in: CGRect(origin: .zero, size: size), scale: 1) }
    }
}
func floatingControls(_ size: CGSize, on screen: NSScreen, near area: CGRect? = nil) -> FloatPanel {
    let frame = screen.visibleFrame
    var r = CGRect(
        x: frame.midX - size.width / 2, y: frame.maxY - size.height - 20, width: size.width,
        height: size.height)
    if let a = area {
        r.origin.x = a.midX + screen.frame.minX - size.width / 2
        r.origin.y = a.minY + screen.frame.minY - size.height - 12
        if r.minY < frame.minY { r.origin.y = screen.frame.minY + a.maxY + 12 }
    }
    let p = FloatPanel(
        contentRect: r.bounded(frame.insetBy(dx: 6, dy: 6)), styleMask: [.nonactivatingPanel, .borderless],
        backing: .buffered, defer: false)
    p.isReleasedWhenClosed = false
    p.level = .statusBar
    p.hidesOnDeactivate = false
    p.isOpaque = false
    p.hasShadow = true
    p.backgroundColor = .clear
    p.isMovableByWindowBackground = true
    p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    p.contentView = GlassSurface(
        frame: CGRect(origin: .zero, size: size), radius: size.height / 2, floating: true)
    return p
}
final class LongShot {
    let screen: NSScreen, selection: CGRect, horizontal: Bool, panel: FloatPanel,
        status = NSTextField(labelWithString: "")
    let previewPanel = ScrollPreview.makePanel()
    var preview: ScrollPreview? { previewPanel.contentView as? ScrollPreview }
    var stitch: Stitcher, task: Task<Void, Never>?, edge: NSPanel?
    var autoButton: ActionButton?, center: FloatPanel?, keys: Any?
    private var wheel: AutomaticScroll?
    private var targetWindow = 0
    private var area: CGRect { selection.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY) }
    private var auto: Bool { wheel != nil }
    private var retryButton: ActionButton?, misses = 0, deciding = false
    private(set) var suggestsRetry = false
    private var mosRunning = false
    func recordMatch(_ delta: Int) {
        if delta < 0 { misses += 1 } else { misses = 0 }
        if delta > 0 || misses >= 3 {
            suggestsRetry = delta < 0
            retryButton?.isHidden = !suggestsRetry
            status.setFrameSize(CGSize(width: suggestsRetry ? 106 : 186, height: 20))
        }
    }
    func retry() {
        guard !deciding, suggestsRetry else { return }
        deciding = true
        defer { deciding = false }
        stopWheel()
        let choice = NSAlert()
        choice.messageText = "画面持续变化，拼接未能继续"
        choice.informativeText = "可以保留已经拼好的部分并进入标注。重新框选会放弃当前长图，请先将页面滚回起点，再选择需要滚动的内容。避开动图和固定栏，或试用自动滚轮。"
        choice.addButton(withTitle: "保留并标注")
        choice.addButton(withTitle: "重新框选")
        choice.addButton(withTitle: "取消")
        choice.window.level = .popUpMenu
        let result = choice.runModal()
        guard engine.scroller === self else { return }
        if result == .alertFirstButtonReturn { finish("edit") }
        if result == .alertSecondButtonReturn {
            finish("cancel")
            engine.request(horizontal ? "retryWide" : "retryLong", screen: screen)
        }
    }
    init(screen: NSScreen, rect: CGRect, horizontal: Bool) {
        self.screen = screen
        selection = rect
        self.horizontal = horizontal
        stitch = Stitcher(horizontal: horizontal)
        panel = floatingControls(CGSize(width: 500, height: 48), on: screen, near: rect)
    }
    static let commands: [Int: String] = [
        26: "cancel", 12: "ocr", 15: "edit", 25: "saveAs", 27: "save", 28: "copy",
    ]
    static func operation(key: String, code: UInt16, modifiers: NSEvent.ModifierFlags = []) -> String? {
        if code == 53 { return "cancel" }
        if modifiers.contains(.command) { return ["s": "saveAs", "c": "copy"][key.lowercased()] }
        if [36, 76].contains(code) { return "copy" }
        if code == 49 { return "save" }
        guard !key.isEmpty else { return nil }
        for (id, fallback) in [(12, "o"), (15, "e")]
        where prefs.text("tool_\(id)", fallback) == key.lowercased() { return commands[id] }
        return nil
    }
    static var buttons: [Int] {
        // Continue to honor hidden buttons and custom keys in the scrolling capture panel.
        let ids = ToolLayout.ordered(prefs.text("toolOrder")).filter {
            commands[$0] != nil && $0 != 25 && prefs.flag("visible_\($0)", true)
        }
        return ids.isEmpty ? [26] : ids
    }
    @discardableResult func ingest(_ part: CGImage) throws -> Int {
        let delta = try stitch.add(part)
        recordMatch(delta)
        guard delta > 0 else { return delta }
        if stitch.parts.count > 1 { center?.orderOut(nil) }
        let layout = ScrollPreviewLayout(
            selection: selection.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY),
            visible: screen.visibleFrame, controls: panel.frame, pixels: stitch.pixelSize,
            scale: screen.backingScaleFactor)
        if previewPanel.frame != layout.frame { previewPanel.setFrame(layout.frame, display: false) }
        preview?.update(stitch, layout: layout, scale: screen.backingScaleFactor)
        previewPanel.displayIfNeeded()
        if edge != nil && !previewPanel.isVisible { previewPanel.orderFrontRegardless() }
        return delta
    }
    func begin() {
        let r = selection.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY).insetBy(dx: -2, dy: -2)
        let outline = NSPanel(
            contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
            defer: false)
        outline.setFrame(screen.frame, display: false)
        outline.hidesOnDeactivate = false
        outline.hasShadow = false
        outline.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        outline.ignoresMouseEvents = true
        outline.level = .floating
        outline.isOpaque = false
        outline.backgroundColor = .clear
        outline.contentView = ScrollOutline(size: screen.frame.size, selection: selection)
        outline.orderFrontRegardless()
        edge = outline
        status.stringValue = horizontal ? "向左或向右滚动" : "向上或向下滚动"
        status.frame = CGRect(x: 13, y: 14, width: 186, height: 20)
        mosRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.caldis.Mos").isEmpty
        let direction = horizontal ? "左右" : "上下"
        status.toolTip = "沿同一方向\(direction)缓慢滚动，避免斜滑、动图及固定栏。错位时可回滚或使用自动滚轮。"
        if mosRunning { status.toolTip = "Mos 的平滑滚动可能影响拼接，建议先退出 Mos。" }
        let retry = ActionButton("重试…") { [weak self] in self?.retry() }
        retry.frame = CGRect(x: 122, y: 9, width: 77, height: 30)
        retry.setAccessibilityLabel("保留长图或重新框选")
        retry.isHidden = true
        panel.contentView?.controls.addSubview(retry)
        retryButton = retry
        status.lineBreakMode = .byTruncatingTail
        panel.contentView?.controls.addSubview(status)
        let toggleButton = ActionButton("自动滚轮") { [weak self] in self?.toggle() }
        if prefs.flag("showTooltip", true) {
            toggleButton.toolTip = "将指针放在选区内自动滚动。移出暂停，移回继续。"
        }
        toggleButton.frame = CGRect(x: 204, y: 9, width: 84, height: 30)
        autoButton = toggleButton
        panel.contentView?.controls.addSubview(toggleButton)
        let buttons = Self.buttons
        for (i, id) in buttons.enumerated() {
            guard let command = Self.commands[id] else { continue }
            let (name, symbol) = ToolLayout.info(id)
            let key = prefs.text("tool_\(id)", id == 15 ? "e" : id == 12 ? "o" : "")
            let title = name + (key.isEmpty ? "" : "  \(key.uppercased())")
            let b = ActionButton("", symbol: symbol) { [weak self] in self?.finish(command) }
            b.frame = CGRect(x: 489 - CGFloat(buttons.count - i) * 39, y: 8, width: 36, height: 32)
            if prefs.flag("showTooltip", true) { b.toolTip = title }
            b.setAccessibilityLabel(title)
            if let glyph = CaptureIcon.image(symbol) { b.image = glyph }
            b.tool(title, primary: command == "copy")
            panel.contentView?.controls.addSubview(b)
        }
        if selection.width > 160 && selection.height > 90 {
            let button = ActionButton("自动滚轮") { [weak self] in self?.toggle() }
            button.frame = CGRect(x: 0, y: 0, width: 91, height: 27)
            let mid = FloatPanel(
                contentRect: CGRect(x: r.midX - 45.5, y: r.midY - 13.5, width: 91, height: 27),
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            mid.backgroundColor = .clear
            mid.isOpaque = false
            mid.hidesOnDeactivate = false
            mid.level = .statusBar
            button.useGlassBezel()
            mid.contentView = button
            mid.orderFrontRegardless()
            center = mid
        }
        panel.makeKeyAndOrderFront(nil)
        // Reserve the preview window before enumeration, including for unbundled worker processes.
        previewPanel.setFrameOrigin(r.origin)
        previewPanel.orderFrontRegardless()
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, !self.deciding, e.window === self.panel || e.window === self.center else {
                return e
            }
            if let op = Self.operation(
                key: e.charactersIgnoringModifiers ?? "", code: e.keyCode, modifiers: e.modifierFlags)
            {
                self.finish(op)
                return nil
            }
            return e
        }
        task = Task { [weak self] in
            guard let self else { return }
            do {
                try await Task.sleep(for: .milliseconds(180))
                // The selection overlay has now closed. Bind once, before the user can scroll
                // a different window into this location. The center button may still be visible.
                targetWindow = Self.windowBehindControls(at: CGPoint(x: area.midX, y: area.midY),
                                                         controls: [center, panel, edge, previewPanel])
                let content = try await SCShareableContent.excludingDesktopWindows(
                    false, onScreenWindowsOnly: true)
                guard let display = content.displays.first(where: { $0.displayID == self.screen.displayID })
                else {
                    throw ShotError("显示器不可用。")
                }
                try Task.checkCancellation()
                let filter: SCContentFilter
                if let app = content.applications.first(where: { $0.processID == getpid() }) {
                    filter = SCContentFilter(
                        display: display, excludingApplications: [app], exceptingWindows: [])
                } else {
                    let ids = Set(
                        [
                            panel.windowNumber, edge?.windowNumber, center?.isVisible == true ? center?.windowNumber : nil,
                            previewPanel.windowNumber,
                        ].compactMap { $0 })
                    let excluded = content.windows.filter {
                        ids.contains(Int($0.windowID)) || $0.owningApplication?.processID == getpid()
                    }
                    guard ids.isSubset(of: Set(excluded.map { Int($0.windowID) })) else {
                        throw ShotError("无法排除预览窗口，请重新框选。")
                    }
                    filter = SCContentFilter(display: display, excludingWindows: excluded)
                }
                let config = SCStreamConfiguration()
                config.showsCursor = false
                config.captureResolution = .best
                config.sourceRect = CGRect(
                    x: selection.minX, y: screen.frame.height - selection.maxY,
                    width: selection.width, height: selection.height)
                config.width = max(1, Int((selection.width * screen.backingScaleFactor).rounded()))
                config.height = max(1, Int((selection.height * screen.backingScaleFactor).rounded()))
                while !Task.isCancelled {
                    let part = try await SCScreenshotManager.captureImage(
                        contentFilter: filter, configuration: config)
                    try Task.checkCancellation()
                    guard engine.scroller === self else { return }
                    if deciding {
                        try await Task.sleep(for: .milliseconds(330))
                        continue
                    }
                    let delta = try ingest(part)
                    if delta > 0 {
                        status.stringValue = progress
                        if stitch.parts.count == 1, mosRunning { status.stringValue = "Mos 可能干扰滚动，请先退出" }
                    } else if delta < 0 {
                        stopWheel()
                        status.stringValue = suggestsRetry ? "画面未匹配" : "未匹配，请回滚一小段"
                    }
                    if auto { scroll(after: delta) }
                    try await Task.sleep(for: .milliseconds(wheel?.waiting == false ? 580 : 330))
                }
            } catch is CancellationError {} catch {
                if !Task.isCancelled {
                    stopWheel()
                    status.stringValue = error.localizedDescription
                    autoButton?.isEnabled = false
                    center?.orderOut(nil)
                }
            }
        }
    }
    private var progress: String {
        "\(horizontal ? "横向" : "纵向")  \(stitch.extent) px   ·   \(stitch.parts.count) 帧"
    }
    static func windowBehindControls(at point: CGPoint, controls: [NSWindow?]) -> Int {
        var skip = Set(controls.compactMap { $0?.windowNumber }.filter { $0 > 0 })
        var number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
        while skip.remove(number) != nil {
            number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: number)
        }
        return number
    }
    private func stopWheel(_ message: String? = nil) {
        wheel = nil
        autoButton?.title = "自动滚轮"
        if let message { status.stringValue = message }
    }
    func toggle() {
        guard engine.scroller === self, !deciding else { return }
        center?.orderOut(nil)
        panel.makeKey()
        if auto {
            stopWheel(stitch.parts.isEmpty ? "已停止滚轮" : progress)
            return
        }
        guard AXIsProcessTrusted() else {
            status.stringValue = "自动滚轮需要辅助功能权限"
            return
        }
        if mosRunning {
            guard alert("Mos 可能影响长截图", "若出现错位，可先退出 Mos，再回到起点使用自动滚轮。", approve: "继续滚动"),
                engine.scroller === self else { return }
            mosRunning = false
        }
        wheel = AutomaticScroll()
        autoButton?.title = "停止滚轮"
        status.stringValue = area.contains(NSEvent.mouseLocation) ? "准备滚动…" : "移入选区开始滚动"
    }
    private func scroll(after delta: Int) {
        guard engine.scroller === self, !deciding, !Task.isCancelled, var wheel else { return }
        guard AXIsProcessTrusted() else { return stopWheel("自动滚轮需要辅助功能权限") }
        guard let event = AutomaticScroll.event(
            size: selection.size, horizontal: horizontal, reverse: stitch.reverse == true)
        else { return stopWheel("无法启动滚轮，请手动滚动") }
        let point = event.unflippedLocation
        let inside = AutomaticScroll.accepts(point, in: area, controls: panel.frame, preview: previewPanel.frame)
        let hit = inside ? NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0) : nil
        let settled = NSEvent.pressedMouseButtons == 0
            && event.flags.isDisjoint(with: [.maskCommand, .maskControl, .maskAlternate, .maskShift])
            && CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .mouseMoved) >= 0.12
            && NSEvent.mouseLocation == point
        switch wheel.step(delta: delta, target: targetWindow, underPointer: hit, settled: settled) {
        case .wait:
            self.wheel = wheel
            status.stringValue = inside ? "松开按键并停稳指针" : "移入选区继续滚动"
        case .send:
            event.post(tap: .cgSessionEventTap)
            self.wheel = wheel
            status.stringValue = progress
        case .end:
            stopWheel("已停止滚轮   ·   \(stitch.extent) px")
        case .lostWindow:
            stopWheel("窗口已变化，请重新框选")
        }
    }
    func finish(_ action: String) {
        if action != "cancel" && stitch.parts.isEmpty {
            status.stringValue = "尚未取得首帧"
            return
        }
        stopWheel()
        task?.cancel()
        task = nil
        if let keys {
            NSEvent.removeMonitor(keys)
            self.keys = nil
        }
        panel.orderOut(nil)
        edge?.orderOut(nil)
        center?.orderOut(nil)
        previewPanel.orderOut(nil)
        previewPanel.contentView = nil
        if engine.scroller === self { engine.scroller = nil }
        if action != "cancel" {
            if let image = stitch.result() {
                if action == "edit" {
                    engine.edit(image, stitched: true)
                } else if !engine.deliver(image, action: action, pixelScale: screen.backingScaleFactor, stitched: true) {
                    // A cancelled save must not discard the joined image or restart scrolling.
                    engine.edit(image, stitched: true)
                }
            } else {
                engine.tip("没有截取到可用图像")
            }
        }
    }
}
