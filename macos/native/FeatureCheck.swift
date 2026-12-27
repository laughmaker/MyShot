import AppKit
import ScreenCaptureKit

extension SelfCheck {
    static func retouchChecks(_ screen: NSScreen) async throws {
        let frame = CGRect(x: 0, y: 0, width: 720, height: 360)
        let region = CGRect(x: 175, y: 110, width: 320, height: 85)
        let sample = raster(frame.size) {
            fill(frame, .white)
            printAt("REMOVE 123", CGPoint(x: 192, y: 125), 38, .black, bold: true)
        }!
        let base = try sample.encoded("PNG")
        let view = Overlay(screen: screen, source: sample, mode: "edit", windows: [])
        let r = CGRect(
            x: view.selection.minX + region.minX / view.scale,
            y: view.selection.minY + region.minY / view.scale, width: region.width / view.scale,
            height: region.height / view.scale)
        func mouse(_ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(
                with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        view.use(19)
        view.mouseDown(with: mouse(.leftMouseDown, r.origin))
        view.mouseDragged(with: mouse(.leftMouseDragged, r.knobs[4]))
        view.mouseUp(with: mouse(.leftMouseUp, r.knobs[4]))
        let result = try view.render()?.encoded("PNG")
        try expect(
            view.marks.first?.tool == .erase && view.marks.first?.area == r && result != nil
                && result != base, "内容擦除跟随实际拖选范围，结果写入导出图")
        view.undo()
        let recovered = try view.render()?.encoded("PNG")
        try expect(recovered == base, "撤销局部擦除时逐字节恢复原图")
        view.processPatch(.erase, in: view.selection, automatic: true)
        await view.retouchTask?.value
        try expect(view.marks.contains { $0.tool == .erase && $0.area.intersects(r) }, "本机文字检测生成可撤销的局部擦除范围")
        view.use(22)
        view.processPatch(.repair, in: r)
        view.processPatch(.repair, in: r.offsetBy(dx: 6, dy: 7))
        view.removePatches(.repair, all: false)
        let one = view.marks.filter { $0.tool == .repair }.count
        view.removePatches(.repair, all: true)
        try expect(
            one == 1 && !view.marks.isEmpty && view.marks.allSatisfy { $0.tool == .erase }, "撤回和重置去水印时保留其他标注")
        let muted = raster(frame.size) {
            fill(frame, .white)
            for y: CGFloat in [74, 254] {
                fill(CGRect(x: 144, y: y, width: 108, height: 24), .black.withAlphaComponent(0.16))
            }
        }!
        let lines: [TextLine] = [0.18, 0.68].map {
            TextLine(text: "DEMO", rect: CGRect(x: 0.16, y: $0, width: 0.28, height: 0.12))
        }
        let candidates = RetouchCandidates.repeatedText(lines, photo: muted)
        try expect(
            candidates.count == 2 && RetouchCandidates.repeatedText([lines[0]], photo: muted).isEmpty,
            "自动去水印筛选重复低对比度文字，跳过单次结果")
        view.removePatches(.erase, all: true)
        view.choose(.cutout)
        let mask = raster(region.size) { fill(CGRect(x: 22, y: 15, width: 96, height: 52), .red) }!
        view.commitPatch(.cutout, rects: [r], subject: mask)
        view.commitPatch(.cutout, rects: [r.offsetBy(dx: 0, dy: 50)], subject: mask)
        guard let subject = view.render() else { throw ShotError("抠图绘制失败") }
        let rep = NSBitmapImageRep(cgImage: subject)
        try expect(
            view.hasSubject && rep.colorAt(x: 6, y: 10)?.alphaComponent == 0
                && rep.colorAt(x: 214, y: 212)?.alphaComponent == 1, "多次框选主体叠加时保留透明背景与原位坐标")
        let item = NSMenuItem()
        item.tag = 50
        view.changeStrength(item)
        try expect(
            view.marks.first?.opacity == 1 && view.marks.last?.opacity == 0.5
                && view.bounds.contains(view.palette!.frame), "背景移除程度只调整最近的主体，面板不越界")
        let toggle = view.palette?.controls.subviews.compactMap { $0 as? NSButton }.first {
            $0.title == "查看原图"
        }
        toggle?.performClick(nil)
        let original = try view.render()?.encoded("PNG")
        try expect(!view.hasSubject && view.marks.count == 2 && original == base, "关闭抠图保留主体并恢复原图")
        view.undo()
        try expect(view.hasSubject, "撤销后重新显示抠图结果")
    }
    static func workflowChecks(_ photo: CGImage, _ screen: NSScreen, _ root: URL) async throws {
        let original = prefs
        let before = engine.previous
        let movie = engine.previousRecording
        defer {
            engine.pinSource = nil
            engine.preferences = original
            engine.previous = before
            engine.previousRecording = movie
        }
        let domain = "io.github.laughmaker.myshot.check." + UUID().uuidString
        guard let store = UserDefaults(suiteName: domain) else { throw ShotError("无法建立临时偏好域") }
        defer { store.removePersistentDomain(forName: domain) }
        let a = CGRect(x: 80, y: 48, width: 240, height: 150)
        let b = CGRect(x: 90, y: 120, width: 320, height: 180)
        engine.remember(a, screen: screen, store: store)
        engine.remember(b, screen: screen, recording: true, store: store)
        try expect(
            engine.loadSelection(recording: false, store: store)?.1 == a
                && engine.loadSelection(recording: true, store: store)?.1 == b, "录制选区和截图选区分开存储及读取")
        engine.preferences.raw["remember"] = true
        try expect(
            Overlay(screen: screen, source: photo, mode: "record", windows: []).selection == b
                && Overlay(screen: screen, source: photo, mode: "area", windows: []).selection.isEmpty,
            "只为录制恢复匹配屏幕的范围")
        engine.previousRecording = (screen.displayID, b.offsetBy(dx: screen.frame.width - b.midX, dy: 0))
        try expect(Overlay(screen: screen, source: photo, mode: "record", windows: []).selection.isEmpty,
                   "录制恢复时屏幕变小，不自动移动选区录制其他位置")
        engine.preferences = original
        try await retouchChecks(screen)
        let rect = CGRect(x: 30, y: 60, width: 390, height: 202)
        let area = Overlay(screen: screen, source: photo, mode: "area", windows: [])
        area.select(rect)
        let ink = Overlay(screen: screen, source: photo, mode: "ink", windows: [])
        ink.select(rect)
        let edit = Overlay(screen: screen, source: photo, mode: "edit", windows: [])
        engine.preferences.raw["expandedTools"] = true
        let ids = Set(area.toolIDs + ink.toolIDs + edit.toolIDs + LongShot.buttons)
        try expect(
            ids == Set(0...28) && !area.toolIDs.contains(10) && !area.toolIDs.contains(21)
                && !ink.toolIDs.contains(27) && !edit.toolIDs.contains(13), "截图、录屏、深度编辑的上下文工具分组")
        try expect(
            !area.supports(15) && LongShot.operation(key: "e", code: 14) == "edit"
                && LongShot.buttons.contains(15), "E 从长图面板进入深度编辑，常规选区不占用该键")
        engine.preferences.raw["tool_15"] = "v"
        engine.preferences.raw["tool_12"] = ""
        engine.preferences.raw["visible_15"] = false
        try expect(
            !LongShot.buttons.contains(15) && LongShot.operation(key: "V", code: 9) == "edit"
                && LongShot.operation(key: "e", code: 14) == nil
                && LongShot.operation(key: "o", code: 31) == nil
                && LongShot.operation(key: "s", code: 1, modifiers: .command) == "saveAs",
            "长图隐藏工具后仍按自定义键进入标注，清除键位后停止响应")
        let longEditor = Overlay(screen: screen, source: photo, mode: "stitched", windows: [])
        longEditor.use(18)
        let restoredLong = try EditProject.open(EditProject(longEditor).data(), on: screen)
        try expect(
            longEditor.tool == .cutout && longEditor.retouchTask == nil && restoredLong.stitched
                && restoredLong.editing, "长图抠图等待局部框选，存储项目后仍保留长图模式")
        engine.preferences = original
        engine.preferences.raw["scale"] = "标清"
        engine.preferences.raw["copyScale"] = "高清"
        try expect(
            photo.outputImage(forClipboard: false, pixelScale: 2).width == 480
                && photo.outputImage(forClipboard: true, pixelScale: 2).width == 960,
            "Retina 保存标清、复制高清时两种尺寸互不覆盖")
        engine.preferences.raw["scale"] = "高清"
        engine.preferences.raw["copyScale"] = "标清"
        try expect(
            photo.outputImage(forClipboard: false, pixelScale: 2).width == 960
                && photo.outputImage(forClipboard: true, pixelScale: 2).width == 480
                && photo.outputImage(forClipboard: true, pixelScale: 1).width == 960,
            "Retina 保存高清、复制标清，单倍屏保持原始宽度")
        engine.preferences.raw["noteFont"] = "Helvetica"
        engine.preferences.raw["textFont"] = "Menlo"
        longEditor.choose(.text)
        let textFace = longEditor.selectedFamily
        longEditor.choose(.number)
        try expect(textFace == "Menlo" && longEditor.selectedFamily == "Helvetica", "重新打开编辑器后，文字和序号分别读取所选字体")
        engine.preferences = original
        let pin = PinPanel(image: photo, position: rect)
        engine.pinSource = pin
        try expect(
            edit.toolIDs.contains(29) && !edit.toolIDs.contains(28) && edit.confirmAction == "updatePin",
            "第 30 项工具只在原贴图编辑时使用")
        engine.pinSource = nil
        engine.preferences.raw["toolOrder"] = "8,6,8,512,0"
        engine.preferences.raw["visible_6"] = false
        try expect(
            Array(area.toolIDs.prefix(2)) == [8, 0] && ToolLayout.ordered(prefs.text("toolOrder")).count == 30
                && !area.toolIDs.contains(6), "原生工具栏过滤隐藏、重复和无效编号")
        engine.preferences = original
        area.choose(.arrow)
        area.setStyle("可弯箭头")
        area.addMark(.arrow, at: CGPoint(x: 55, y: 70))
        area.marks[0].points.append(CGPoint(x: 310, y: 70))
        let mid = CGPoint(x: 184, y: 198)
        area.marks[0].setBend(mid)
        try expect(
            area.marks[0].hit(mid) && area.marks[0].curvePoint(0.5) == mid && area.marks[0].bendHandle == mid,
            "弯箭头路径、命中和控制点一致")
        area.tint = .purple
        area.thickness = 5
        area.applyStyle()
        area.choose(.pen)
        area.setStyle("荧光笔")
        area.choose(.arrow)
        try expect(
            area.variant == "可弯箭头" && area.thickness == 5 && area.tint == .purple, "切换画笔后恢复箭头的颜色、线宽和样式")
        area.choose(.box)
        area.setStyle("实心圆角")
        try expect(area.solid && area.variant == "实心圆角", "圆角与实心组合")
        area.choose(.pixel)
        area.setStyle("高斯模糊")
        try expect(area.solid && area.variant == "高斯模糊", "马赛克和虚化模式切换")
        area.choose(.text)
        area.setStyle("描边")
        area.selectedFamily = "Helvetica"
        area.styleColor = .blue
        area.beginText(at: CGPoint(x: 100, y: 140))
        area.textEditor?.string = "abc"
        area.completeText()
        try expect(
            area.marks.last?.attrs[.strokeColor] as? NSColor == .blue
                && area.marks.last?.family == "Helvetica", "文字独立字体和描边色")
        area.select(.zero)
        area.anchor = CGPoint(x: 200, y: 80)
        _ = area.changeAspect("4")
        let locked = area.selectionRect(CGPoint(x: 520, y: 100))
        try expect(
            locked.size == CGSize(width: 320, height: 180) && area.changeAspect("0")
                && area.selectionRect(CGPoint(x: 520, y: 100)).height == 20, "16∶9 锁定比例和恢复自由框选")
        area.select(rect)
        area.inlineImage = photo
        area.showInline = true
        area.use(20)
        try expect(!area.showInline && area.inlineImage != nil, "再次点击原位翻译恢复原图")
        area.use(20)
        area.selection.origin.x += 1
        try expect(!area.showInline && area.inlineImage == nil, "调整选区时清除旧译图")
        ink.choose(.zoom)
        ink.addMark(.zoom, at: rect.origin)
        ink.marks[0].points.append(CGPoint(x: 180, y: 200))
        try expect(ink.needsLiveFrame && ink.toolIDs.contains(21), "录屏放大镜需要干净图层和清空操作")
        ink.use(21)
        let cleared = ink.marks.isEmpty
        ink.undo()
        try expect(cleared && ink.marks.count == 1, "录屏标注清空后可撤销")
        let mark = Mark(
            tool: .text, points: [.zero], color: .black, width: 6, opacity: 0.5, text: "NSH",
            watermark: Watermark(layout: "平铺", angle: 30, spacing: 12))
        edit.marks = [mark]
        let stamp = try edit.render()?.encoded("PNG")
        let base = try photo.encoded("PNG")
        try expect(stamp != nil && stamp != base && !mark.hit(.zero), "平铺水印进入导出图，且不会遮挡标注选择")
        let editable = Overlay(screen: screen, source: photo, mode: "edit", windows: [])
        editable.marks = [
            mark,
            Mark(
                tool: .arrow,
                points: [
                    editable.selection.knobs[0], editable.selection.knobs[2], editable.selection.knobs[4],
                ], color: .blue, width: 3, variant: "可弯箭头"),
            Mark(
                tool: .number, points: [editable.selection.knobs[5]], color: .red, width: 3, text: "7",
                variant: "水滴形"),
        ]
        editable.selection = editable.selection.insetBy(dx: 8, dy: 4)
        let fileURL = root.appendingPathComponent("drawing.myshot")
        try EditProject(editable).data().write(to: fileURL, options: .withoutOverwriting)
        let loaded = try EditProject.open(Data(contentsOf: fileURL), on: screen)
        try expect(
            loaded.selection == editable.selection && loaded.marks.count == 3
                && loaded.marks[0].watermark?.angle == 30
                && loaded.marks[1].bendHandle == editable.marks[1].bendHandle && loaded.nextNumber == 8,
            "存储并重新打开可编辑项目，还原裁剪、弯箭头、水印及序号")
        loaded.current = 1
        loaded.variant = "可弯箭头"
        loaded.thickness = 8
        loaded.applyStyle()
        let updated = loaded.marks[1].width
        loaded.undo()
        try expect(
            updated == 8 && loaded.marks[1].width == 3
                && (try? EditProject.open(Data([0, 1, 2]), on: screen)) == nil, "重新打开的标注可修改、可撤销，损坏文件无法导入")
        loaded.choose(.pen)
        let collapse = NSMenuItem()
        collapse.tag = 47
        loaded.menuChoice(collapse)
        let hidden = loaded.palette == nil
        loaded.menuChoice(collapse)
        try expect(hidden && loaded.palette != nil && loaded.toolbar != nil, "收起和显示样式栏保留主工具栏")
        let square = NSMenuItem()
        square.tag = 49
        loaded.menuChoice(square)
        let box = loaded.selection
        square.tag = 48
        loaded.menuChoice(square)
        try expect(box.width == box.height && loaded.selection == loaded.frameOfImage, "正方形裁剪与恢复原图范围")
        let roller = LongShot(screen: screen, rect: rect, horizontal: true)
        roller.recordMatch(-1)
        roller.recordMatch(-1)
        let transient = roller.suggestsRetry
        roller.recordMatch(-1)
        let persistent = roller.suggestsRetry
        roller.recordMatch(11)
        try expect(!transient && persistent && !roller.suggestsRetry, "长图连续三帧未匹配才建议重选，匹配后自动收起")
        let pointed = Overlay(screen: screen, source: photo, mode: "area", windows: [])
        let at = CGPoint(x: 160, y: 116)
        let outline = CGRect(x: 111, y: 98, width: 92, height: 25)
        let clipped = ElementSelection.clipped(outline, in: rect, on: pointed.bounds, at: at)
        try expect(
            clipped == outline && ElementSelection.clipped(rect, in: rect, on: pointed.bounds, at: at) == nil
                && ElementSelection.clipped(outline, in: rect, on: pointed.bounds, at: .zero) == nil,
            "选元素仅接收光标下的局部有效边界")
        pointed.elementFrame = clipped
        func pointClick(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(
                with: type, location: at, modifierFlags: [.option], timestamp: 0, windowNumber: 0,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        pointed.mouseDown(with: pointClick(.leftMouseDown))
        pointed.mouseUp(with: pointClick(.leftMouseUp))
        try expect(
            pointed.elementFrame == nil && pointed.selection == outline && pointed.toolbar != nil,
            "模拟 ⌥ 点选控件后进入标注，沿用控件像素边界")
        try editorAndGIFChecks(screen, photo, root)
        try canvasChecks(screen, photo, root, store)
        try imageLayoutChecks(screen, photo, root)
        let en = Reading.direction("This is a simple test of language recognition.", source: nil, target: nil)
        let zh = Reading.direction("这是一段中文的识别测试文字。", source: nil, target: nil)
        try expect(
            en.1 == "zh-Hans" && zh.1 == "en-US"
                && Reading.direction("hello", source: "en", target: "fr-FR").1 == "fr-FR", "自动中英互译方向与手动语种")
        let sample = ["一段中", "文。", "An exam-", "ple of", "English."].map { TextLine(text: $0, rect: .zero) }
        try expect(Reading.paragraphs(sample) == "一段中文。\nAn example of English.", "合并换行保留段落、连字符及单词间距")
        let separate = ["one", "", "two"].map { TextLine(text: $0, rect: .zero) }
        try expect(Reading.paragraphs(separate) == "one\ntwo", "连续识别并智能合段时保留两次截图的边界")
        let reader = TextPanel()
        reader.scanProgress(true)
        let scanning = reader.targetMenu.isHidden && !reader.cancelScan.isHidden
        let ticket = reader.request
        reader.cancelRecognition()
        try expect(
            scanning && reader.request > ticket && !reader.targetMenu.isHidden && reader.cancelScan.isHidden,
            "取消分段识别后忽略过期结果并恢复语言选择")
        let region = ReadingRegion(screen, rect)
        let outside = ReadingRegion(screen, rect.offsetBy(dx: screen.frame.width, dy: 0))
        try expect(region.matches(screen) && !outside.matches(screen), "固定 OCR 区域只用于匹配屏幕和有效范围")
        let tall = raster(CGSize(width: 600, height: 4400)) {
            fill(CGRect(x: 0, y: 0, width: 600, height: 4400), .white)
            printAt("FIRST 365", CGPoint(x: 60, y: 4110), 34, .black, bold: true)
            printAt("SECOND 466", CGPoint(x: 60, y: 340), 34, .black, bold: true)
        }!
        let scanned = try await Reading.scan(tall, language: "en-US")
        try expect(
            scanned.count >= 2 && scanned.first?.text.contains("365") == true
                && scanned.last?.text.contains("466") == true
                && scanned.first!.rect.midY > scanned.last!.rect.midY, "长图分段识别及原图坐标还原")
        let fixtures: [(Service, [String: Any])] = [
            (.baidu, ["words_result": [["words": "ok"]]]),
            (.tencent, ["Response": ["TextDetections": [["DetectedText": "ok"]]]]),
            (.deepL, ["translations": [["text": "ok"]]]),
            (.google, ["data": ["translations": [["translatedText": "ok"]]]]),
        ]
        for (service, data) in fixtures {
            let value = try service.decoded(data)
            try expect(
                value == ["ok"] && (try? service.decoded([:])) == nil, "\(service.rawValue) 离线成功和错误响应解析")
        }
        let history = Gallery("history")
        let file = root.appendingPathComponent("shot-check.png")
        try base.write(to: file, options: .withoutOverwriting)
        let link = try Gallery.rename(file, to: "测试截图")
        let after = try Data(contentsOf: link)
        try expect(
            after == base && link.lastPathComponent == "shot-check — 测试截图.png"
                && (try? Gallery.rename(link, to: "../no")) == nil, "历史重命名保留内容和归档编号，拒绝路径")
        history.showEntries([link])
        let cell = history.scroll.documentView?.subviews.compactMap { $0 as? GalleryItem }.first
        try expect(
            cell?.menu?.items.filter { !$0.isSeparatorItem }.count == 11 && cell?.subviews.first?.menu != nil,
            "历史缩略图及图片按钮可见 11 项右键操作")
        let setup = Overlay(screen: screen, source: photo, mode: "record", windows: [])
        setup.select(rect)
        setup.bars()
        guard let video = setup.videoControls else { throw ShotError("录屏范围选项缺失") }
        try expect(
            !video.mode.isEnabled && !video.singleWindow && !video.mode.frame.intersects(video.camera.frame)
                && !video.mode.frame.intersects(video.duration.frame), "手动框选时只允许区域录制，设备栏无重叠")
        let dot = ClickGuide(
            in: rect, options: Preferences(raw: ["clickSize": 80, "clickStyle": "实心"]), hud: nil)
        try expect(
            dot.panel.ignoresMouseEvents && dot.panel.frame.width == 80 && dot.panel.contentView is ClickDot,
            "鼠标点按提示尺寸正确且不拦截操作")
        dot.close()
    }
}

extension SelfCheck {
    static func editorAndGIFChecks(_ screen: NSScreen, _ photo: CGImage, _ root: URL) throws {
        let area = Overlay(screen: screen, source: photo, mode: "area", windows: [])
        let box = CGRect(x: 25, y: 38, width: 374, height: 240)
        area.select(box)
        area.choose(.arrow)
        area.addMark(.arrow, at: box.origin)
        area.marks[0].points += [box.knobs[4]]
        let stroke = area.marks[0].points
        area.use(16)
        guard let gif = area.gifControls else { throw ShotError("缺少 GIF 录制选项") }
        let items = gif.content.subviews.filter { !($0 is NSBox) }
        let fits = items.allSatisfy { item in
            gif.bounds.contains(item.frame)
                && !items.contains { $0 !== item && $0.frame.intersects(item.frame) }
        }
        try expect(
            area.toolbar === gif && fits && area.bounds.contains(gif.frame) && area.tool == nil
                && !engine.recorder.active, "G 先显示 GIF 录制选项，控件无重叠且不立即采集")
        gif.fps.selectItem(withTitle: "20 FPS")
        gif.outputScale.selectItem(withTitle: "50%")
        gif.countdown.selectItem(at: 5)
        gif.clicks.state = .off
        area.select(area.bounds)
        area.bars()
        try expect(
            area.gifControls === gif && gif.choices.int("gifFPS") == 20 && gif.choices.int("gifScale") == 50
                && gif.choices.int("gifDelay") == 5 && !gif.choices.flag("gifClicks")
                && prefs.int("gifFPS", 10) == 10 && area.bounds.contains(gif.frame),
            "调整 GIF 区域时保留本次帧率、缩放、倒计时和点按设置")
        prepareSnapshot(gif)
        gif.layoutSubtreeIfNeeded()
        if let pixels = gif.bitmapImageRepForCachingDisplay(in: gif.bounds) {
            gif.cacheDisplay(in: gif.bounds, to: pixels)
            try pixels.representation(using: .png, properties: [:])?.write(
                to: root.appendingPathComponent("gif-options.png"))
        }
        let back = items.compactMap { $0 as? NSButton }.first { $0.title == "返回标注" }
        back?.performClick(nil)
        try expect(
            area.selection == box && area.mode == "area" && area.marks.first?.points == stroke
                && area.tool == .arrow && area.gifReturn == nil && area.toolbar !== gif,
            "GIF 返回标注恢复原选区、工具和可编辑笔迹")
        area.undo()
        try expect(area.marks.isEmpty, "GIF 返回后仍可撤销原笔迹")
        let direct = Overlay(screen: screen, source: photo, mode: "gif", windows: [])
        direct.select(box)
        direct.bars()
        direct.backFromGIF()
        try expect(!direct.recording && direct.selection == box && direct.toolbar != nil, "直接录制 GIF 也可转到标注")
        let view = Overlay(screen: screen, source: photo, mode: "edit", windows: [])
        let center = CGPoint(x: view.selection.midX, y: view.selection.midY)
        let a = center - CGPoint(x: 24, y: 20)
        let b = center + CGPoint(x: 25, y: 17)
        view.choose(.box)
        view.adjustView(.more)
        view.adjustView(.less)
        try expect(
            abs(view.viewport.zoom - 1) < 0.0001
                && view.zoomControls?.content.subviews.filter { $0 is NSButton }.count == 4,
            "编辑器独立提供放大、缩小、实际大小和适应窗口")
        view.changeViewport(zoom: 3, anchor: center)
        func mouse(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(
                with: type, location: view.viewport.onScreen(point), modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        view.mouseDown(with: mouse(.leftMouseDown, a))
        view.mouseDragged(with: mouse(.leftMouseDragged, b))
        view.mouseUp(with: mouse(.leftMouseUp, b))
        try expect(
            view.marks.count == 1 && (view.marks[0].start - a).length < 0.001
                && (view.marks[0].end - b).length < 0.001, "放大 3 倍后鼠标框选还原到正确图像坐标")
        view.beginText(at: center)
        guard let text = view.textEditor else { throw ShotError("缺少缩放文字框") }
        text.string = "文字"
        text.fit()
        let rect = text.canvasBox
        let correct = text.frame == view.viewport.onScreen(rect)
        view.completeText()
        try expect(
            correct && view.marks.last?.text == "文字" && abs((view.marks.last?.start.x ?? 0) - center.x) < 1,
            "缩放下就地编辑文字，提交保持输入坐标")
        view.selection = view.selection.insetBy(dx: 8, dy: 6)
        let before = try view.render()?.encoded("PNG")
        let saved = try EditProject(view).data()
        let undoCount = view.undoList.count
        view.adjustView(.fit)
        let after = try view.render()?.encoded("PNG")
        let reopened = try EditProject.open(saved, on: screen)
        try expect(
            before != nil && before == after && reopened.selection == view.selection
                && reopened.marks[0].points == view.marks[0].points && undoCount == view.undoList.count,
            "缩放、适应窗口不影响 PNG 字节、裁剪、工程坐标或撤销历史")
        let tall = raster(CGSize(width: 510, height: 6300)) {
            fill(CGRect(x: 0, y: 0, width: 510, height: 6300), .white)
        }!
        let long = Overlay(screen: screen, source: tall, mode: "stitched", windows: [])
        long.bars()
        long.adjustView(.actual)
        let middle = long.visibleSelection.origin
        long.panEditor(CGPoint(x: 0, y: 100000))
        let one = long.visibleSelection
        long.panEditor(CGPoint(x: 0, y: -100000))
        let other = long.visibleSelection
        try expect(
            long.displayZoom == "100%" && abs(one.height * screen.backingScaleFactor - 6300) < 0.01
                && one.minY > middle.y && other.minY < middle.y && one.minY >= 0
                && other.maxY <= long.bounds.maxY, "长图按物理像素查看并平移到两端")
        long.adjustView(.fit)
        try expect(
            long.visibleSelection == long.selection && long.bounds.contains(long.visibleSelection),
            "长图适应窗口后回到居中位置")
    }
}

extension SelfCheck {
    static func canvasChecks(_ screen: NSScreen, _ photo: CGImage, _ root: URL, _ store: UserDefaults) throws
    {
        let edit = Overlay(screen: screen, source: photo, mode: "edit", windows: [])
        let base = try photo.encoded("PNG")
        let old = try EditProject(edit).data()
        let reopened = try EditProject.open(old, on: screen)
        let unmodified = try reopened.render()?.encoded("PNG")
        try expect(unmodified == base && edit.canvasOutput.style == CanvasStyle(), "未选择画布效果时项目和原图像素不变")
        edit.choose(.box)
        let box = edit.selection.insetBy(dx: 18, dy: 20)
        edit.addMark(.box, at: box.origin)
        edit.marks[0].points.append(box.knobs[4])
        let marked = try edit.render()?.encoded("PNG")
        edit.mergeAnnotations()
        let merged = try edit.render()?.encoded("PNG")
        try expect(merged == marked && merged != base && edit.marks.isEmpty, "合并标注后图像与合并前一致")
        edit.undo()
        let restored = try edit.source.encoded("PNG")
        let editable = edit.marks.count == 1
        edit.undo(true)
        let redone = try edit.source.encoded("PNG")
        try expect(
            editable && restored == base && redone == marked && edit.marks.isEmpty, "合并后撤销恢复图层和原图，重做恢复合成图")
        edit.undo()
        var settings = CanvasStyle(
            backdrop: .gradient, top: "CDF2FA", bottom: "9782FF", inset: 48, corner: 24, shadow: 20,
            width: 528)
        let shelf = Backgrounds(store: store)
        try shelf.update("天光", style: settings)
        let saved = shelf.styles["天光"]
        try expect(
            saved?.inset == 48 && saved?.width == 0 && saved?.top == "CDF2FA" && saved?.backdrop == .gradient,
            "背景预设保存样式，忽略其他图像的输出尺寸")
        let dialog = CanvasDialog(photo, output: CanvasOutput(style: settings), shelf: shelf)
        let buttons = dialog.form.subviews.filter { !($0 is NSBox) }
        for control in buttons {
            guard dialog.form.bounds.contains(control.frame) else {
                throw ShotError("画布控件越界 \(control.frame)")
            }
            if let collision = buttons.first(where: { $0 !== control && $0.frame.intersects(control.frame) })
            {
                throw ShotError("画布控件重叠 \(control.frame) 与 \(collision.frame)")
            }
        }
        try expect(
            dialog.output != nil && dialog.preview.image != nil && dialog.presets.itemTitles.contains("天光"),
            "画布设置有实时预览和背景预设，控件均在边界内且不重叠")
        let view = dialog.form
        if let pixels = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.layoutSubtreeIfNeeded()
            view.cacheDisplay(in: view.bounds, to: pixels)
            if let capture = pixels.cgImage,
                let preview = raster(
                    capture.dimensions,
                    paint: {
                        let frame = CGRect(origin: .zero, size: capture.dimensions)
                        fill(frame, .windowBackgroundColor)
                        blit(capture, frame)
                    })
            {
                try preview.encoded("PNG").write(to: root.appendingPathComponent("canvas.png"))
            }
        }
        dialog.margin.stringValue = "-1"
        dialog.refresh()
        try expect(
            dialog.output == nil && !dialog.dialog.buttons[0].isEnabled
                && CanvasStyle(width: 65535, height: 65535, locked: false).size(for: photo.dimensions) == nil,
            "阻止负数边距和超像素限制的画布输出")
        edit.checkpoint()
        edit.canvasOutput = CanvasOutput(style: settings)
        guard let rendered = edit.render() else { throw ShotError("画布合成失败") }
        try rendered.encoded("PNG").write(to: root.appendingPathComponent("framed.png"))
        try expect(
            rendered.dimensions == CGSize(width: 528, height: 328) && edit.marks.count == 1
                && edit.contentImage()?.dimensions == photo.dimensions, "渐变、边距、圆角和阴影按比例输出，保留标注和 OCR 原始大小")
        edit.undo()
        let plain = try edit.render()?.encoded("PNG")
        edit.undo(true)
        try expect(plain == marked && edit.canvasOutput.style == settings, "画布设置支持撤销与重做")
        settings.backdrop = .photo
        settings.height = 270
        settings.locked = false
        edit.canvasOutput = CanvasOutput(style: settings, photo: photo)
        let project = try EditProject(edit).data()
        let file = try EditProject.open(project, on: screen)
        let before = try edit.render()?.encoded("PNG")
        let after = try file.render()?.encoded("PNG")
        try expect(
            file.canvasOutput.photo != nil && file.render()?.dimensions == CGSize(width: 528, height: 270)
                && before == after && before != nil, "自定义壁纸随项目写入，宽高独立调整后重开输出一致")
        try shelf.update("天光", style: nil)
        try expect(
            shelf.styles.isEmpty && (try? shelf.update("壁纸", style: settings)) == nil, "移除隔离测试预设，壁纸不会写入偏好域")
    }
}

extension SelfCheck {
    static func imageLayoutChecks(_ screen: NSScreen, _ photo: CGImage, _ root: URL) throws {
        let editor = Overlay(screen: screen, source: photo, mode: "edit", windows: [])
        editor.choose(.arrow)
        editor.setStyle("双向箭头")
        editor.thickness = 5
        let point = editor.selection.origin + CGPoint(x: 25, y: 40)
        editor.addMark(.arrow, at: point)
        editor.marks[0].points.append(point + CGPoint(x: 140, y: 0))
        let shaft = editor.marks[0]
        let tips = raster(CGSize(width: 180, height: 60)) {
            var arrow = shaft
            arrow.points = [CGPoint(x: 20, y: 30), CGPoint(x: 160, y: 30)]
            arrow.paint(on: photo, frame: CGRect(origin: .zero, size: photo.dimensions))
        }!
        let tipPixels = NSBitmapImageRep(cgImage: tips)
        let samples = [37, 143].map { tipPixels.colorAt(x: $0, y: 24)?.alphaComponent ?? 0 }
        try expect(
            shaft.variant == "双向箭头" && samples.allSatisfy { $0 > 0.9 }
                && tipPixels.colorAt(x: 90, y: 24)?.alphaComponent == 0, "双向箭头在直线两端绘制，杆身保持等宽")
        let before = try editor.render()?.encoded("PNG")
        let tile = raster(CGSize(width: 480, height: 280)) {
            fill(CGRect(x: 0, y: 0, width: 480, height: 280), NSColor(code: "#184b43"))
            printAt("02", CGPoint(x: 36, y: 98), 70, .white, bold: true)
        }!
        let panel = ImageLayoutDialog(ImageLayout(base: photo))
        panel.add(tile)
        let preview = panel.preview
        let first = preview.layoutModel.items[0].frame
        try expect(
            first.minX == CGFloat(photo.width) && first.maxY == CGFloat(photo.height) && preview.selected == 0
                && panel.layers.numberOfItems == 2, "新增图片与底图顶边对齐，自动向右扩展画布")
        let views = panel.form.subviews
        try expect(
            views.allSatisfy { a in
                panel.form.bounds.contains(a.frame)
                    && !views.contains { $0 !== a && $0.frame.intersects(a.frame) }
            }, "图片排版的按钮、选层菜单和缩放条不重叠")
        let transform = preview.mapping
        func mouse(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(
                with: type, location: preview.convert(point.applying(transform), to: nil), modifierFlags: [],
                timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        let center = CGPoint(x: first.midX, y: first.midY)
        let target = CGPoint(x: 242, y: -139)
        preview.mouseDown(with: mouse(.leftMouseDown, center))
        preview.mouseDragged(with: mouse(.leftMouseDragged, target))
        preview.mouseUp(with: mouse(.leftMouseUp, target))
        let model = preview.layoutModel
        let position = preview.mapping
        let handle = model.items[0].frame.knobs[4]
        let midpoint = model.items[0].frame.origin + CGPoint(x: 240, y: 140)
        func toInitial(_ point: CGPoint) -> CGPoint {
            point.applying(position).applying(transform.inverted())
        }
        preview.mouseDown(with: mouse(.leftMouseDown, toInitial(handle)))
        preview.mouseDragged(with: mouse(.leftMouseDragged, toInitial(midpoint)))
        preview.mouseUp(with: mouse(.leftMouseUp, toInitial(midpoint)))
        try expect(
            preview.layoutModel.items[0].frame == CGRect(x: 0, y: -280, width: 240, height: 140),
            "拖动角点等比缩放并固定对角位置")
        preview.layoutModel = model
        try expect(
            model.items[0].frame.origin == CGPoint(x: 0, y: -280)
                && model.page.height == CGFloat(photo.height + 280), "拖放图片到底图下方，边线吸附且允许负坐标")
        let relativeStart = (point - editor.frameOfImage.origin).scaled(editor.scale)
        let didApply = editor.applyArrangement(model)
        let resultStart = (editor.marks[0].start - editor.frameOfImage.origin).scaled(editor.scale)
        try expect(
            didApply && editor.source.height == photo.height + 280
                && (resultStart - relativeStart - CGPoint(x: 0, y: 280)).length < 0.001,
            "扩展底边时原图标注仍对准原像素")
        let exported = try editor.render()?.encoded("PNG")
        let project = try EditProject(editor).data()
        let loaded = try EditProject.open(project, on: screen)
        let restored = try loaded.render()?.encoded("PNG")
        try expect(
            loaded.arrangement?.items.count == 1 && loaded.arrangement?.items[0].frame == model.items[0].frame
                && restored == exported && restored != nil && loaded.selection == loaded.frameOfImage,
            "排版工程重开保留图层、坐标和导出像素")
        editor.undo()
        let undone = try editor.render()?.encoded("PNG")
        let intact = editor.arrangement == nil && undone == before && editor.marks[0].start == point
        editor.undo(true)
        let redone = try editor.render()?.encoded("PNG")
        try expect(intact && redone == exported && editor.arrangement?.items.count == 1, "撤销及重做恢复排版范围、标注与底图")
        editor.mergeAnnotations()
        let merged = editor.arrangement == nil && editor.marks.isEmpty
        editor.undo()
        try expect(
            merged && editor.arrangement?.items.count == 1 && editor.marks.first?.variant == "双向箭头",
            "合并后撤销可再次排版与调整双向箭头")
        preview.layoutModel.expand = false
        preview.layoutModel.resize(0, percent: 75)
        preview.layoutModel.move(0, to: CGPoint(x: 572, y: 68), tolerance: 0)
        try expect(
            preview.layoutModel.items[0].frame.width == 360
                && preview.layoutModel.rendered()?.dimensions == photo.dimensions, "关闭扩展仅导出底图范围，保留图层比例")
        preview.layoutModel.expand = true
        preview.layoutModel.move(0, to: CGPoint(x: CGFloat(photo.width + 24), y: 175), tolerance: 0)
        panel.add(photo)
        preview.selected = 0
        panel.raiseLayer()
        let front = preview.layoutModel.items.last?.frame.width == 360
        preview.selected = 0
        panel.removeLayer()
        try expect(
            front && preview.layoutModel.items.count == 1 && preview.layoutModel.items[0].image === tile,
            "调整叠放顺序和移除选中图片时保留其余图层")
        let view = panel.form
        if let pixels = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.layoutSubtreeIfNeeded()
            view.cacheDisplay(in: view.bounds, to: pixels)
            if let capture = pixels.cgImage,
                let preview = raster(
                    capture.dimensions,
                    paint: {
                        let frame = CGRect(origin: .zero, size: capture.dimensions)
                        fill(frame, .windowBackgroundColor)
                        blit(capture, frame)
                    })
            {
                try preview.encoded("PNG").write(to: root.appendingPathComponent("arrange.png"))
            }
        }
        var extreme = model
        extreme.items[0].frame.origin.x = 65535
        try expect(!extreme.valid && extreme.rendered() == nil, "超长画布在分配像素前拒绝输出")
    }
}
