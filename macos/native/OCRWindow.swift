import AppKit
import UniformTypeIdentifiers

final class TextPanel: NSObject, NSWindowDelegate, NSTextViewDelegate {
    let panel = makeUtilityWindow("OCR 文字识别", size: CGSize(width: 750, height: 550))
    let editor = NSTextView(), status = NSTextField(labelWithString: "")
    let cancelScan = NSButton(title: "取消识别", target: nil, action: nil)
    func scanProgress(_ visible: Bool) {
        cancelScan.isHidden = !visible
        targetMenu.isHidden = visible
    }
    private func invalidateAttempt() {
        request += 1
        attempt?.cancel()
        attempt = nil
        scanProgress(false)
    }
    @objc func cancelRecognition() {
        invalidateAttempt()
        status.stringValue = "已取消识别"
    }
    var request = 0, original = "", translation = "", source = ""
    var checks = [NSButton]()
    var continuous: Bool { checks[0].state == .on }
    var fixed: Bool { checks[5].state == .on }
    let targetMenu = NSPopUpButton(frame: CGRect(x: 464, y: 514, width: 128, height: 26))
    var lastOptions = [String: Bool](), previousTarget = "", attempt: Task<Void, Never>?
    var lines = [TextLine](), translationMode = false
    func syncOptions() {
        for (id, key) in [0: "continuous", 2: "joinLines", 5: "fixedOCR", 6: "smartJoin"] {
            if lastOptions[key] != prefs.flag(key) {
                checks[id].state = prefs.flag(key) ? .on : .off
                lastOptions[key] = prefs.flag(key)
            }
        }
        let target = prefs.text("target", "自动")
        if previousTarget != target {
            targetMenu.selectItem(at: max(0, targetMenu.indexOfItem(withTitle: target)))
            previousTarget = target
        }
    }
    @objc func changeTarget() {
        guard !original.isEmpty else { return }
        startTranslation(original)
    }
    private func startTranslation(_ text: String) {
        guard !text.isEmpty else { return }
        invalidateAttempt()
        attempt = Task { await translate(text) }
    }
    private var showingTranslation = false

