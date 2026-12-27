import AppKit

extension Overlay {
    func bars() {
        hideBars()
        guard hasSelection else { return }
        if mode == "gif" && bounds.width >= 512 && bounds.height >= 238 {
            let setup = gifControls ?? GIFControls(self)
            gifControls = setup
            setup.position()
            toolbar = setup
            addSubview(setup)
            return
        }
        if mode == "record" && bounds.width >= 630 && bounds.height >= 310 {
            let setup = videoControls ?? VideoControls(self)
            videoControls = setup
            if !setup.compact {
                setup.position()
                toolbar = setup
                addSubview(setup)
                return
            }
        }
        var buttons: [NSView] = []
        func button(
            _ name: String, _ icon: String, _ chosen: Bool = false, action: @escaping (Overlay) -> Void
        ) {
            let b = ActionButton("", symbol: icon) { [weak self] in
                guard let self else { return }
                if self.textEditor?.isCaption == true { self.completeText() }
                action(self)
            }
            b.tool(name, selected: chosen, primary: icon == "checkmark")
            b.image = b.image?.withSymbolConfiguration(.init(pointSize: 15, weight: .medium))
            if icon == "record.circle" { b.contentTintColor = .systemRed }
            if let glyph = CaptureIcon.image(icon) {
                b.image = glyph
                b.imagePosition = .imageOnly
            }
            buttons.append(b)
        }
        func divider() {
            let line = NSBox()
            line.boxType = .separator
            buttons.append(line)
        }
        func hint(_ i: Int) -> String {
            let key = prefs.text("tool_\(i)")
            return key.isEmpty ? "" : "  \(key.uppercased())"
        }
        if !recording {
            let expanded = liveInk || editing || prefs.flag("expandedTools")
            if expanded { button("选择或移动标注", "cursorarrow", tool == nil) { $0.choose(nil) } }
            let ids = toolIDs
            for id in ids {
                if id == 11 || id == 26 { divider() }
                var (label, symbol) = ToolLayout.info(id)
                if liveInk && id == 26 { label = "结束标注  Esc" }
                if id == 20 && showInline { label = "查看原图" }
                button(label + (id < 23 ? hint(id) : ""), symbol, tool?.rawValue == id) { $0.use(id) }
                if liveInk { (buttons.last as? NSButton)?.toolTip = label + hint(id) }
                if id == 23 || id == 24 {
                    (buttons.last as? NSButton)?.isEnabled = id == 23 ? !undoList.isEmpty : !redoList.isEmpty
                }
            }
            if !liveInk { button("更多工具", "ellipsis.circle") { $0.more() } }
        } else {
            button("全屏", "rectangle.inset.filled") {
                $0.select($0.frameOfImage)
                $0.bars()
            }
            if mode == "gif" {
                button("返回标注", "arrow.uturn.backward") { $0.backFromGIF() }
            } else if let videoControls {
                button("展开录屏面板", "slider.horizontal.3") { view in
                    videoControls.compact = false
                    view.bars()
                }
            } else {
                button("录屏设置", "gearshape") { _ in
                    engine.closeOverlays()
                    event("settings", "录屏")
                }
            }
            divider()
        }
        if recording { button("取消  Esc", "xmark") { _ in engine.closeOverlays() } }
        if recording { button("开始录制  ↩", "record.circle", true) { $0.finish($0.mode) } }
        let bar = strip(buttons)
        toolbar = bar
        if let activeTool, activeTool.retouches {
            palette = retouchBar(activeTool)
        } else if let activeTool, !hidePalette, textEditor == nil {
            var choices: [NSView] = []
            if ![.light, .pixel].contains(activeTool) {
                for (index, code) in [
                    "#ff3b30", "#ff9500", "#ffcc00", "#34c759", "#007aff", "#af52de", "#111111", "#ffffff",
                ].enumerated() {
                    let color = NSColor(code: code)
                    let b = ActionButton("") { [weak self] in
                        self?.tint = color
                        self?.applyStyle()
                    }
                    let label = ["红色", "橙色", "黄色", "绿色", "蓝色", "紫色", "黑色", "白色"][index]
                    b.tool(label)
                    b.setAccessibilitySelected(tint == color)
                    b.image = NSImage(size: CGSize(width: 23, height: 23), flipped: false) {
                        [selected = tint == color] r in
                        let dot = r.insetBy(dx: 3, dy: 3)
                        fill(dot, color, 9)
                        stroke(dot, .separatorColor, 0.5, 9)
                        if selected {
                            stroke(r.insetBy(dx: 0.75, dy: 0.75), .controlAccentColor, 1.5, 11)
                            let check = NSBezierPath()
                            check.move(to: CGPoint(x: 7.5, y: 11.5))
                            check.line(to: CGPoint(x: 10.5, y: 8.5))
                            check.line(to: CGPoint(x: 15.5, y: 15))
                            check.lineWidth = 1.8
                            check.lineCapStyle = .round
                            check.lineJoinStyle = .round
                            ([1, 2, 3, 7].contains(index) ? NSColor.black : .white).setStroke()
                            check.stroke()
                        }
                        return true
                    }
                    b.imagePosition = .imageOnly
                    b.toolTip = label + "  " + code
                    choices.append(b)
                }
                let custom = ActionButton("", symbol: "paintpalette") { [weak self] in self?.showColorPanel()
                }
                custom.tool("自定义颜色与不透明度")
                custom.toolTip = "自定义颜色与不透明度"
                choices.append(custom)
            }
            if activeTool != .light {
                for value: CGFloat in [1, 3, 5, 8, 12] {
                    let b = ActionButton("") { [weak self] in
                        self?.thickness = value
                        self?.applyStyle()
                    }
                    let title =
                        activeTool == .pixel
                        ? "强度 \(Int(value))"
                        : [.number, .text].contains(activeTool)
                            ? "大小 \(Int(12+2*value)) pt" : "线宽 \(Int(value)) pt"
                    b.tool(title, selected: thickness == value)
                    b.imagePosition = .imageOnly
                    b.toolTip = title
                    b.image = NSImage(size: CGSize(width: 22, height: 22), flipped: false) {
                        [chosen = thickness == value] r in
                        let d = value + 3
                        fill(
                            r.insetBy(dx: (22 - d) / 2, dy: (22 - d) / 2), chosen ? .systemBlue : .labelColor,
                            d / 2)
                        return true
                    }
                    choices.append(b)
                }
            }
            if !activeTool.variants.isEmpty {
                let style = ActionButton("", symbol: "slider.horizontal.3") { [weak self] in
                    self?.showStyles()
                }
                let name = "\(activeTool.label)样式 · \(variant.isEmpty ? activeTool.defaultVariant:variant)"
                style.tool(name)
                style.toolTip = name
                choices.append(style)
            }
            if activeTool != .pixel {
                let opacity = ActionButton("", symbol: "circle.lefthalf.filled") { [weak self] in
                    guard let self else { return }
                    self.alpha = self.alpha <= 0.25 ? 1 : self.alpha - 0.20
                    self.applyStyle()
                }
                let label = (activeTool == .light ? "遮罩不透明度" : "不透明度") + " \(Int((alpha*100).rounded()))%"
                opacity.tool(label)
                opacity.toolTip = label
                choices.append(opacity)
            }
            palette = strip(choices)
        }
        if liveInk {
            engine.recorder.showInkControls(self)
            return
        }
        addSubview(bar)
        if let palette { addSubview(palette) }
        positionBars(bar)
    }
    func positionBars(_ bar: NSView) {
        let selection = visibleSelection
        let available = bounds.insetBy(dx: 10, dy: 10)
        let extra = palette.map { $0.frame.height + 8 } ?? 0
        let height = bar.frame.height + extra
        let x = editing ? selection.midX - bar.frame.width / 2 : selection.maxX - bar.frame.width
        let below = selection.minY - height - 12
        let above = selection.maxY + 42
        let isAbove =
            (!editing || viewport.zoom == 1) && below < available.minY && above + height <= available.maxY
        let y = isAbove ? above : below >= available.minY ? below : selection.minY + 14
        let stack = CGRect(
            x: editing && viewport.zoom != 1 ? bounds.midX - bar.frame.width / 2 : x,
            y: editing && viewport.zoom != 1 ? 16 : y,
            width: bar.frame.width, height: height
        ).bounded(available)
        bar.setFrameOrigin(CGPoint(x: stack.minX, y: stack.minY + (isAbove ? 0 : extra)))
        if let palette {
            let px = bar.frame.midX - palette.frame.width / 2
            let py = isAbove ? bar.frame.maxY + 8 : stack.minY
            palette.setFrameOrigin(CGPoint(x: px, y: py))
            palette.frame = palette.frame.bounded(available)
        }
    }
    func strip(_ controls: [NSView]) -> GlassSurface {
        let dividers = CGFloat(controls.filter { $0 is NSBox }.count)
        let count = CGFloat(controls.count) - dividers
        let maxWidth = liveInk ? screen.visibleFrame.width - 24 : bounds.width
        let step = min(35, floor((maxWidth - 36 - dividers * 13) / max(1, count)))
        let width = count * step + dividers * 13 + 16
        let bar = GlassSurface(frame: CGRect(x: 0, y: 0, width: width, height: 46), radius: 23)
        var x: CGFloat = 8
        for b in controls {
            if b is NSBox {
                b.frame = CGRect(x: x + 6, y: 13, width: 1, height: 20)
                x += 13
            } else {
                b.frame = CGRect(x: x, y: 7, width: step - 1, height: 32)
                x += step
            }
            bar.content.addSubview(b)
        }
        return bar
    }
    func more() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let missing = ToolLayout.ordered(prefs.text("toolOrder")).filter { id in
            !toolIDs.contains(id) && prefs.flag("visible_\(id)", true) && supports(id)
        }
        var entries = [(-1, "选择或移动标注")]
        entries += missing.map { ($0, ToolLayout.info($0).0) }
        entries += [(40, "用指定应用打开"), (41, "复制并保存"), (42, "截图翻译"), (43, "精确调整选区…"), (45, "设置标注工具…")]
        if !editing { entries += [(44, "录制视频"), (50, "编辑选区副本…")] }
        entries.append((47, hidePalette ? "显示样式栏" : "收起样式栏"))
        if editing {
            entries += [
                (48, "恢复原图范围"), (49, "居中裁剪为正方形"), (53, "添加截图与排版…"), (51, "画布与输出尺寸…"), (52, "合并标注到图像"),
                (46, "存储为项目…"),
            ]
        }

