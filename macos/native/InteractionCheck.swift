import AppKit
import ScreenCaptureKit

extension SelfCheck {
    static func stepChecks(_ screen: NSScreen, _ root: URL) throws {
        let original = engine.preferences
        defer { engine.preferences = original }
        engine.preferences.raw["stepMode"] = "水滴形"
        engine.preferences.raw["tool_7"] = "8"
        let page = CGRect(x: 0, y: 0, width: 576, height: 248)
        let source = raster(page.size, scale: 2) {
            fill(page, .white)
            printAt("导出图片", CGPoint(x: 42, y: 185), 22, NSColor(code: "#16171a"), bold: true)
            for (title, x) in [("PNG", 44), ("保存到下载文件夹", 294)] {
                let box = CGRect(x: x, y: 48, width: 228, height: 42)
                fill(box, NSColor(code: "#f3f4f7"), 10)
                stroke(box, NSColor(code: "#dedfe3"), 0.5, 10)
                printAt(title, box.origin + CGPoint(x: 14, y: 11), 15, NSColor(code: "#22242a"), bold: true)
                printAt("⌄", box.origin + CGPoint(x: 200, y: 13), 17, NSColor(code: "#555862"))
            }
        }!
        let view = Overlay(screen: screen, source: source, mode: "area", windows: [])
        let panel = FloatPanel(
            contentRect: CGRect(x: 0, y: 0, width: 760, height: 536), styleMask: [.borderless],
            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = view
        defer { panel.contentView = nil }
        let origin = CGPoint(x: 86, y: 166)
        view.frameOfImage = CGRect(origin: origin, size: page.size)
        view.select(view.frameOfImage)
        func mouse(_ event: NSEvent.EventType, _ point: CGPoint, _ count: Int) -> NSEvent {
            NSEvent.mouseEvent(
                with: event, location: view.viewport.onScreen(point), modifierFlags: [], timestamp: 0,
                windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: count, pressure: 1
            )!
        }
        func gesture(_ p: CGPoint, to q: CGPoint? = nil, count: Int = 1) {
            view.mouseDown(with: mouse(.leftMouseDown, p, count))
            if let q {
                view.mouseDragged(with: mouse(.leftMouseDragged, p + (q - p).scaled(0.4), count))
                view.mouseDragged(with: mouse(.leftMouseDragged, q, count))
            }
            view.mouseUp(with: mouse(.leftMouseUp, q ?? p, count))
        }
        func key(_ code: UInt16, _ characters: String, shift: Bool = false) -> NSEvent {
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: shift ? [.shift] : [], timestamp: 0,
                windowNumber: panel.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
        }
        let first = origin + CGPoint(x: 61, y: 113)
        let second = origin + CGPoint(x: 311, y: 113)
        view.keyDown(with: key(28, "8"))
        gesture(first)
        guard let editor = view.textEditor, let pin = view.marks.first else { throw ShotError("点击序号后缺少输入框") }
        try expect(
            view.tool == .number && pin.text == "1" && pin.variant == "水滴形" && editor.isCaption
                && panel.firstResponder === editor && editor.frame.minX > pin.area.maxX
                && view.selection.contains(editor.frame) && view.toolbar != nil && view.palette == nil,
            "按 8 添加步骤，右侧原生说明框获得焦点，工具栏仍可用")
        editor.insertText("选择格式", replacementRange: NSRange(location: 0, length: 0))
        editor.keyDown(with: key(36, "\r"))
        try expect(
            view.textEditor == nil && view.marks[0].caption == "选择格式" && view.marks[0].points.count == 2
                && view.undoList.count == 1 && panel.firstResponder === view, "回车提交中文，序号和首次说明只占一次撤销")
        view.undo()
        let removed = view.marks.isEmpty && view.nextNumber == 1
        view.undo(true)
        try expect(removed && view.marks.first?.caption == "选择格式" && view.nextNumber == 2, "撤销、重做同时恢复序号和说明")
        let before = view.marks[0]
        gesture(first)
        try expect(
            view.marks.count == 1 && view.undoList.count == 1 && view.nextNumber == 2 && view.current == 0,
            "步骤工具仍开启时，按一下已有标记不重叠也不消耗撤销")
        let offset = CGPoint(x: 22, y: 10)
        gesture(first + CGPoint(x: 3, y: 0), to: first + CGPoint(x: 3, y: 0) + offset, count: 2)
        try expect(
            view.marks.count == 1 && view.marks[0].points == before.points.map { $0 + offset }
                && view.undoList.count == 2 && view.textEditor?.string == "选择格式"
                && panel.firstResponder === view.textEditor, "已确认的步骤再次拖动后，原说明框在新位置可直接续写")
        view.textEditor?.insertText("！", replacementRange: NSRange(location: NSNotFound, length: 0))
        view.textEditor?.keyDown(with: key(36, "\r"))
        try expect(view.marks[0].caption == "选择格式！" && view.undoList.count == 3, "拖动后直接打字，回车提交到同一序号")
        view.undo()
        try expect(view.marks[0].caption == "选择格式" && view.marks[0].start == first + offset, "撤销续写保留移动")
        view.undo()
        let label = view.marks[0].end
        let moved = label + CGPoint(x: -8, y: 28)
        gesture(label, to: moved)
        let step = view.marks[0]
        try expect(
            step.start == first && step.end == moved && step.connector(to: step.captionBox!) != nil
                && view.draggableMark(at: moved) == 0, "独立移动说明保留序号，虚线跟随文字")
        gesture(moved, count: 2)
        try expect(view.textEditor?.string == "选择格式" && view.marks.count == 1, "双击说明进入原文编辑")
        view.textEditor?.string = "不保留"
        view.textEditor?.keyDown(with: key(53, "\u{1b}"))
        try expect(view.marks[0].caption == "选择格式" && view.marks[0].end == moved, "Esc 保留修改前的说明和位置")
        gesture(second)
        guard let next = view.textEditor else { throw ShotError("第二步输入框未开启") }
        view.layoutSubtreeIfNeeded()
        if let bitmap = view.bitmapImageRepForCachingDisplay(in: view.selection) {
            view.cacheDisplay(in: view.selection, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(
                to: root.appendingPathComponent("step-input.png"))
        }
        let shift = CGPoint(x: 6, y: 0)
        let initialBox = next.frame
        let undoCount = view.undoList.count
        view.mouseDown(with: mouse(.leftMouseDown, second, 1))
        view.mouseDragged(with: mouse(.leftMouseDragged, second + offset, 1))
        try expect(
            view.textEditor === next && panel.firstResponder === next && next.superview === view
                && next.frame == initialBox.offsetBy(dx: offset.x, dy: offset.y),
            "拖动空序号期间输入框逐帧跟随，保留同一个文本视图和焦点")
        view.mouseUp(with: mouse(.leftMouseUp, second + offset, 1))
        next.insertText("选择位置", replacementRange: NSRange(location: 0, length: 0))
        next.setSelectedRange(NSRange(location: 2, length: 0))
        gesture(second + offset, to: second + shift)
        try expect(
            view.marks.count == 2 && view.textEditor === next && next.string == "选择位置"
                && panel.firstResponder === next && next.selectedRange() == NSRange(location: 2, length: 0)
                && view.marks[1].start == second + shift && view.nextNumber == 3,
            "再次拖动保留未提交文字、光标和编号")
        next.insertText("保存", replacementRange: NSRange(location: NSNotFound, length: 0))
        next.keyDown(with: key(36, "\r"))
        try expect(
            view.marks[1].caption == "选择保存位置" && view.undoList.count == undoCount
                && view.marks[1].captionBox!.minX > view.marks[1].area.maxX,
            "新步骤定位与首段输入一起撤销，导出使用移动后的位置")
        guard let output = view.contentImage() else { throw ShotError("缺少步骤导出图") }
        let pixels = try output.encoded("PNG")
        try pixels.write(to: root.appendingPathComponent("steps.png"))
        let edit = Overlay(screen: screen, source: source, mode: "edit", windows: [])
        edit.install(view.marks, from: view.frameOfImage, crop: view.selection)
        let restored = try EditProject.open(EditProject(edit).data(), on: screen)
        let reopened = try restored.contentImage()?.encoded("PNG")
        let saved = try edit.contentImage()?.encoded("PNG")
        try expect(
            reopened != nil && reopened == saved && restored.nextNumber == 3
                && restored.marks.map(\.caption) == ["选择格式", "选择保存位置"]
                && restored.marks[0].points == edit.marks[0].points, "项目重开后说明、独立位置、下一编号与导出像素不变")
        gesture(second + shift, count: 2)
        view.textEditor?.string = ""
        view.completeText()
        try expect(
            view.marks[1].caption == nil && view.marks[1].points.count == 1 && view.marks[1].text == "2",
            "清除说明只移除文字和连线，保留序号")
        view.undo()
        gesture(origin + CGPoint(x: 548, y: 204))
        guard let left = view.textEditor else { throw ShotError("缺少靠边输入框") }
        try expect(
            left.frame.maxX < view.marks[2].area.minX && view.selection.contains(left.frame), "靠右边界时说明框放到左边")
        left.insertText("第三步", replacementRange: NSRange(location: 0, length: 0))
        left.keyDown(with: key(36, "\r", shift: true))
        left.insertText("下一行", replacementRange: NSRange(location: NSNotFound, length: 0))
        gesture(origin + CGPoint(x: 360, y: 202))
        try expect(
            view.marks[2].caption == "第三步\n下一行" && view.marks.count == 4 && view.marks[3].text == "4"
                && view.textEditor?.initialStep == true, "⇧ 回车换行后，点空白直接提交并添加下一步")
        view.textEditor?.keyDown(with: key(53, "\u{1b}"))
        try expect(
            view.marks[3].caption == nil && view.marks[3].points.count == 1 && view.textEditor == nil,
            "新建时 Esc 跳过说明，保留纯序号")
        let empty = view.marks[3].start
        gesture(empty, to: empty + shift)
        try expect(view.textEditor?.string == "" && view.textEditor?.existing == 3 && panel.firstResponder === view.textEditor,
            "已跳过说明的序号拖动后重新出现空输入框")
        view.textEditor?.keyDown(with: key(53, "\u{1b}"))
        view.undo()
        try expect(view.marks[3].start == empty && view.marks[3].caption == nil, "Esc 不回退已完成的移动，撤销只回退移动")
        view.choose(.box)
        let a = origin + CGPoint(x: 44, y: 48)
        let b = origin + CGPoint(x: 272, y: 90)
        gesture(a, to: b)
        let edge = a + CGPoint(x: 96, y: 0)
        let boxShift = CGPoint(x: 10, y: -18)
        let count = view.undoList.count
        gesture(edge, to: edge + boxShift)
        try expect(
            view.marks.count == 5 && view.marks.last?.points == [a + boxShift, b + boxShift]
                && view.undoList.count == count + 1, "矩形工具开启时，可从原框边缘直接拖动，多次鼠标移动只记一次撤销")
        let interior = a + boxShift + CGPoint(x: 40, y: 24)
        let grabsInterior = view.draggableMark(at: interior) == 4
        view.choose(.number)
        try expect(grabsInterior && view.draggableMark(at: interior) == nil, "矩形工具可从框内拖动，切回步骤可在框内添加序号")
        view.setStyle("圆形")
        view.viewport = EditorViewport(zoom: 2, offset: CGPoint(x: -350, y: -240))
        gesture(edge + boxShift, to: edge)
        try expect(
            view.marks.count == 5 && view.marks[4].points == [a, b] && view.tool == .number,
            "两倍缩放和跨工具拖动不生成新标记")
        view.viewport = EditorViewport()
        gesture(origin + CGPoint(x: 249, y: 199))
        try expect(
            view.marks.count == 6 && view.marks.last?.variant == "圆形" && view.textEditor?.isCaption == true,
            "拖过其他工具的标注后仍沿用圆形步骤样式")
        view.completeText(cancel: true)
        view.choose(.text)
        let textPoint = origin + CGPoint(x: 338, y: 49)
        gesture(textPoint)
        view.textEditor?.string = "文字"
        view.completeText()
        guard let text = view.marks.last, text.tool == .text else { throw ShotError("无法创建普通文字") }
        let inside = CGPoint(x: text.area.midX, y: text.area.midY)
        gesture(inside, to: inside + shift)
        try expect(
            view.marks.count == 7 && view.marks.last?.start == text.start + shift && view.textEditor == nil,
            "普通文字工具也能直接拖动原文字，无需先退出工具")
        gesture(inside + shift, count: 2)
        try expect(
            view.textEditor?.string == "文字" && view.textEditor?.isCaption == false,
            "双击普通文字仍编辑原图层")
        view.completeText(cancel: true)
        view.choose(.number)
        let placement = origin + CGPoint(x: 180, y: 143)
        let atRight = origin + CGPoint(x: 547, y: 120)
        let atLeft = origin + CGPoint(x: 52, y: 150)
        gesture(placement, to: atRight)
        guard let floating = view.textEditor else { throw ShotError("首次按住放置序号丢失说明框") }
        try expect(view.marks.last?.start == atRight && floating.frame.maxX < view.marks.last!.area.minX
            && panel.firstResponder === floating, "按住新建序号直接拖到右侧，输入框自动换边")
        floating.insertText("中文🙂", replacementRange: NSRange(location: 0, length: 0))
        let selection = NSRange(location: 2, length: 2)
        floating.setSelectedRange(selection)
        for n in 0..<6 {
            let to = n.isMultiple(of: 2) ? atLeft : atRight
            gesture(view.marks.last!.start, to: to)
            guard view.textEditor === floating, floating.selectedRange() == selection,
                panel.firstResponder === floating, view.selection.contains(floating.frame),
                !floating.frame.intersects(view.marks.last!.area), view.marks.last?.start == to,
                view.marks.count == 8, view.subviews.filter({ $0 is InlineText }).count == 1
            else { throw ShotError("第 \(n+1) 次跨边界拖动丢失编辑状态或遮住序号") }
        }
        floating.insertText("说明", replacementRange: NSRange(location: NSNotFound, length: 0))
        floating.keyDown(with: key(36, "\r"))
        try expect(view.marks.last?.caption == "中文说明" && view.marks.last!.end.x < atRight.x,
            "左右连续拖动六次，保留 UTF-16 选中范围，替换表情后在正确一侧提交")
        view.undo()
        try expect(view.marks.count == 7 && view.textEditor == nil, "连续调整新步骤后一次撤销整步")
        gesture(placement)
        guard let composing = view.textEditor else { throw ShotError("缺少输入法组合测试用输入框") }
        composing.setMarkedText("biao", selectedRange: NSRange(location: 4, length: 0),
                                replacementRange: NSRange(location: NSNotFound, length: 0))
        let marked = composing.markedRange()
        gesture(placement, to: atRight)
        try expect(composing.hasMarkedText() && marked.length == 4 && composing.markedRange() == marked
            && composing.string == "biao" && panel.firstResponder === composing,
            "输入法组合期间拖动换边，保留未提交的拼音和标记范围")
        composing.insertText("标", replacementRange: composing.markedRange())
        composing.keyDown(with: key(36, "\r"))
        try expect(view.marks.last?.caption == "标" && view.marks.last?.start == atRight,
                   "移动后替换组合文字并确认，中文留在移动后的步骤旁")
        let oldStep = Mark(
            tool: .number, points: [edit.selection.knobs[0] + CGPoint(x: 40, y: 40)], color: .red,
            width: 3, text: "9", variant: "圆形")
        edit.marks = [oldStep]
        let legacy = try EditProject.open(EditProject(edit).data(), on: screen)
        try expect(
            legacy.marks.first?.caption == nil && legacy.marks.first?.stepScale == 1
                && legacy.nextNumber == 10,
            "不含新字段的旧项目能还原圆形序号并继续编号")
    }
}

extension SelfCheck {
    static func comparePreview(_ product: Stitcher, to expected: CGImage) throws {
        let visible = CGRect(x: 0, y: 0, width: 1400, height: 900)
        let selection = CGRect(x: 40, y: 120, width: 400, height: 400)
        let layout = ScrollPreviewLayout(
            selection: selection, visible: visible, controls: .zero, pixels: product.pixelSize, scale: 1)
        let preview = ScrollPreview(frame: .zero)
        preview.update(product, layout: layout, scale: 1)
        let picture = raster(preview.bounds.size) { preview.draw(preview.bounds) }!
        guard let image = picture.section(layout.image, in: preview.bounds) else { throw ShotError("无法读取预览") }
        let a = try image.encoded("PNG")
        let b = try expected.resized(expected.dimensions)?.encoded("PNG")
        let direction =
            product.horizontal
            ? (product.reverse == true ? "向左" : "向右") : (product.reverse == true ? "向上" : "向下")
        try expect(
            a == b && preview.growth == (product.horizontal ? "↔" : "↕") + " +186 px",
            direction + "预览逐像素匹配原图，增量按首帧累计")
    }
    static func scrollPreviewChecks(_ screen: NSScreen, _ root: URL) throws {
        try wheelChecks()
        let display = CGRect(x: -1440, y: -240, width: 1440, height: 900)
        let selection = CGRect(x: -1396, y: -90, width: 651, height: 459)
        let controls = CGRect(x: selection.midX - 250, y: selection.minY - 60, width: 500, height: 48)
        let size = CGSize(width: 1302, height: 1062)
        let layout = ScrollPreviewLayout(
            selection: selection, visible: display, controls: controls, pixels: size, scale: 2)
        try expect(
            layout.frame.minX > selection.maxX && layout.frame.minY + layout.image.minY == selection.minY
                && layout.image.size == CGSize(width: 651, height: 531) && !layout.frame.intersects(controls),
            "负坐标屏幕右侧预览与选区等宽、底边对齐，避开控制条")
        let right = selection.offsetBy(dx: 690, dy: 0)
        let left = ScrollPreviewLayout(
            selection: right, visible: display, controls: controls.offsetBy(dx: 690, dy: 0), pixels: size,
            scale: 2)
        try expect(
            left.frame.maxX < right.minX && display.contains(left.frame)
                && left.image.size == layout.image.size, "靠右截图时自动切到左侧预览")
        let wide = CGRect(x: -1430, y: -168, width: 1420, height: 312)
        let top = ScrollPreviewLayout(
            selection: wide, visible: display, controls: CGRect(x: -970, y: -228, width: 500, height: 48),
            pixels: CGSize(width: 4120, height: 624), scale: 2)
        try expect(
            top.frame.minY > wide.maxY && display.contains(top.frame)
                && abs(top.image.width * 624 / 4120 - top.image.height) < 1, "宽选区转到上方等比预览")
        let corner = ScrollPreviewLayout(
            selection: display, visible: display, controls: controls,
            pixels: CGSize(width: 2880, height: 32000), scale: 2)
        try expect(
            display.contains(corner.frame) && corner.frame.width < display.width / 3
                && !corner.frame.intersects(controls) && corner.image.width >= 1, "全屏长图缩至角落，完整保留状态条")
        let page = CGRect(x: 0, y: 0, width: 651, height: 531)
        let image = raster(page.size, scale: 2) {
            fill(page, NSColor(code: "#252528"))
            printAt("截取滚动页面", CGPoint(x: 28, y: 476), 21, .white, bold: true)
            printAt("选好区域后，沿一个方向缓慢滚动。", CGPoint(x: 28, y: 446), 14, NSColor(code: "#C7C7CD"))
            let rows = [
                ("框选内容", "把固定导航栏留在选区外，保留页面的正文部分。"),
                ("选择方向", "按 S 纵向截取，或按 H 横向截取。"),
                ("查看拼接", "旁边的预览会随着滚动更新，底部显示整张图的尺寸。"),
                ("检查接缝", "如果页面滚动过快，可以回滚一小段再继续。"),
                ("标注或保存", "按 E 进入编辑器，按空格保存，或按回车复制。"),
            ]
            for (index, item) in rows.enumerated() {
                let y = CGFloat([374, 302, 221, 137, 55][index])
                let color = NSColor(code: ["#75BBFF", "#FBA36B", "#6FE5CE", "#C2ABF9", "#92D89F"][index])
                fill(CGRect(x: 29, y: y + 13, width: 7, height: 7), color, 3.5)
                printAt(item.0, CGPoint(x: 49, y: y + 5), 16, color, bold: true)
                printAt(item.1, CGPoint(x: 49, y: y - 22), 14, NSColor(code: "#F0F0F2"))
                if index != 4 {
                    fill(CGRect(x: 49, y: y - 37, width: 564, height: 0.5), NSColor(code: "#48484B"))
                }
            }
        }!
        let shot = LongShot(
            screen: screen, rect: CGRect(x: 42, y: 102, width: 651, height: 459), horizontal: false)
        guard let preview = shot.preview else { throw ShotError("长截图面板丢失") }
        func tile(_ offset: Int) -> CGImage {
            image.cropping(to: CGRect(x: 0, y: offset, width: 1302, height: 918))!
        }
        let first = try shot.ingest(tile(0))
        try expect(
            first == 918 && preview.dimensions == "1302 × 918 px" && preview.growth == "↕ +0 px"
                && shot.previewPanel.ignoresMouseEvents && !shot.previewPanel.canBecomeKey,
            "首帧即显示选区预览，不接管焦点或滚轮")
        let step = try shot.ingest(tile(80))
        let final = try shot.ingest(tile(144))
        try expect(
            step == 80 && final == 64 && preview.dimensions == "1302 × 1062 px"
                && preview.growth == "↕ +144 px", "两次纵向拼接实时显示 1302 × 1062 px 和累计 +144 px")
        let unchanged = try shot.ingest(tile(144))
        let mismatch = raster(CGSize(width: 1302, height: 918)) {
            fill(CGRect(x: 0, y: 0, width: 1302, height: 918), .white)
        }!
        let failed = try shot.ingest(mismatch)
        try expect(
            unchanged == 0 && failed < 0 && preview.snapshot?.parts.count == 3
                && preview.snapshot?.extent == 1062 && preview.growth == "↕ +144 px", "重复及不匹配的帧不改变上次成功预览")
        let result = try shot.stitch.result()?.encoded("PNG")
        let expected = try image.encoded("PNG")
        try expect(result == expected, "含中文正文的长图逐像素还原，导出不含预览、边框或尺寸条")
        let panel = ScrollPreview(frame: .zero)
        panel.update(shot.stitch, layout: layout, scale: 2)
        let snapshot = raster(panel.bounds.size, scale: 2) { panel.draw(panel.bounds) }!
        try snapshot.encoded("PNG").write(to: root.appendingPathComponent("scroll-preview.png"))
        let canvas = CGRect(x: 0, y: 0, width: 1390, height: 624)
        let region = CGRect(x: 38, y: 60, width: 651, height: 459)
        let outline = ScrollOutline(size: canvas.size, selection: region)
        let place = ScrollPreviewLayout(
            selection: region, visible: canvas, controls: .zero, pixels: image.dimensions, scale: 2)
        // WindowServer composites the transparent outline above the scrolled content. Keep these
        // on separate surfaces so clearing the outline cannot erase the synthetic source window.
        let shade = raster(canvas.size, scale: 2) { outline.draw(canvas) }!
        let visual = raster(canvas.size, scale: 2) {
            fill(canvas, NSColor(code: "#151518"))
            blit(image, CGRect(origin: region.origin, size: page.size))
            blit(shade, canvas)
            blit(snapshot, place.frame)
        }!
        let interior = region.insetBy(dx: 3, dy: 3)
        let shown = try visual.section(interior, in: canvas)?.encoded("PNG")
        let lastFrame = try tile(144).section(interior, in: region)?.encoded("PNG")
        try expect(shown != nil && shown == lastFrame, "透明选区内保留最新一帧的原始像素，右侧展示完整拼接结果")
        try visual.encoded("PNG").write(to: root.appendingPathComponent("scroll-layout.png"))
        shot.finish("cancel")
        try expect(
            !shot.previewPanel.isVisible && shot.preview == nil && shot.keys == nil && shot.task == nil,
            "取消长图后释放预览视图与监听")
    }
}

extension SelfCheck {
    // Restrict both filters to windows we created. Nothing from the rest of the display is read.
    @available(macOS 14.4, *)
    static func livePreviewCheck(
        _ fixture: NSPanel, _ screen: NSScreen, _ source: SCContentFilter, _ root: URL
    ) async throws {
        let rect = fixture.frame.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        let shot = LongShot(screen: screen, rect: rect, horizontal: false)
        defer { shot.finish("cancel") }
        let scale = screen.backingScaleFactor
        let config = SCStreamConfiguration()
        config.width = Int(rect.width * scale)
        config.height = Int(rect.height * scale)
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        let tile = NSImageView(frame: CGRect(origin: .zero, size: rect.size))
        tile.imageScaling = .scaleAxesIndependently
        fixture.contentView = tile
        let pixels = CGSize(width: config.width, height: config.height + Int(46 * scale))
        let page = raster(pixels) {
            for row in 0..<Int(pixels.height) {
                let level = CGFloat((row * 37 + 13 * row * row) % 251) / 251
                fill(
                    CGRect(x: 0, y: CGFloat(row), width: pixels.width, height: 1),
                    NSColor(srgbRed: 0.11, green: level, blue: 0.86, alpha: 1))
            }
        }!
        shot.previewPanel.setFrameOrigin(fixture.frame.origin)
        shot.previewPanel.orderFrontRegardless()
        let id = shot.previewPanel.windowNumber
        for offset in [0, Int(46 * scale)] {
            let strip = page.cropping(
                to: CGRect(x: 0, y: offset, width: config.width, height: config.height))!
            tile.image = NSImage(cgImage: strip, size: rect.size)
            fixture.displayIfNeeded()
            try await Task.sleep(for: .milliseconds(145))
            let capture = try await SCScreenshotManager.captureImage(
                contentFilter: source, configuration: config)
            let delta = try shot.ingest(capture)
            try expect(delta == (offset == 0 ? config.height : offset), "自建窗口采集后更新预览，接受像素数 \(delta)")
        }
        try await Task.sleep(for: .milliseconds(165))
        let content = try await SCShareableContent.currentProcess
        guard
            let window = content.windows.first(where: {
                Int($0.windowID) == id && $0.owningApplication?.processID == getpid()
            }), let preview = shot.preview
        else { throw ShotError("找不到本进程的预览窗口") }
        let output = SCStreamConfiguration()
        output.width = Int(preview.bounds.width * scale)
        output.height = Int(preview.bounds.height * scale)
        output.showsCursor = false
        output.ignoreShadowsSingleWindow = true
        let image = try await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: output)
        let color =
            image.pixel(at: CGPoint(x: preview.imageRect.midX, y: preview.imageRect.midY), in: preview.bounds)
            .usingColorSpace(.sRGB) ?? .black
        try expect(
            color.blueComponent > 0.65 && color.redComponent < 0.25 && shot.previewPanel.isVisible
                && !shot.previewPanel.isKeyWindow && !shot.previewPanel.frame.intersects(fixture.frame)
                && preview.snapshot?.pixelSize == pixels, "实窗预览含拼接图，保持原窗口编号，不抢焦点且与源窗口分开")
        try image.encoded("PNG").write(to: root.appendingPathComponent("live-preview.png"))
        try await liveWheelChecks(fixture, screen, source)
    }
}