    override init() {
        super.init()
        panel.delegate = self
        panel.contentMinSize = CGSize(width: 610, height: 330)
        guard let root = panel.contentView else { return }
        let box = NSBox(frame: NSRect(x: 20, y: 102, width: 710, height: 402))
        box.boxType = .custom
        box.cornerRadius = 17
        box.borderWidth = 0.7
        box.borderColor = .separatorColor
        box.fillColor = .textBackgroundColor
        box.contentViewMargins = .zero
        box.autoresizingMask = [.width, .height]
        root.addSubview(box)
        let scroll = NSScrollView(frame: CGRect(x: 6, y: 6, width: 698, height: 390))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.autoresizingMask = [.width, .height]
        editor.drawsBackground = false
        editor.setAccessibilityLabel("识别与翻译文本")
        editor.isRichText = false
        editor.allowsUndo = true
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.textContainerInset = CGSize(width: 10, height: 9)
        editor.font = .systemFont(ofSize: 16)
        editor.frame = CGRect(origin: .zero, size: scroll.contentSize)
        editor.maxSize = CGSize(
            width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.containerSize = CGSize(
            width: scroll.contentSize.width, height: CGFloat.greatestFiniteMagnitude)
        editor.delegate = self
        scroll.documentView = editor
        box.contentView?.addSubview(scroll)
        status.frame = CGRect(x: 20, y: 519, width: 434, height: 20)
        status.autoresizingMask = [.minYMargin, .width]
        status.font = .systemFont(ofSize: 13, weight: .medium)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingTail
        status.toolTip = "识别状态"
        root.addSubview(status)
        targetMenu.addItems(withTitles: ["自动", "简体中文", "繁體中文", "英语", "日语", "韩语", "法语", "德语", "西班牙语"])
        targetMenu.target = self
        targetMenu.action = #selector(changeTarget)
        targetMenu.autoresizingMask = [.minXMargin, .minYMargin]
        targetMenu.setAccessibilityLabel("译文语言")
        root.addSubview(targetMenu)
        cancelScan.frame = targetMenu.frame
        cancelScan.autoresizingMask = targetMenu.autoresizingMask
        cancelScan.target = self
        cancelScan.action = #selector(cancelRecognition)
        cancelScan.isHidden = true
        root.addSubview(cancelScan)
        let labels = ["连续识别", "移除空格", "取消换行", "英文标点", "窗口置顶", "固定区域", "智能合段"]
        for (i, x) in [20, 306, 401, 500, 606, 115, 210].enumerated() {
            let toggle = NSButton(
                checkboxWithTitle: labels[i], target: self, action: #selector(didChange(_:)))
            toggle.frame = CGRect(x: x, y: i == 4 ? 519 : 65, width: 95, height: 20)
            toggle.tag = i
            toggle.font = .systemFont(ofSize: 12)
            if i == 4 { toggle.autoresizingMask = [.minXMargin, .minYMargin] }
            if i == 5 { toggle.toolTip = "再次识别时沿用这次的屏幕选区" }
            checks.append(toggle)
            root.addSubview(toggle)
        }
        syncOptions()
        let footer = root.capsule(CGRect(x: 16, y: 9, width: 718, height: 43))
        footer.autoresizingMask = [.width]
        let buttons = [
            ("翻译", 9, 72), ("原文 / 译文", 83, 94), ("再次识别", 179, 84), ("导出…", 265, 62), ("拷贝后关闭", 506, 108),
            ("拷贝", 620, 90),
        ]
        for (i, p) in buttons.enumerated() {
            let button = ActionButton(p.0) { [weak self] in self?.perform(i) }
            button.textAction(primary: i == 5)
            if i == 0 {
                button.image = NSImage(systemSymbolName: "translate", accessibilityDescription: nil)
                button.imagePosition = .imageLeading
            }
            if i == 5 {
                button.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
                button.imagePosition = .imageLeading
            }
            button.frame = CGRect(x: p.1, y: 6, width: p.2, height: 31)
            if i >= 4 { button.autoresizingMask = [.minXMargin] }
            if i == 5 { button.keyEquivalent = "\r" }
            footer.content.addSubview(button)
        }
    }
    private func clearResult() {
        editor.string = ""
        editor.undoManager?.removeAllActions()
        original = ""
        translation = ""
        showingTranslation = false
        source = ""
        lines = []
    }
    func windowWillClose(_ notification: Notification) {
        invalidateAttempt()
        clearResult()
        translationMode = false
        lastOptions = [:]
        previousTarget = ""
        panel.level = .normal
        checks.forEach { $0.state = .off }
        syncOptions()
    }
    func begin(direct: Bool, translating: Bool) -> Int {
        invalidateAttempt()
        status.stringValue = "正在本机识别…"
        panel.title = translating ? "截图翻译" : "OCR 文字识别"
        syncOptions()
        // A continuous run can append only across two consecutive OCR requests.
        if translating || translationMode || !continuous { clearResult() }
        translationMode = translating
        if direct {
            panel.orderOut(nil)
        } else {
            activate()
            panel.makeKeyAndOrderFront(nil)
        }
        return request
    }
    func display(_ text: String, append: Bool, recognized: [TextLine] = []) {
        let rows =
            recognized.isEmpty
            ? text.components(separatedBy: "\n").map { TextLine(text: $0, rect: .zero) } : recognized
        lines = (append && !lines.isEmpty ? lines + [TextLine(text: "", rect: .zero)] : []) + rows
        source = (append && !source.isEmpty ? source + "\n" : "") + text
        reformat()
        editor.undoManager?.removeAllActions()
        status.stringValue = "已识别 \(editor.string.count) 个字符"
    }
    static func format(_ source: String, removeSpaces: Bool, join: Bool, english: Bool) -> String {
        var text = source
        if removeSpaces { text = text.components(separatedBy: .whitespaces).joined() }
        if join { text = text.components(separatedBy: .newlines).joined() }
        if english {
            let mapping: [Character: Character] = [
                "，": ",", "。": ".", "：": ":", "；": ";", "？": "?", "！": "!", "（": "(", "）": ")", "“": "\"",
                "”": "\"", "‘": "'", "’": "'", "【": "[", "】": "]", "、": ",",
            ]
            text = String(text.map { mapping[$0] ?? $0 })
        }
        return text
    }
    func textDidChange(_ notification: Notification) {
        // An edit takes precedence over both pending OCR and pending translations.
        invalidateAttempt()
        status.stringValue = "\(editor.string.count) 个字符"
        if showingTranslation {
            translation = editor.string
        } else {
            source = editor.string
            lines = source.components(separatedBy: "\n").map { TextLine(text: $0, rect: .zero) }
            original = source
            translation = ""
        }
    }
    func reformat() {
        showingTranslation = false
        translation = ""
        original = Self.format(
            checks[6].state == .on && !lines.isEmpty ? Reading.paragraphs(lines) : source,
            removeSpaces: checks[1].state == .on, join: checks[2].state == .on,
            english: checks[3].state == .on)
        editor.string = original
        status.stringValue = "\(original.count) 个字符"
    }
    @objc private func didChange(_ sender: NSButton) {
        if sender.tag == 4 {
            panel.level = sender.state == .on ? .floating : .normal
        } else if sender.tag == 5 {
            status.stringValue = fixed ? "下次沿用上次的 OCR 选区" : "下次可重新框选"
        } else if sender.tag > 0 {
            reformat()
        }
    }
    func showTranslation(_ text: String) {
        translation = text
        editor.string = text
        showingTranslation = true
        status.stringValue = "译文 · \(text.count) 个字符"
    }
    func perform(_ index: Int) {
        let text = editor.string
        switch index {
        case 0:
            startTranslation(original.isEmpty ? text : original)
        case 1:
            guard !translation.isEmpty else {
                status.stringValue = "请先翻译识别结果"
                return
            }
            showingTranslation.toggle()
            editor.string = showingTranslation ? translation : original
            status.stringValue = (showingTranslation ? "译文" : "原文") + " · \(editor.string.count) 个字符"
        case 2:
            panel.orderOut(nil)
            engine.request(translationMode ? "translate" : "ocr")
        case 3:
            let save = NSSavePanel()
            save.allowedContentTypes = [.plainText]
            save.nameFieldStringValue = "识别文字.txt"
            if save.runModal() == .OK, let url = save.url {
                do { try text.write(to: url, atomically: true, encoding: .utf8) } catch {
                    fail(error.localizedDescription)
                }
            }
        default:
            guard !text.isEmpty else { return }
            copyText(text)
            status.stringValue = "已拷贝 \(text.count) 个字符"
            if index == 4 { panel.close() }
        }
    }
}