        for (index, name) in entries {
            if index == 40 { menu.addItem(.separator()) }
            let key = prefs.text("tool_\(index)")
            let item = NSMenuItem(
                title: name, action: #selector(menuChoice(_:)), keyEquivalent: key.lowercased())
            item.keyEquivalentModifierMask = []
            if index == 46 {
                item.keyEquivalent = "s"
                item.keyEquivalentModifierMask = [.command, .shift]
            }
            if (0...29).contains(index) {
                item.image = NSImage(
                    systemSymbolName: ToolLayout.info(index).1, accessibilityDescription: nil)
            }
            if index == 53 {
                item.isEnabled = selection == frameOfImage
                item.toolTip = "恢复原图范围后可以排版。⌘V 从剪贴板添加图片。"
            }
            if index == 52 {
                item.isEnabled =
                    selection == frameOfImage && (!marks.isEmpty || showInline || arrangement != nil)
                item.toolTip = "恢复原图范围后可以合并标注，合并后可用 ⌘Z 撤销。"
            }
            item.tag = index
            item.target = self
            menu.addItem(item)
        }
        resetHint()
        let source = toolbar?.controls.subviews.first { $0.accessibilityLabel() == "更多工具" }
        let point =
            source?.convert(CGPoint(x: 0, y: -6), to: self) ?? CGPoint(x: selection.midX, y: selection.minY)
        menu.popUp(positioning: nil, at: point, in: self)
    }
    @objc func menuChoice(_ item: NSMenuItem) {
        switch item.tag {
        case -1: choose(nil)
        case 44: finish("record")
        case 40: finish("preview")
        case 41: finish("both")
        case 42: finish("translate")
        case 45:
            engine.closeOverlays()
            event("settings", "标注")
        case 43: editSize()
        case 46: saveProject()
        case 50: openEditor()
        case 51: configureCanvas()
        case 52: mergeAnnotations()
        case 53: arrangeImages()
        case 47:
            hidePalette.toggle()
            bars()
        case 48:
            select(frameOfImage)
            bars()
        case 49:
            let side = min(selection.width, selection.height)
            select(
                CGRect(x: selection.midX - side / 2, y: selection.midY - side / 2, width: side, height: side))
            bars()
        default: use(item.tag)
        }
    }
}
