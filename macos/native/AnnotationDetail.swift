import AppKit

struct Watermark: Codable {
    static let layouts = ["居中", "左上", "顶部居中", "右上", "左侧居中", "右侧居中", "左下", "底部居中", "右下", "平铺"]
    var layout = "右下", angle = 0, spacing = 48
    func paint(_ mark: Mark, in rect: CGRect) {
        let text = mark.text as NSString
        let attributes = mark.attrs
        let size = text.size(withAttributes: attributes)
        let angle = CGFloat(angle) * CGFloat.pi / 180
        let w = abs(cos(angle)) * size.width + abs(sin(angle)) * size.height
        let h = abs(cos(angle)) * size.height + abs(sin(angle)) * size.width
        func drawAt(_ x: CGFloat, _ y: CGFloat) {
            NSGraphicsContext.saveGraphicsState()
            let cg = NSGraphicsContext.current?.cgContext
            cg?.translateBy(x: x, y: y)
            cg?.rotate(by: angle)
            text.draw(at: CGPoint(x: -size.width / 2, y: -size.height / 2), withAttributes: attributes)
            NSGraphicsContext.restoreGraphicsState()
        }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(rect: rect).addClip()
        if layout == "平铺" {
            let gap = max(12, CGFloat(spacing))
            for x in stride(from: rect.minX + gap / 2 + w / 2, through: rect.maxX, by: w + gap) {
                for y in stride(from: rect.minY + gap / 2 + h / 2, through: rect.maxY, by: h + gap) {
                    drawAt(x, y)
                }
            }
        } else {
            let dx = max(0, (rect.width - w) / 2 - 12)
            let dy = max(0, (rect.height - h) / 2 - 12)
            drawAt(
                rect.midX + (layout.contains("左") ? -dx : layout.contains("右") ? dx : 0),
                rect.midY
                    + (layout.contains("上") || layout.contains("顶部")
                        ? dy : layout.contains("下") || layout.contains("底部") ? -dy : 0))
        }
    }
}

