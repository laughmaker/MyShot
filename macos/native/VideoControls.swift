import AVFoundation
import AppKit

// Device choices belong to this capture. Never change the Mac's default input.
extension NSPopUpButton {
    func loadDevices(_ media: AVMediaType, enabled: Bool, preference: String? = nil) {
        let audio = media == .audio
        let title = audio ? "麦克风" : "摄像头"
        removeAllItems()
        addItems(withTitles: ["关闭", "系统默认\(title)"])
        if AVCaptureDevice.authorizationStatus(for: media) == .authorized {
            let types: [AVCaptureDevice.DeviceType] =
                audio ? [.microphone, .external] : [.builtInWideAngleCamera, .external]
            let source = AVCaptureDevice.DiscoverySession(
                deviceTypes: types, mediaType: media, position: .unspecified)
            for device in source.devices {
                let item = NSMenuItem(title: device.localizedName, action: nil, keyEquivalent: "")
                item.representedObject = device.uniqueID
                menu?.addItem(item)
            }
        }
        setAccessibilityLabel(title + "来源")
        selectItem(at: enabled ? 1 : 0)
        if enabled, let preference, let id = UserDefaults.standard.string(forKey: preference),
            let item = itemArray.first(where: { $0.representedObject as? String == id })
        {
            select(item)
        }
    }
}

