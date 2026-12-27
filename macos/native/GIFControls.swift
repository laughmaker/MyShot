import AppKit
import ScreenCaptureKit

// Keep the original selection and annotations while the user tries another capture area.
struct GIFReturnState {
    let mode: String
    let selection: CGRect
    let window: SCWindow?
    let layer: CGImage?
    let tool: Tool?
    let current: Int?
    let translation: CGImage?
    let showTranslation: Bool
}

extension Overlay {
    func prepareGIF() {
        guard hasSelection, !recording, !editing, !liveInk else { return }
        guard retouchTask == nil, inlineTask == nil else {
            engine.tip("请等待图像处理结束，或先取消处理")
            return
        }
        completeText()
        gifReturn = GIFReturnState(
            mode: mode, selection: selection, window: selectedWindow,
            layer: windowLayer, tool: tool, current: current,
            translation: inlineImage, showTranslation: showInline)
        mode = "gif"
        tool = nil
        current = nil
        selectedWindow = nil
        windowLayer = nil
        bars()
        needsLayout = true
        needsDisplay = true
    }
    func backFromGIF() {
        guard mode == "gif" else { return }
        if let previous = gifReturn {
            mode = previous.mode
            selection = previous.selection
            selectedWindow = previous.window
            windowLayer = previous.layer
            tool = previous.tool
            current = previous.current
            inlineImage = previous.translation
            showInline = previous.showTranslation
        } else {
            mode = "area"
        }
        gifReturn = nil
        bars()
        needsLayout = true
        needsDisplay = true
        window?.makeFirstResponder(self)
    }
}

final class GIFControls: GlassSurface {
    private weak var host: Overlay?
    let fps = NSPopUpButton()
    let outputScale = NSPopUpButton()
    let countdown = NSPopUpButton()
    let cursor = NSButton(checkboxWithTitle: "显示光标", target: nil, action: nil)
    let clicks = NSButton(checkboxWithTitle: "显示鼠标点击", target: nil, action: nil)
    let title = NSTextField(labelWithString: "")
    private let rates = [5, 10, 12, 15, 20, 24, 30]
    private let scales = [25, 50, 75, 100]
    var choices: Preferences {
        var result = prefs
        result.raw["gifFPS"] = rates[max(0, fps.indexOfSelectedItem)]
        result.raw["gifScale"] = scales[max(0, outputScale.indexOfSelectedItem)]
        result.raw["gifDelay"] = max(0, countdown.indexOfSelectedItem)
        result.raw["gifCursor"] = cursor.state == .on
        result.raw["gifClicks"] = clicks.state == .on
        return result
    }
    init(_ view: Overlay) {
        host = view
        super.init(frame: CGRect(x: 0, y: 0, width: 492, height: 208), radius: 24)
        title.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        title.frame = CGRect(x: 19, y: 171, width: 276, height: 22)
        content.addSubview(title)
        let full = ActionButton("全屏") { [weak view] in
            guard let view else { return }
            view.select(view.frameOfImage)
            view.bars()
        }
        full.textAction()
        full.frame = CGRect(x: 306, y: 165, width: 56, height: 30)
        content.addSubview(full)
        let back = ActionButton("返回标注", symbol: "arrow.uturn.backward") { [weak view] in view?.backFromGIF() }
        back.textAction()
        back.frame = CGRect(x: 365, y: 165, width: 111, height: 30)
        back.setAccessibilityLabel("返回标注")
        content.addSubview(back)
        let line = NSBox(frame: CGRect(x: 18, y: 158, width: 456, height: 1))
        line.boxType = .separator
        content.addSubview(line)
        func popup(_ label: String, _ menu: NSPopUpButton, x: Int, items: [String], selected: Int) {
            let field = NSTextField(labelWithString: label)
            field.textColor = .secondaryLabelColor
            field.frame = CGRect(x: x + 2, y: 125, width: 130, height: 21)
            content.addSubview(field)
            menu.frame = CGRect(x: x, y: 94, width: 140, height: 27)
            menu.addItems(withTitles: items)
            menu.selectItem(at: selected)
            menu.setAccessibilityLabel(label)
            content.addSubview(menu)
        }
        popup(
            "帧率", fps, x: 17, items: rates.map { "\($0) FPS" },
            selected: rates.firstIndex(of: prefs.int("gifFPS", 10)) ?? 1)
        popup(
            "缩放", outputScale, x: 176, items: scales.map { "\($0)%" },
            selected: scales.firstIndex(of: prefs.int("gifScale", 100)) ?? 3)
        outputScale.target = self
        outputScale.action = #selector(updateSize)
        popup(
            "倒计时", countdown, x: 335, items: ["不延时"] + (1...20).map { "\($0) 秒" },
            selected: min(20, max(0, prefs.int("gifDelay", 3))))
        cursor.state = prefs.flag("gifCursor", true) ? .on : .off
        clicks.state = prefs.flag("gifClicks", true) ? .on : .off
        cursor.frame = CGRect(x: 18, y: 58, width: 141, height: 24)
        clicks.frame = CGRect(x: 177, y: 58, width: 151, height: 24)
        content.addSubview(cursor)
        content.addSubview(clicks)
        let note = NSTextField(labelWithString: "最长 1 分钟，不录制声音")
        note.font = .systemFont(ofSize: 12)
        note.textColor = .secondaryLabelColor
        note.frame = CGRect(x: 19, y: 19, width: 205, height: 20)
        content.addSubview(note)
        let cancel = ActionButton("取消") { engine.closeOverlays() }
        cancel.textAction()
        cancel.frame = CGRect(x: 264, y: 13, width: 76, height: 32)
        content.addSubview(cancel)
        let record = ActionButton("开始录制", symbol: "record.circle") { [weak view] in view?.finish("gif") }
        record.textAction(primary: true)
        record.frame = CGRect(x: 347, y: 12, width: 126, height: 34)
        record.setAccessibilityLabel("开始录制 GIF")
        record.toolTip = "开始录制 GIF  ↩"
        content.addSubview(record)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc func updateSize() {
        guard let host else { return }
        let pixels = Recorder.pixelSize(
            rect: host.selection,
            scale: host.screen.backingScaleFactor * CGFloat(choices.int("gifScale")) / 100)
        title.stringValue = "录制 GIF    \(Int(pixels.width)) × \(Int(pixels.height))"
    }
    func position() {
        guard let host else { return }
        updateSize()
        let area = host.selection
        let below = area.minY - 12 - frame.height
        let above = area.maxY + 44
        let y =
            below > 14
            ? below : above + frame.height < host.bounds.height - 14 ? above : area.midY - frame.height / 2
        let rect = CGRect(x: area.midX - frame.width / 2, y: y, width: frame.width, height: frame.height)
        setFrameOrigin(rect.bounded(host.bounds.insetBy(dx: 8, dy: 10)).origin)
    }
}