extension Overlay {
    func configureWatermark() {
        let existing = marks.firstIndex { $0.watermark != nil }
        var draft =
            existing.map { marks[$0] } ?? savedWatermark
            ?? Mark(tool: .text, points: [.zero], color: tint, width: 4, opacity: 0.4, watermark: Watermark())
        let dialog = NSAlert()
        dialog.messageText = "水印"
        dialog.addButton(withTitle: "应用")
        dialog.addButton(withTitle: "取消")
        let form = NSStackView()
        form.orientation = .vertical
        form.alignment = .leading
        form.spacing = 10
        func row(_ title: String, _ field: NSControl) {
            let label = NSTextField(labelWithString: title)
            label.widthAnchor.constraint(equalToConstant: 80).isActive = true
            field.setAccessibilityLabel(title)
            field.widthAnchor.constraint(equalToConstant: 230).isActive = true
            form.addArrangedSubview(NSStackView(views: [label, field]))
        }
        let enabled = NSButton(checkboxWithTitle: "显示水印", target: nil, action: nil)
        enabled.state = .on
        form.addArrangedSubview(enabled)
        let input = NSTextField(string: draft.text)
        input.placeholderString = "输入水印文字"
        row("文字", input)
        func pick(_ label: String, _ values: [String], _ value: String) -> NSPopUpButton {
            let field = NSPopUpButton()
            field.addItems(withTitles: values)
            field.selectItem(withTitle: value)
            row(label, field)
            return field
        }
        let style = draft.watermark ?? Watermark()
        let layout = pick("布局", Watermark.layouts, style.layout)
        let family = pick(
            "字体", ["系统默认"] + NSFontManager.shared.availableFontFamilies,
            draft.family.isEmpty ? "系统默认" : draft.family)
        let size = pick(
            "字号", [14, 16, 18, 20, 24, 30, 36, 48, 60, 72].map(String.init), String(Int(12 + draft.width * 2))
        )
        let color = pick("颜色", ["当前颜色", "黑色", "白色", "灰色", "红色", "蓝色"], "当前颜色")
        let opacity = pick("不透明度", (1...10).map { "\($0*10)%" }, "\(Int((draft.opacity*100).rounded()))%")
        let angle = pick("角度", stride(from: -90, through: 90, by: 15).map { "\($0)°" }, "\(style.angle)°")
        let gap = pick("间距", [12, 24, 36, 48, 60, 80, 120, 160].map(String.init), String(style.spacing))
        form.setFrameSize(form.fittingSize)
        dialog.accessoryView = form
        dialog.window.initialFirstResponder = input
        dialog.window.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        guard dialog.runModal() == .alertFirstButtonReturn else { return }
        draft.text = String(input.stringValue.prefix(256))
        draft.opacity = CGFloat(opacity.indexOfSelectedItem + 1) / 10
        draft.watermark = Watermark(
            layout: layout.titleOfSelectedItem ?? "居中", angle: angle.indexOfSelectedItem * 15 - 90,
            spacing: Int(gap.titleOfSelectedItem ?? "48") ?? 48)
        draft.width = CGFloat((Int(size.titleOfSelectedItem ?? "20") ?? 20) - 12) / 2
        draft.family = family.indexOfSelectedItem == 0 ? "" : (family.titleOfSelectedItem ?? "")
        draft.color =
            [draft.color, .black, .white, .gray, .systemRed, .systemBlue][max(0, color.indexOfSelectedItem)]
        savedWatermark = draft
        checkpoint()
        current = nil
        if let existing { marks.remove(at: existing) }
        if enabled.state == .on && !draft.text.isEmpty { marks.append(draft) }
        needsDisplay = true
        bars()
    }
    func addFontOptions(_ menu: NSMenu, for kind: Tool) {
        let host = menu.addItem(withTitle: "字体", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        host.submenu = submenu
        for name in ["系统默认"] + NSFontManager.shared.availableFontFamilies {
            let option = submenu.addItem(
                withTitle: name, action: #selector(fontSelected(_:)), keyEquivalent: "")
            option.target = self
            option.state = name == (selectedFamily.isEmpty ? "系统默认" : selectedFamily) ? .on : .off
        }
        if kind == .text && (variant == "描边" || variant == "底色") {
            let button = menu.addItem(withTitle: "底色或描边颜色…", action: #selector(pickAccent), keyEquivalent: "")
            button.target = self
        }
    }
    @objc func fontSelected(_ sender: NSMenuItem) {
        selectedFamily = sender.title == "系统默认" ? "" : sender.title
        if let activeTool {
            families[activeTool] = selectedFamily
            let preference = activeTool == .number ? "noteFont" : "textFont"
            engine.preferences.raw[preference] = selectedFamily
            event(preference, selectedFamily)
        }
        applyStyle()
    }
    @objc func pickAccent() {
        showColorPanel()
        let picker = NSColorPanel.shared
        picker.color = styleColor ?? tint
        picker.setAction(#selector(accentSelected(_:)))
    }
    @objc func accentSelected(_ sender: NSColorPanel) {
        styleColor = sender.color
        savedTextAccent = styleColor
        applyStyle()
    }
    func changeAspect(_ key: String) -> Bool {
        guard !editing && !liveInk && mode != "color" else { return false }
        if hasSelection { guard case .select = drag else { return false } }
        let presets: [String: CGSize] = [
            "0": .zero, "1": CGSize(width: 1, height: 1), "2": CGSize(width: 4, height: 3),
            "3": CGSize(width: 3, height: 2), "4": CGSize(width: 16, height: 9),
            "5": CGSize(width: 9, height: 16), "6": CGSize(width: 3, height: 4),
        ]
        guard let aspect = presets[key] else { return false }
        aspectLock = aspect
        if case .select = drag { selection = selectionRect(cursorPoint) }
        hud?.updateRatio(aspect)
        needsDisplay = true
        return true
    }
    func selectionRect(_ point: CGPoint) -> CGRect {
        guard aspectLock.width > 0 else { return anchor.rect(to: point).integral.intersection(frameOfImage) }
        let delta = point - anchor
        let sx: CGFloat = delta.x < 0 ? -1 : 1
        let sy: CGFloat = delta.y < 0 ? -1 : 1
        let maxWidth = sx < 0 ? anchor.x - frameOfImage.minX : frameOfImage.maxX - anchor.x
        let maxHeight = sy < 0 ? anchor.y - frameOfImage.minY : frameOfImage.maxY - anchor.y
        let ratio = aspectLock.width / aspectLock.height
        let width = min(maxWidth, maxHeight * ratio, max(abs(delta.x), abs(delta.y) * ratio))
        return anchor.rect(to: anchor + CGPoint(x: sx * width.rounded(), y: sy * (width / ratio).rounded()))
            .intersection(frameOfImage)
    }
    func cycleWindow(_ step: Int) {
        let candidates = windows.filter { screen.localRect($0.frame).contains(cursorPoint) }
        guard !candidates.isEmpty else { return }
        let index = candidates.firstIndex { $0.windowID == hover?.windowID } ?? 0
        hover = candidates[(index + step + candidates.count) % candidates.count]
        needsDisplay = true
    }
    func editSize() {
        if let value = inputText(
            "宽度 × 高度（像素）", initial: "\(Int(selection.width*scale)) × \(Int(selection.height*scale))")
        {
            let values = value.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
            if values.count == 2 && values.allSatisfy({ $0 > 1 && $0 < 65536 }) {
                var r = selection
                r.size = CGSize(width: CGFloat(values[0]) / scale, height: CGFloat(values[1]) / scale)
                selection = r.bounded(frameOfImage)
                bars()
                needsDisplay = true
            }
        }
    }
}