final class VideoControls: GlassSurface {
    let microphone = NSPopUpButton(frame: CGRect(x: 126, y: 191, width: 140, height: 26))
    let camera = NSPopUpButton(frame: CGRect(x: 126, y: 157, width: 140, height: 26))
    let quality = NSPopUpButton(frame: CGRect(x: 126, y: 45, width: 140, height: 26))
    let fps = NSPopUpButton(frame: CGRect(x: 126, y: 11, width: 140, height: 26))
    let delay = NSPopUpButton(frame: CGRect(x: 391, y: 123, width: 83, height: 26))
    let duration = NSTextField(frame: CGRect(x: 127, y: 91, width: 92, height: 22))
    let dimensions = NSTextField(labelWithString: "")
    let rates = [15, 24, 25, 30, 50, 60]
    var toggles: [String: NSButton] = [:]
    weak var overlay: Overlay?
    var compact = false
    let mode = NSPopUpButton(frame: CGRect(x: 126, y: 123, width: 140, height: 26))
    var singleWindow: Bool { mode.indexOfSelectedItem == 1 && overlay?.selectedWindow != nil }
    var lastWindow: CGWindowID?
    var overrides = [String: Any]()
    var controlsForMode = [NSButton]()
    func optionsMenu(_ sender: NSButton, kind: String) {
        let menu = NSMenu()
        let rows: [(String, String, [String])] =
            kind == "clicks"
            ? [
                ("样式", "clickStyle", ["圆环", "实心"]),
                ("颜色", "clickColor", ["强调色", "蓝色", "红色", "绿色", "橙色", "黄色", "紫色", "粉色", "灰色"]),
                ("大小", "clickSize", ["20", "30", "40", "50", "60", "80", "100"]),
            ]
            : [
                ("外观", "modifierTheme", ["自动", "浅色", "深色"]),
                ("大小", "modifierSize", ["40", "50", "60", "70", "80"]),
                ("延迟消失", "modifierDelay", ["0", "1", "2", "3", "5"]),
            ]
        for (name, key, values) in rows {
            let holder = menu.addItem(withTitle: name, action: nil, keyEquivalent: "")
            let items = NSMenu()
            holder.submenu = items
            for value in values {
                let suffix =
                    key == "clickSize"
                    ? " pt" : key == "modifierDelay" ? " 秒" : key == "modifierSize" ? "%" : ""
                let row = items.addItem(
                    withTitle: value + suffix, action: #selector(changeOption(_:)), keyEquivalent: "")
                row.target = self
                row.representedObject = [key, value]
                if let saved = overrides[key] ?? prefs.raw[key] {
                    row.state = String(describing: saved) == value ? .on : .off
                }
            }
        }
        if kind == "clicks" {
            let item = menu.addItem(withTitle: "动画效果", action: #selector(changeOption(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = ["clickAnimate", ""]
            item.state = choices.flag("clickAnimate", true) ? .on : .off
        }
        menu.popUp(positioning: nil, at: CGPoint(x: 0, y: -4), in: sender)
    }
    @objc func changeOption(_ sender: NSMenuItem) {
        guard let values = sender.representedObject as? [String], values.count == 2 else { return }
        if values[0] == "clickAnimate" {
            overrides[values[0]] = sender.state != .on
        } else if let n = Int(values[1]) {
            overrides[values[0]] = n
        } else {
            overrides[values[0]] = values[1]
        }
    }
    @objc func updateMode() {
        guard let host = overlay else { return }
        let single = singleWindow
        toggles["systemAudio"]?.title = single ? "录制应用声音" : "录制系统声音"
        toggles["systemAudio"]?.toolTip = single ? "包括所选应用的其他窗口和标签页" : "包含所选区域内外的系统声音"
        controlsForMode.forEach { $0.isEnabled = !single }
        camera.isEnabled = !single
        toggles["modifiers"]?.isEnabled = !single
        camera.toolTip = single ? "窗口录制只包含所选窗口，切换为区域录制可使用画中画。" : nil
        mode.toolTip = single ? "只捕获选中的窗口，被遮挡后仍能录制。" : "录制区域内可见画面。先单击窗口可以选择窗口录制。"
        let rect = single ? host.selectedWindow!.frame : host.selection
        let size = Recorder.pixelSize(
            rect: rect, scale: quality.titleOfSelectedItem == "标清" ? 1 : host.screen.backingScaleFactor)
        dimensions.stringValue = "\(single ? "窗口":"区域")录屏    \(Int(size.width)) × \(Int(size.height))"
    }

    init(_ host: Overlay) {
        overlay = host
        super.init(frame: CGRect(x: 0, y: 0, width: 608, height: 266), radius: 26)
        let close = ActionButton("", symbol: "xmark.circle.fill") { engine.closeOverlays() }
        close.toolTip = "取消录屏  Esc"
        close.setAccessibilityLabel("取消录屏")
        close.tool("取消录屏")
        close.frame = CGRect(x: 14, y: 232, width: 24, height: 24)
        content.addSubview(close)
        dimensions.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        dimensions.frame = CGRect(x: 46, y: 233, width: 248, height: 20)
        content.addSubview(dimensions)
        func button(_ name: String, _ x: Int, _ w: Int, _ action: @escaping () -> Void) {
            let b = ActionButton(name, action: action)
            b.textAction()
            b.frame = CGRect(x: x, y: 229, width: w, height: 30)
            content.addSubview(b)
        }
        button("全屏", 356, 64) { [weak host] in
            guard let host else { return }
            host.select(host.frameOfImage)
            host.bars()
        }
        button("收起", 424, 70) { [weak self] in
            self?.compact = true
            self?.overlay?.bars()
        }
        button("录屏设置", 498, 99) {
            engine.closeOverlays()
            event("settings", "录屏")
        }
        func title(_ s: String, _ symbol: String, _ x: Int, _ y: Int) {
            let icon = NSImageView(frame: CGRect(x: x, y: y, width: 18, height: 18))
            icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            icon.contentTintColor = .secondaryLabelColor
            content.addSubview(icon)
            let field = NSTextField(labelWithString: s)
            field.frame = CGRect(x: x + 24, y: y, width: 84, height: 18)
            content.addSubview(field)
        }
        title("麦克风", "mic.fill", 17, 195)
        title("摄像头", "video.fill", 17, 161)
        title("录制范围", "macwindow", 17, 127)
        mode.addItems(withTitles: ["所选区域", "仅所选窗口"])
        mode.target = self
        mode.action = #selector(updateMode)
        mode.setAccessibilityLabel("录制范围")
        content.addSubview(mode)
        title("时长上限", "clock", 17, 93)
        title("清晰度", "display", 17, 49)
        title("帧率", "film", 17, 15)
        title("倒计时", "timer", 298, 127)
        let unit = NSTextField(labelWithString: "分钟")
        unit.frame = CGRect(x: 223, y: 92, width: 44, height: 18)
        content.addSubview(unit)
        let formatter = NumberFormatter()
        formatter.allowsFloats = false
        formatter.minimum = 0
        formatter.maximum = 1440
        duration.formatter = formatter
        duration.alignment = .right
        duration.integerValue = prefs.int("maxTime")
        duration.setAccessibilityLabel("录屏时长上限（分钟）")
        duration.toolTip = "0 表示不限时长"
        let hint = NSTextField(labelWithString: "设为 0 时手动停止")
        hint.textColor = .secondaryLabelColor
        hint.font = .systemFont(ofSize: 11)
        hint.frame = CGRect(x: 296, y: 93, width: 180, height: 18)
        content.addSubview(hint)
        microphone.loadDevices(.audio, enabled: prefs.flag("mic"), preference: "videoMicID")
        camera.loadDevices(.video, enabled: prefs.flag("camera"))
        quality.addItems(withTitles: ["超清", "高清", "标清"])
        quality.selectItem(withTitle: prefs.text("quality", "高清"))
        quality.setAccessibilityLabel("清晰度")
        quality.target = self
        quality.action = #selector(updateSize)
        fps.addItems(withTitles: rates.map { "\($0) FPS" })
        fps.selectItem(at: rates.firstIndex(of: prefs.int("fps", 30)) ?? 3)
        fps.setAccessibilityLabel("录制帧率")
        delay.addItems(withTitles: (0...20).map { "\($0) 秒" })
        delay.selectItem(at: min(20, max(0, prefs.int("recordDelay", 3))))
        delay.setAccessibilityLabel("录制倒计时")
        for field in [microphone, camera, quality, fps, delay, duration] { content.addSubview(field) }
        for (key, name, y) in [
            ("systemAudio", "录制系统声音", 192), ("modifiers", "显示修饰键", 158), ("recordCursor", "显示光标", 46),
            ("clicks", "显示鼠标点按", 12),
        ] {
            let b = NSButton(checkboxWithTitle: name, target: nil, action: nil)
            b.frame = CGRect(x: 293, y: y, width: 181, height: 24)
            b.state = prefs.flag(key, key == "recordCursor" || key == "clicks") ? .on : .off
            if key == "modifiers" { b.toolTip = "仅提示正在按住的 ⇧ ⌃ ⌥ ⌘，不读取键入内容" }
            if key == "clicks" {
                if #unavailable(macOS 15) {
                    b.isEnabled = false
                    b.toolTip = "需要 macOS 15 或更高版本"
                }
            }
            if key == "clicks" || key == "modifiers" {
                b.frame.size.width = 156
                let index = controlsForMode.count
                let gear = ActionButton("", symbol: "slider.horizontal.3") { [weak self] in
                    guard let self, self.controlsForMode.indices.contains(index) else { return }
                    self.optionsMenu(self.controlsForMode[index], kind: key)
                }
                gear.frame = CGRect(x: 451, y: y, width: 25, height: 24)
                let title = key == "clicks" ? "点击高亮样式" : "修饰键设置"
                gear.tool(title)
                gear.toolTip = title
                controlsForMode.append(gear)
                content.addSubview(gear)
            }
            toggles[key] = b
            content.addSubview(b)
        }
        let record = ActionButton("", symbol: "record.circle.fill") { [weak host] in host?.finish("record") }
        record.tool("开始录屏")
        record.frame = CGRect(x: 516, y: 101, width: 64, height: 64)
        record.contentTintColor = .systemRed
        record.image = record.image?.withSymbolConfiguration(.init(pointSize: 52, weight: .regular))
        record.setAccessibilityLabel("开始录屏")
        record.toolTip = "开始录屏  ↩"
        content.addSubview(record)
        let caption = NSTextField(labelWithString: "开始录屏")
        caption.font = .systemFont(ofSize: 13, weight: .semibold)
        caption.frame = CGRect(x: 494, y: 77, width: 108, height: 20)
        caption.alignment = .center
        content.addSubview(caption)
        let tip = NSTextField(labelWithString: "回车键 ↩")
        tip.alignment = .center
        tip.font = .systemFont(ofSize: 11)
        tip.textColor = .secondaryLabelColor
        tip.frame = CGRect(x: 494, y: 57, width: 108, height: 18)
        content.addSubview(tip)
        for rect in [
            CGRect(x: 16, y: 224, width: 576, height: 1), CGRect(x: 488, y: 18, width: 1, height: 191),
            CGRect(x: 16, y: 80, width: 458, height: 1), CGRect(x: 16, y: 151, width: 458, height: 1),
        ] {
            let line = NSBox(frame: rect)
            line.boxType = .separator
            content.addSubview(line)
        }
        updateSize()
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc func updateSize() {
        guard let host = overlay else { return }
        if lastWindow != host.selectedWindow?.windowID {
            lastWindow = host.selectedWindow?.windowID
            mode.selectItem(at: lastWindow == nil ? 0 : 1)
        }
        mode.isEnabled = lastWindow != nil
        updateMode()
    }
    func position() {
        guard let host = overlay else { return }
        let area = host.selection
        let below = area.minY - bounds.height - 12
        let above = area.maxY + 45
        let y =
            below >= 14
            ? below : above + bounds.height < host.bounds.height - 28 ? above : area.midY - bounds.height / 2
        let proposed = CGRect(
            x: area.midX - bounds.width / 2, y: y, width: bounds.width, height: bounds.height)
        setFrameOrigin(proposed.bounded(host.bounds.insetBy(dx: 8, dy: 14)).origin)
        updateSize()
    }
    var choices: Preferences {
        var settings = prefs
        for (key, value) in overrides { settings.raw[key] = value }
        for (key, b) in toggles { settings.raw[key] = b.state == .on }
        settings.raw["mic"] = microphone.indexOfSelectedItem > 0
        settings.raw["camera"] = camera.indexOfSelectedItem > 0 && !singleWindow
        if singleWindow { settings.raw["modifiers"] = false }
        settings.raw["cameraID"] = camera.selectedItem?.representedObject as? String
        settings.raw["quality"] = quality.titleOfSelectedItem ?? "高清"
        settings.raw["fps"] = rates[max(0, fps.indexOfSelectedItem)]
        settings.raw["recordDelay"] = max(0, delay.indexOfSelectedItem)
        settings.raw["maxTime"] = max(0, min(1440, duration.integerValue))
        return settings
    }
}

// Display only modifier flags during an explicitly enabled recording. No character events are observed.
final class ModifierGuide {
    let panel: NSPanel
    private let field = NSTextField(labelWithString: "")
    private var timer: Timer?
    private var lastSeen = 0.0
    private var delay = 1.0
    init(in area: CGRect, options: Preferences) {
        delay = Double(options.int("modifierDelay", 1))
        let placement = options.text("modifierPosition", "左下角")
        let width = min(152, area.width - 28)
        let x =
            placement.contains("右")
            ? area.maxX - 14 - width : placement.contains("居中") ? area.midX - width / 2 : area.minX + 14
        let rect = CGRect(
            x: x, y: placement.contains("上") ? area.maxY - 56 : area.minY + 14, width: width, height: 42)
        panel = NSPanel(
            contentRect: rect, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        if options.text("modifierTheme") != "自动" {
            panel.appearance = NSAppearance(named: options.text("modifierTheme") == "深色" ? .darkAqua : .aqua)
        }
        field.font = .systemFont(
            ofSize: min(30, max(14, options.number("modifierSize", 60) * 0.38)), weight: .medium)
        field.alignment = .center
        field.textColor = .labelColor
        field.frame = CGRect(x: 0, y: 7, width: rect.width, height: 30)
        let root = GlassSurface(
            frame: CGRect(origin: .zero, size: rect.size), radius: 21, interactive: false, floating: true)
        root.content.addSubview(field)
        panel.contentView = root
        let t = Timer(timeInterval: 0.06, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        timer = t
        RunLoop.main.add(t, forMode: .common)
    }
    func refresh() {
        guard timer != nil else { return }
        let held = NSEvent.modifierFlags
        let keys: [(NSEvent.ModifierFlags, String)] = [
            (.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘"),
        ]
        let text = keys.compactMap { held.contains($0.0) ? $0.1 : nil }.joined(separator: " ")
        if !text.isEmpty {
            lastSeen = CACurrentMediaTime()
        } else if CACurrentMediaTime() - lastSeen < delay {
            return
        }
        if text == field.stringValue { return }
        field.stringValue = text
        if text.isEmpty { panel.orderOut(nil) } else { panel.orderFrontRegardless() }
    }
    func close() {
        timer?.invalidate()
        timer = nil
        panel.orderOut(nil)
    }
}
