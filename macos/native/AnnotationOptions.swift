import AppKit

// Stable ids are shared with NSH. Moving or hiding a button never reassigns its shortcut.
enum ToolLayout {
    static let order = [
        0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 11, 23, 24, 12, 26, 13, 14, 16, 17, 18, 19, 20, 22, 15, 10, 21, 25, 27,
        28, 29,
    ]
    static let compact: Set<Int> = [0, 1, 2, 3, 4, 5, 6, 7, 8, 11, 23, 12, 26, 13, 27, 28, 29]
    static let operations: [Int: (String, String)] = [
        11: ("贴图", "pin.fill"), 12: ("文字识别", "text.viewfinder"), 13: ("长截图", "arrow.up.and.down.square"),
        14: ("横向长截图", "arrow.left.and.right.square"), 15: ("标注编辑器", "square.and.pencil"),
        16: ("录制 GIF", "film"),
        17: ("水印", "text.badge.star"), 18: ("抠图", "person.crop.rectangle"), 19: ("擦除文字", "eraser"),
        20: ("原位翻译", "translate"), 21: ("清空标注", "trash"),
        23: ("撤销  ⌘Z", "arrow.uturn.backward"), 24: ("重做  ⇧⌘Z", "arrow.uturn.forward"),
        25: ("另存为…  ⌘S", "square.and.arrow.down.on.square"), 26: ("取消  Esc", "xmark"),
        27: ("保存  空格", "square.and.arrow.down"), 28: ("复制  ↩", "checkmark"), 29: ("更新贴图  ↩", "checkmark"),
    ]
    static func info(_ id: Int) -> (String, String) {
        if let tool = Tool(rawValue: id) { return (tool.label, tool.symbol) }
        return operations[id] ?? ("更多工具", "ellipsis.circle")
    }
    static func ordered(_ encoded: String) -> [Int] {
        var seen = Set<Int>()
        return (encoded.split(separator: ",").compactMap { Int($0) } + order).filter {
            order.contains($0) && seen.insert($0).inserted
        }
    }
}

extension Tool {
    var variants: [String] {
        switch self {
        case .box: ["矩形", "圆角", "实心", "实心圆角"]
        case .oval: ["椭圆", "实心"]
        case .arrow: ["渐宽箭头", "可弯箭头", "等宽箭头", "双向箭头"]
        case .line: ["实线", "虚线"]
        case .pen: ["纯色", "荧光笔", "马赛克", "高斯模糊"]
        case .pixel: ["马赛克", "高斯模糊"]
        case .text: ["无", "底色", "描边"]
        case .number: ["水滴形", "圆形"]
        case .light: ["矩形", "椭圆"]
        case .measure: ["原图像素", "逻辑点", "角度"]
        case .zoom: ["2×", "3×", "4×"]
        case .repair, .erase, .cutout: []
        }
    }
    var defaultVariant: String {
        let key: [Tool: String] = [
            .arrow: "arrowMode", .pen: "penMode", .pixel: "mosaicMode", .text: "textMode",
            .number: "stepMode", .light: "highlightMode", .measure: "measureMode",
        ]
        if self == .box {
            return variants[(prefs.flag("boxRound") ? 1 : 0) + (prefs.flag("boxFill") ? 2 : 0)]
        }
        if self == .oval && prefs.flag("ovalFill") { return "实心" }
        if let name = key[self], variants.contains(prefs.text(name)) { return prefs.text(name) }
        return variants.first ?? ""
    }
}

extension Overlay {
    var activeTool: Tool? {
        if let current, marks.indices.contains(current) { return marks[current].tool }
        return tool
    }
    func supports(_ id: Int) -> Bool {
        if liveInk { return (0...10).contains(id) || [21, 23, 24, 26].contains(id) }
        if id == 10 || id == 21 || id == 15 { return false }
        if editing && [13, 14, 16].contains(id) { return false }
        let updating = engine.pinSource != nil && prefs.flag("pinUpdate", true)
        return !(id == 29 && !updating || id == 28 && updating)
    }
    var toolIDs: [Int] {
        let expanded = liveInk || editing || prefs.flag("expandedTools")
        return ToolLayout.ordered(prefs.text("toolOrder")).filter { id in
            supports(id) && prefs.flag("visible_\(id)", true)
                && (expanded || ToolLayout.compact.contains(id) || id == tool?.rawValue)
        }
    }
    func loadStyle(for kind: Tool) {
        selectedFamily = families[kind] ?? prefs.text(kind == .number ? "noteFont" : "textFont")
        if kind != .text && kind != .number { selectedFamily = "" }
        styleColor = kind == .text ? savedTextAccent : nil
        variant = variants[kind] ?? kind.defaultVariant
        solid = variant.hasPrefix("实心") || variant == "底色" || (kind == .pixel && variant == "高斯模糊")
        alpha = kind == .light ? CGFloat(prefs.int("maskOpacity", 45)) / 100 : 1
        if let previous = styles[kind] {
            tint = previous.0
            thickness = previous.1
            alpha = previous.2
        } else {
            tint = NSColor(code: prefs.text("inkColor", "#ff3b30"))
            thickness = prefs.number("thickness", 3)
        }
    }
    func setStyle(_ name: String) {
        guard let kind = activeTool, kind.variants.contains(name) else { return }
        variant = name
        variants[kind] = name
        solid = variant.hasPrefix("实心") || variant == "底色" || (kind == .pixel && variant == "高斯模糊")
        applyStyle()
    }
    func showStyles() {
        guard let kind = activeTool, let palette else { return }
        let menu = NSMenu()
        for name in kind.variants {
            let item = menu.addItem(withTitle: name, action: #selector(styleChoice(_:)), keyEquivalent: "")
            item.target = self
            item.state = name == variant ? .on : .off
        }
        if kind == .text || kind == .number {
            menu.addItem(.separator())
            addFontOptions(menu, for: kind)
        }
        if kind == .number {
            menu.addItem(.separator())
            let entry = menu.addItem(withTitle: "设置步骤序号…", action: #selector(editNumber), keyEquivalent: "")
            entry.target = self
        }
        menu.popUp(positioning: nil, at: CGPoint(x: palette.bounds.maxX - 78, y: -4), in: palette)
    }
    @objc func styleChoice(_ item: NSMenuItem) { setStyle(item.title) }
    @objc func editNumber() {
        let old = current.flatMap { marks.indices.contains($0) ? Int(marks[$0].text) : nil } ?? nextNumber
        guard let input = inputText("步骤序号", initial: String(old)), let value = Int(input),
            (1...9999).contains(value)
        else { return }
        if let i = current, marks.indices.contains(i), marks[i].tool == .number {
            checkpoint()
            marks[i].text = String(value)
            nextNumber = value + 1
            needsDisplay = true
        } else {
            nextNumber = value
        }
    }
    func showColorPanel() {
        let picker = NSColorPanel.shared
        picker.showsAlpha = true
        picker.isContinuous = false
        picker.color = tint.withAlphaComponent(alpha)
        picker.setTarget(self)
        picker.setAction(#selector(colorSelected(_:)))
        picker.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        picker.orderFront(nil)
    }
    @objc func colorSelected(_ picker: NSColorPanel) {
        tint = picker.color.withAlphaComponent(1)
        alpha = picker.color.alphaComponent
        applyStyle()
    }
}
