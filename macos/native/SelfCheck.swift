import AVFoundation
import AppKit
import CoreImage
import ImageIO
import ScreenCaptureKit

// Offline diagnostics use only synthetic images, test PCM and temporary files. They never request TCC access.
enum SelfCheck {
    static var count = 0
    static func expect(_ condition: Bool, _ name: String) throws {
        guard condition else { throw ShotError("失败 · " + name) }
        count += 1
        print("✓ \(name)")
    }
    // WindowServer does not composite glass into NSView.cacheDisplay. Exercise the
    // real accessibility fallback for reproducible snapshots on a locked display.
    static func prepareSnapshot(_ view: NSView) {
        if let bar = view as? GlassSurface {
            bar.rebuild(DisplayOptions(solid: true, contrast: false, still: true))
            return
        }
        for child in view.subviews { prepareSnapshot(child) }
    }
    static func run() async -> Never {
        do {
            try await runIsolated()
            exit(0)
        } catch {
            print("✗ \(error.localizedDescription)")
            exit(1)
        }
    }
    private static func runIsolated() async throws {
        do {
            let fm = FileManager.default
            let root = fm.homeDirectoryForCurrentUser.appendingPathComponent("tmp", isDirectory: true)
                .appendingPathComponent("myshot-check-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            print("测试目录 \(root.path)")
            engine.preferences.folder = root.appendingPathComponent("Images", isDirectory: true)
            engine.privateBoard = NSPasteboard.withUniqueName()
            let domain = "io.github.laughmaker.myshot.check." + UUID().uuidString
            guard let defaults = UserDefaults(suiteName: domain) else { throw ShotError("无法隔离测试设置") }
            engine.selectionStore = defaults
            defer {
                engine.privateBoard?.releaseGlobally()
                defaults.removePersistentDomain(forName: domain)
            }
            engine.preferences.raw = [
                "rounded": false, "shadow": false, "scale": "高清", "format": "PNG", "saveDir": root.path,
                "history": false, "hash": true, "profile": "sRGB", "customColor": "rgb({r}, {g}, {b})",
            ]
            if #available(macOS 14.4, *), CommandLine.arguments.contains("--windows-only"),
                !CommandLine.arguments.contains("--offscreen") {
                try await captureOwnWindow(root)
                print("\(count) 项实窗检查通过")
                return
            }
            let canvas = CGRect(x: 0, y: 0, width: 480, height: 280)
            guard
                let photo = raster(
                    canvas.size, scale: 2,
                    paint: {
                        fill(canvas, .white)
                        fill(CGRect(x: 0, y: 140, width: 240, height: 140), NSColor(code: "#087afe"))
                        fill(CGRect(x: 0, y: 0, width: 240, height: 140), NSColor(code: "#ff3b30"))
                        printAt("SCREEN 365", CGPoint(x: 263, y: 135), 28, .black, bold: true)
                    })
            else { throw ShotError("无法生成测试图") }
            try expect(photo.width == 960 && photo.height == 560, "Retina 2× 尺寸")
            let crop = photo.section(CGRect(x: 18, y: 182, width: 82, height: 47), in: canvas)!
            let pixel = Sample(
                color: crop.pixel(at: CGPoint(x: 12, y: 12), in: CGRect(origin: .zero, size: crop.dimensions))
            )
            try expect(
                crop.width == 164 && crop.height == 94 && pixel.hex == "#087AFE",
                "Retina 裁切和 sRGB 取色，实测 \(pixel.hex)")
            let upper = Sample(color: photo.pixel(at: CGPoint(x: 100, y: 140.5), in: canvas))
            let lower = Sample(color: photo.pixel(at: CGPoint(x: 100, y: 139.5), in: canvas))
            try expect(upper.hex == "#087AFE" && lower.hex == "#FF3B30", "分界线两侧像素定位")
            let sample = Sample(color: NSColor(code: "#ff3b30"))
            try expect(sample.custom == "rgb(255, 59, 48)" && sample.hex == "#FF3B30", "自定义 RGB 和 HEX")
            try expect(
                canvas.resizing(at: 0, to: CGPoint(x: 30, y: 20)).size == CGSize(width: 450, height: 260)
                    && canvas.knobs.count == 8, "八向选区缩放")
            for fmt in ["PNG", "JPG", "HEIC", "TIFF"] {
                let data = try photo.encoded(fmt)
                let src = CGImageSourceCreateWithData(data as CFData, nil)
                let decoded = src.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
                try expect(decoded?.dimensions == photo.dimensions, "\(fmt) 编码与读回")
                if fmt == "PNG" { try data.write(to: root.appendingPathComponent("sample.png")) }
            }
            let target = try prefs.output("saveDir", "截图", "png")
            try photo.encoded("PNG").write(to: target, options: .withoutOverwriting)
            try expect(fm.fileExists(atPath: target.path), "按指定目录存盘")
            guard let screen = NSScreen.main else { throw ShotError("需要 macOS 图形会话。") }
            let v = Overlay(screen: screen, source: photo, mode: "edit", windows: [])
            let origin = v.selection.origin
            let initial = v.render()!
            try expect(initial.dimensions == photo.dimensions, "编辑器保留原始像素")
            let surface = GlassSurface(frame: CGRect(x: 0, y: 0, width: 204, height: 42), radius: 21)
            let control = ActionButton("测试") {}
            surface.content.addSubview(control)
            surface.rebuild(DisplayOptions(solid: false, contrast: false, still: false))
            if #available(macOS 26, *) {
                try expect(surface.effect is NSGlassEffectView, "系统 Liquid Glass 容器")
            }
            if #available(macOS 27, *) {
                try expect((surface.effect as? NSGlassEffectView)?.effectIsInteractive == true, "交互玻璃按压响应")
                surface.rebuild(DisplayOptions(solid: false, contrast: false, still: true))
                try expect(
                    (surface.effect as? NSGlassEffectView)?.effectIsInteractive == false, "减弱动态效果时关闭玻璃形变")
            }
            surface.rebuild(DisplayOptions(solid: true, contrast: false, still: false))
            try expect(
                surface.effect?.layer?.backgroundColor?.alpha == 1 && control.isDescendant(of: surface),
                "降低透明度时保留控件与不透明底色")
            surface.rebuild(DisplayOptions(solid: false, contrast: true, still: false))
            try expect(
                (surface.effect?.layer?.borderWidth ?? 0) >= 1 && control.isDescendant(of: surface),
                "增强对比度时使用实色边框")
            surface.rebuild(DisplayOptions(solid: false, contrast: false, still: false))
            try expect(
                control.isDescendant(of: surface) && surface.content.subviews.count == 1, "恢复玻璃时保留原控件且不重复添加")
            let testView = Overlay(screen: screen, source: photo, mode: "area", windows: [])
            let start = CGPoint(x: 87, y: 103)
            let end = CGPoint(x: 447, y: 304)
            func gesture(_ kind: NSEvent.EventType, _ location: CGPoint) -> NSEvent {
                NSEvent.mouseEvent(
                    with: kind, location: location, modifierFlags: [], timestamp: 0, windowNumber: 0,
                    context: nil,
                    eventNumber: 1, clickCount: 1, pressure: 1)!
            }
            for point in [
                CGPoint(x: 1, y: 1), CGPoint(x: 1, y: testView.bounds.maxY - 1),
                CGPoint(x: testView.bounds.maxX - 1, y: 1),
                CGPoint(x: testView.bounds.maxX - 1, y: testView.bounds.maxY - 1),
            ] {
                testView.cursorPoint = point
                testView.layoutSubtreeIfNeeded()
                guard let hud = testView.hud, !hud.loupe.isHidden, testView.bounds.contains(hud.loupe.frame),
                    !hud.loupe.frame.intersects(hud.prompt.frame), !hud.loupe.frame.contains(point)
                else { throw ShotError("屏幕角落的取色提示越界或重叠") }
            }
            try expect(testView.hud?.prompt.isHidden == false, "取色放大镜与提示在四角避让指针")
            testView.mouseDown(with: gesture(.leftMouseDown, start))
            testView.mouseDragged(with: gesture(.leftMouseDragged, end))
            testView.mouseUp(with: gesture(.leftMouseUp, end))
            try expect(testView.selection == start.rect(to: end) && testView.toolbar != nil, "鼠标框选与工具栏弹出")
            testView.layoutSubtreeIfNeeded()
            let handle = CGPoint(x: testView.radiusTrack.minX + 4, y: testView.radiusTrack.midY)
            testView.mouseDown(with: gesture(.leftMouseDown, handle))
            try expect(testView.draggingRadius && testView.corner == 0, "抓住圆角滑块时保留鼠标偏移")
            let middle = handle + CGPoint(x: testView.radiusTrack.width / 2, y: 0)
            testView.mouseDragged(with: gesture(.leftMouseDragged, middle))
            try expect(testView.corner == 50, "圆角滑块连续跟随拖动")
            testView.mouseUp(with: gesture(.leftMouseUp, handle))
            if let bar = testView.toolbar {
                let buttons = bar.controls.subviews.compactMap { $0 as? NSButton }
                try expect(buttons.count == 17 && buttons.allSatisfy { $0.image != nil }, "精简工具栏按钮与图标")
                let example = ShortcutHint("长截图  S")
                try expect(example.name == "长截图" && example.binding == "S", "工具悬停快捷键提示")
            }
            testView.choose(.arrow)
            let a = start + CGPoint(x: 21, y: 28)
            let b = end - CGPoint(x: 45, y: 40)
            testView.mouseDown(with: gesture(.leftMouseDown, a))
            testView.mouseDragged(with: gesture(.leftMouseDragged, b))
            testView.mouseUp(with: gesture(.leftMouseUp, b))
            try expect(testView.marks.first?.points == [a, b], "选区内拖动标注")
            let undoFrame = testView.toolbar?.controls.subviews.first { $0.accessibilityLabel() == "撤销  ⌘Z" }?
                .frame
            testView.undo()
            let undoAfter = testView.toolbar?.controls.subviews.first { $0.accessibilityLabel() == "撤销  ⌘Z" }?
                .frame
            try expect(undoFrame != nil && undoAfter == undoFrame, "撤销和重做时工具条键位保持不动")
            testView.undo(true)
            if let palette = testView.palette?.controls {
                let buttons = palette.subviews.compactMap { $0 as? ActionButton }
                try expect(
                    buttons.count == 16
                        && buttons.allSatisfy {
                            $0.accessibilityLabel()?.isEmpty == false && $0.frame.width >= 24
                        },
                    "调色板和线宽控件的名称与命中范围")
                guard let blue = buttons.first(where: { $0.accessibilityLabel() == "蓝色" }) else {
                    throw ShotError("蓝色按钮丢失")
                }
                blue.performClick(nil)
                try expect(testView.tint == NSColor(code: "#007aff"), "调色板点击应用选择的颜色")
            } else {
                throw ShotError("绘制箭头后缺少调色板")
            }
            testView.beginText(at: a)
            testView.textEditor?.string = "第一行\n第二行"
            testView.textEditor?.fit()
            testView.completeText()
            try expect(
                testView.marks.count == 2 && testView.marks[1].text == "第一行\n第二行"
                    && testView.selection.contains(testView.marks[1].area), "选区内多行文字编辑与定位")
            testView.beginText(at: a, replacing: 1)
            testView.textEditor?.string = "不保存"
            testView.completeText(cancel: true)
            try expect(testView.marks[1].text == "第一行\n第二行", "取消改字时保留原标注")
            testView.beginText(at: a, replacing: 1)
            testView.textEditor?.string = "更改"
            testView.completeText()
            testView.undo()
            try expect(testView.marks[1].text == "第一行\n第二行", "双击编辑文字后的撤销")
            let board = CGRect(x: 0, y: 0, width: 920, height: 540)
            let demo = raster(board.size, scale: 2) {
                fill(board, NSColor(code: "#f3f5f7"))
                fill(board.insetBy(dx: 48, dy: 52), .white, 16)
                printAt("MyShot", CGPoint(x: 87, y: 401), 32, NSColor(code: "#181b25"), bold: true)
                printAt("屏幕截图与标注", CGPoint(x: 86, y: 364), 18, .darkGray)
                for i in 0..<7 {
                    fill(
                        CGRect(x: 90, y: CGFloat(300 - 31 * i), width: CGFloat(118 + i * 33), height: 12),
                        NSColor(code: "#cadaef"), 5)
                }
                blit(photo, CGRect(x: 449, y: 150, width: 380, height: 220))
            }!
            for (i, kind) in Tool.allCases.filter({ $0 != .cutout && $0 != .erase }).enumerated() {
                let x = CGFloat((i % 4) * 105 + 14)
                let y = CGFloat(i / 4 * 76 + 20)
                let start = origin + CGPoint(x: x, y: y)
                v.addMark(kind, at: start, text: kind == .number ? "1" : "示例")
                v.marks[i].points.append(start + CGPoint(x: 80, y: 51))
            }
            let rendered = v.render()!
            try rendered.encoded("PNG").write(to: root.appendingPathComponent("markup.png"))
            let renderedBytes = try rendered.encoded("PNG")
            let initialBytes = try initial.encoded("PNG")
            try expect(renderedBytes != initialBytes && v.marks.count == 12, "12 类标注合成")
            v.undo()
            let less = v.marks.count
            v.undo(true)
            try expect(less == 11 && v.marks.count == 12, "标注撤销与重做")
            let preview = Overlay(screen: screen, source: demo, mode: "edit", windows: [])
            let p = preview.selection.origin
            preview.marks = [
                Mark(
                    tool: .box, points: [p + CGPoint(x: 439, y: 140), p + CGPoint(x: 839, y: 380)],
                    color: .systemRed, width: 3),
                Mark(
                    tool: .arrow, points: [p + CGPoint(x: 339, y: 410), p + CGPoint(x: 466, y: 334)],
                    color: .systemRed, width: 4),
                Mark(
                    tool: .number, points: [p + CGPoint(x: 319, y: 418)], color: .systemRed, width: 4,
                    text: "1"),
            ]
            preview.tool = .arrow
            preview.bars()
            let initialSelection = preview.selection
            for y: CGFloat in [0, 31, preview.bounds.midY, preview.bounds.height - 84] {
                preview.selection = CGRect(x: preview.bounds.width - 64, y: y, width: 64, height: 74)
                preview.bars()
                guard let bar = preview.toolbar, let palette = preview.palette else {
                    throw ShotError("缺少标注工具条")
                }
                try expect(
                    preview.bounds.contains(bar.frame) && preview.bounds.contains(palette.frame)
                        && !bar.frame.intersects(palette.frame)
                        && bar.controls.subviews.allSatisfy { bar.bounds.contains($0.frame) },
                    "边缘选区工具与调色板无重叠 · y=\(Int(y))")
            }
            preview.selection = initialSelection
            preview.bars()
            preview.layoutSubtreeIfNeeded()
            try expect(
                preview.hud?.size.isHidden == false && preview.hud?.loupe.isHidden == true
                    && preview.hud?.size.hitTest(.zero) == nil, "选区尺寸提示不拦截鼠标")
            let exportedBefore = try preview.render()?.encoded("PNG")
            prepareSnapshot(preview)
            preview.layoutSubtreeIfNeeded()
            let exportedAfter = try preview.render()?.encoded("PNG")
            try expect(exportedBefore != nil && exportedBefore == exportedAfter, "工具材质切换不改变导出像素")
            let viewRegion = preview.selection.union(preview.palette?.frame ?? preview.selection).union(
                preview.hud?.size.frame ?? preview.selection
            ).union(preview.zoomControls?.frame ?? preview.selection).insetBy(dx: -34, dy: -20).intersection(
                preview.bounds)
            if let bitmap = preview.bitmapImageRepForCachingDisplay(in: viewRegion) {
                preview.cacheDisplay(in: viewRegion, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])?.write(
                    to: root.appendingPathComponent("editor.png"))
            }
            engine.preferences.raw["shadow"] = true
            engine.preferences.raw["rounded"] = true
            try expect(
                photo.decorate(2).width > photo.width
                    && (photo.framed("MacBook Pro")?.height ?? 0) > photo.height,
                "圆角、阴影、带壳合成")
            let pin = PinPanel(image: photo, position: nil)
            pin.resize(0.6)
            try expect(pin.zoom == 0.6 && pin.level == .floating, "贴图缩放与悬浮层级")
            pin.view.mouseEntered(with: gesture(.mouseMoved, .zero))
            pin.view.layoutSubtreeIfNeeded()
            try expect(!pin.view.opacity.isHidden && pin.view.tools.count == 3, "贴图悬停显示透明度和三项操作")
            pin.resize(145 / pin.base.width)
            pin.view.layoutSubtreeIfNeeded()
            try expect(
                pin.view.opacity.isHidden
                    && pin.view.tools.allSatisfy { !$0.isHidden && $0.frame.width >= 24 },
                "窄贴图收起滑块并保留操作")
            pin.orderOut(nil)
            try stitchCheck()
            try scrollPreviewChecks(screen, root)
            let lines = try await Task.detached {
                try VisionTool.lines(in: photo, language: "en-US", qr: false)
            }
            .value
            try expect(lines.map(\.text).joined().contains("365"), "Vision 文字识别")
            let reader = TextPanel()
            reader.display("首行，\n第二行。", append: false)
            reader.display("第 三 行！", append: true)
            try expect(
                TextPanel.format(reader.editor.string, removeSpaces: true, join: true, english: true)
                    == "首行,第二行.第三行!", "连续识别、空格、换行与英文标点")
            try expect(
                reader.panel.contentView?.bounds.size == CGSize(width: 750, height: 550)
                    && Gallery("library").panel.contentView?.bounds.size == CGSize(width: 600, height: 533),
                "识别窗口与贴图库内容尺寸")
            let videoView = Overlay(screen: screen, source: photo, mode: "record", windows: [])
            videoView.select(canvas)
            videoView.bars()
            guard let setup = videoView.videoControls else { throw ShotError("找不到录屏面板") }
            try expect(
                setup.frame.size == CGSize(width: 608, height: 266) && videoView.bounds.contains(setup.frame),
                "录屏面板尺寸与边界")
            setup.fps.selectItem(withTitle: "60 FPS")
            setup.delay.selectItem(at: 5)
            setup.toggles["systemAudio"]?.state = .on
            setup.compact = true
            videoView.bars()
            setup.compact = false
            videoView.bars()
            let session = setup.choices
            try expect(
                session.int("fps") == 60 && session.int("recordDelay") == 5 && session.flag("systemAudio")
                    && !prefs.flag("systemAudio") && session.int("maxTime") == 0, "录制参数收起后保留且不改变下次默认值")
            let scaled = Recorder.pixelSize(rect: CGRect(x: 0, y: 0, width: 2560, height: 1440), scale: 2)
            try expect(scaled == CGSize(width: 4096, height: 2304), "录制尺寸按比例限制且保持偶数像素")
            let glassOptions = DisplayOptions(solid: false, contrast: false, still: false)
            setup.rebuild(DisplayOptions(solid: false, contrast: true, still: true))
            setup.rebuild(glassOptions)
            try expect(
                setup.choices.int("fps") == 60 && setup.choices.flag("systemAudio")
                    && setup.choices.int("recordDelay") == 5, "切换辅助功能后保留录屏参数")
            prepareSnapshot(setup)
            if let bitmap = setup.bitmapImageRepForCachingDisplay(in: setup.bounds) {
                setup.layoutSubtreeIfNeeded()
                setup.cacheDisplay(in: setup.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])?.write(
                    to: root.appendingPathComponent("record.png"))
            }
            let shell = ShellWindow()
            let audioWindow = AudioWindow(owner: engine.recorder)
            try expect(
                shell.panel.contentView?.bounds.size == CGSize(width: 800, height: 620)
                    && shell.tiles.count == 29
                    && shell.tiles.allSatisfy {
                        $0.image != nil && $0.bounds.size == CGSize(width: 160, height: 120)
                    }, "带壳截图窗口与 29 个模型预览")
            let thumb = GalleryItem(origin: .zero, preview: photo) { _ in }
            try expect(
                thumb.bounds.size == CGSize(width: 160, height: 100)
                    && thumb.bounds.contains(thumb.actions.frame) && thumb.actions.content.subviews.count == 4
                    && thumb.actions.content.subviews.allSatisfy {
                        thumb.actions.bounds.contains($0.frame) && $0.frame.width >= 26
                    }, "贴图库缩略图与悬浮按钮位置")
            try expect(
                audioWindow.panel.contentView?.bounds.size == CGSize(width: 396, height: 246)
                    && audioWindow.timer.frame.width == 316, "录音面板与计时器尺寸")
            audioWindow.device.addItems(withTitles: ["不录制麦克风", "系统默认麦克风"])
            try audioControlChecks(audioWindow)
            audioWindow.device.selectItem(at: 1)
            audioWindow.update(.idle)
            shell.select(0)
            let library = Gallery("library")
            library.showEntries([])
            let info = library.panel.contentView?.subviews.compactMap { $0 as? GlassSurface }.first?.content
                .subviews.compactMap { $0 as? NSButton }
            try expect(info?.map(\.isEnabled) == [false, false, true, false], "空图库禁用翻页和清空，保留打开文件夹")
            reader.panel.setContentSize(reader.panel.contentMinSize)
            reader.panel.contentView?.layoutSubtreeIfNeeded()
            guard let footer = reader.panel.contentView?.subviews.compactMap({ $0 as? GlassSurface }).first
            else {
                throw ShotError("缺少识别操作条")
            }
            let frames = footer.content.subviews.compactMap { $0 as? NSButton }.map(\.frame).sorted {
                $0.minX < $1.minX
            }
            try expect(
                frames.count == 6 && frames.allSatisfy { footer.bounds.contains($0) }
                    && zip(frames, frames.dropFirst()).allSatisfy { $0.maxX <= $1.minX }, "最小识别窗口的六个按钮无重叠")
            reader.panel.setContentSize(CGSize(width: 750, height: 550))
            for (name, panel) in [("OCR", reader.panel), ("贴图库", library.panel)] {
                guard let root = panel.contentView,
                    let bar = root.subviews.compactMap({ $0 as? GlassSurface }).first
                else { throw ShotError("找不到底部操作条") }
                let buttons = bar.content.subviews.compactMap { $0 as? ActionButton }
                for options in [
                    glassOptions, DisplayOptions(solid: true, contrast: false, still: true), glassOptions,
                    DisplayOptions(solid: false, contrast: true, still: false),
                ] {
                    bar.rebuild(options)
                    root.layoutSubtreeIfNeeded()
                    guard bar.content.frame.size == bar.bounds.size,
                        buttons.allSatisfy({
                            bar.bounds.contains($0.convert($0.bounds, to: bar))
                                && !$0.isHiddenOrHasHiddenAncestor
                        })
                    else { throw ShotError("\(name) 材质切换导致底部按钮越界") }
                }
                try expect(buttons.count == (name == "OCR" ? 6 : 4), "\(name) 反复切换玻璃、实色与高对比度后按钮仍可见")
            }
            for (name, window) in [
                ("models", shell.panel), ("ocr", reader.panel), ("audio", audioWindow.panel),
                ("library", library.panel),
            ] {
                if let view = window.contentView { prepareSnapshot(view) }
                if let view = window.contentView,
                    let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
                {
                    view.layoutSubtreeIfNeeded()
                    view.cacheDisplay(in: view.bounds, to: bitmap)
                    if let capture = bitmap.cgImage,
                        let preview = raster(
                            capture.dimensions,
                            paint: {
                                let box = CGRect(origin: .zero, size: capture.dimensions)
                                fill(box, .windowBackgroundColor)
                                blit(capture, box)
                            })
                    {
                        try preview.encoded("PNG").write(to: root.appendingPathComponent(name + ".png"))
                    }
                }
            }
            let generator = CIFilter(
                name: "CIQRCodeGenerator", parameters: ["inputMessage": Data("NSH365".utf8)])!
            let qrImage = generator.outputImage!.transformed(by: CGAffineTransform(scaleX: 12, y: 12))
            let code = ciContext.createCGImage(qrImage, from: qrImage.extent)!
            let qr = raster(CGSize(width: 404, height: 404)) {
                fill(CGRect(x: 0, y: 0, width: 404, height: 404), .white)
                blit(code, CGRect(x: 54, y: 54, width: 296, height: 296))
            }!
            let results = try await Task.detached { try VisionTool.lines(in: qr, language: nil, qr: true) }
                .value
            try expect(results.first?.text == "NSH365", "二维码内容识别")
            try stepChecks(screen, root)
            try await workflowChecks(photo, screen, root)
            try await outputChecks(photo, qr, screen, root)
            try captureActionChecks(photo, screen)
            try await media(root)
            if #available(macOS 14.4, *), !CommandLine.arguments.contains("--offscreen") {
                try await captureOwnWindow(root)
            }
            print("\(count) 项原生检查通过")
        }
    }
    static func stitchCheck() throws {
        let image = raster(CGSize(width: 630, height: 660)) {
            for i in 0..<660 {
                fill(
                    CGRect(x: 0, y: i, width: 630, height: 1),
                    NSColor(white: CGFloat((i * i * 13 + i * 41) % 251) / 251, alpha: 1))
            }
            for i in 0..<630 {
                fill(
                    CGRect(x: i, y: 0, width: 1, height: 660),
                    NSColor(white: CGFloat((i * i * 9 + i * 73) % 241) / 241, alpha: 0.5))
            }
        }!
        for horizontal in [false, true] {
            var st = Stitcher(horizontal: horizontal)
            let expected = [300, 74, 112, 0]
            for (i, offset) in [0, 74, 186, 186].enumerated() {
                let r =
                    horizontal
                    ? CGRect(x: offset, y: 0, width: 300, height: 400)
                    : CGRect(x: 0, y: offset, width: 400, height: 300)
                let delta = try st.add(image.cropping(to: r)!)
                guard delta == expected[i] else { throw ShotError("拼接偏移 \(delta)，预期 \(expected[i])") }
            }
            let joined = st.result()!
            let rect = CGRect(origin: .zero, size: joined.dimensions)
            let original = image.cropping(to: rect)!
            let a = StripSample(joined, horizontal: horizontal)
            let b = StripSample(original, horizontal: horizontal)
            try expect(st.extent == 486 && a?.values == b?.values, (horizontal ? "横向" : "纵向") + "拼接、去重、逐行比对")
            var back = Stitcher(horizontal: horizontal)
            for (offset, expectedShift) in [(186, 300), (74, 112), (74, 0), (0, 74)] {
                let r =
                    horizontal
                    ? CGRect(x: offset, y: 0, width: 300, height: 400)
                    : CGRect(x: 0, y: offset, width: 400, height: 300)
                let delta = try back.add(image.cropping(to: r)!)
                guard delta == expectedShift else { throw ShotError("反向拼接偏移 \(delta)，预期 \(expectedShift)") }
            }
            let reversed = back.result()!
            try expect(
                back.extent == 486 && StripSample(reversed, horizontal: horizontal)?.values == b?.values,
                horizontal ? "向左拼接" : "向上拼接")
            try comparePreview(st, to: original)
            try comparePreview(back, to: original)
        }
    }
    // The filter is scoped strictly to this process's synthetic window. No display or microphone is sampled.
    @available(macOS 14.4, *)
    static func captureOwnWindow(_ root: URL) async throws {
        let rect = CGRect(x: 0, y: 0, width: 320, height: 180)
        let test = NSPanel(
            contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        test.title = "MyShot · 窗口采集自检"
        test.hasShadow = false
        test.hidesOnDeactivate = false
        test.ignoresMouseEvents = true
        test.isReleasedWhenClosed = false
        test.backgroundColor = .blue
        test.center()
        test.orderFrontRegardless()
        defer { test.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(180))
        let content = try await SCShareableContent.currentProcess
        guard
            let own = content.windows.first(where: {
                Int($0.windowID) == test.windowNumber && $0.owningApplication?.processID == getpid()
            })
        else { throw ShotError("未能枚举自检窗口") }
        let filter = SCContentFilter(desktopIndependentWindow: own)
        let configuration = SCStreamConfiguration()
        configuration.width = 320
        configuration.height = 180
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 15)
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        let photo = try await SCScreenshotManager.captureImage(
            contentFilter: filter, configuration: configuration)
        let color = photo.pixel(at: CGPoint(x: 160, y: 90), in: rect).usingColorSpace(.sRGB) ?? .black
        try expect(
            photo.dimensions == rect.size && color.blueComponent > 0.7 && color.redComponent < 0.35,
            "ScreenCaptureKit 本进程测试窗口截图与颜色校验")
        guard let screen = test.screen else { throw ShotError("无法定位测试窗口的显示器") }
        try await windowSelectionChecks(own, screen, photo)
        try await multipleWindowChecks(own, screen, photo)
        try await capturePanelChecks(test, screen, photo, root)
        let host = Overlay(screen: screen, source: photo, mode: "record", windows: [own])
        host.select(rect)
        host.selectedWindow = own
        host.bars()
        guard let setup = host.videoControls else { throw ShotError("找不到录屏范围") }
        try expect(
            setup.singleWindow && !setup.camera.isEnabled && setup.toggles["systemAudio"]?.title == "录制应用声音",
            "选择单个窗口时切换为独立采集与应用音源")
        setup.mode.selectItem(at: 0)
        setup.updateMode()
        try expect(
            !setup.singleWindow && setup.camera.isEnabled && setup.toggles["systemAudio"]?.title == "录制系统声音",
            "窗口切回选区时恢复画中画与系统声音")
        let video = root.appendingPathComponent("window.mp4")
        let writer = try MediaWriter(url: video, size: rect.size, audio: false, fps: 15)
        let stream = SCStream(filter: filter, configuration: configuration, delegate: writer)
        try stream.addStreamOutput(writer, type: .screen, sampleHandlerQueue: writer.queue)
        try await stream.startCapture()
        let start = CACurrentMediaTime()
        for i in 0..<10 {
            try await Task.sleep(for: .milliseconds(90))
            if i == 3 { writer.pause(true) }
            if i == 5 { writer.pause(false) }
            test.backgroundColor = NSColor(srgbRed: CGFloat(i) / 18, green: 0.25, blue: 0.95, alpha: 1)
            test.displayIfNeeded()
        }
        let duration = CACurrentMediaTime() - start - 0.18
        try await stream.stopCapture()
        try await writer.finish(duration: duration)
        let output = AVURLAsset(url: video)
        let written = try await output.load(.duration).seconds
        let frames = writer.queue.sync { writer.frames }
        try expect(frames >= 3 && abs(written - duration) < 0.15, "SCStream 本进程实时采集、暂停、继续与编码（\(frames) 帧）")
        let gif = root.appendingPathComponent("window.gif")
        try await MediaTool.gif(video, to: gif, fps: 10)
        guard let streamGIF = CGImageSourceCreateWithURL(gif as CFURL, nil) else { throw ShotError("实录 GIF 无法读回") }
        let n = CGImageSourceGetCount(streamGIF)
        guard n > 1, let startFrame = CGImageSourceCreateImageAtIndex(streamGIF, 0, nil),
            let endFrame = CGImageSourceCreateImageAtIndex(streamGIF, n - 1, nil) else { throw ShotError("实录 GIF 缺帧") }
        let probe = CGPoint(x: rect.midX, y: rect.midY)
        let firstRed = startFrame.pixel(at: probe, in: rect).usingColorSpace(.sRGB)?.redComponent ?? 1
        let lastRed = endFrame.pixel(at: probe, in: rect).usingColorSpace(.sRGB)?.redComponent ?? 0
        try expect(n == Int(ceil(written * 10)) && endFrame.dimensions == rect.size && lastRed - firstRed > 0.2,
                   "实录转 GIF 读回 \(n) 帧，尺寸、时长和首尾颜色变化正确")
        try await livePreviewCheck(test, screen, filter, root)
        try pinWindowChecks(photo, root)
    }
    static func media(_ root: URL) async throws {
        let url = root.appendingPathComponent("video.mp4")
        let gif = root.appendingPathComponent("test.gif")
        let sound = root.appendingPathComponent("silence.caf")
        let wave = root.appendingPathComponent("test.wav")
        let mix = root.appendingPathComponent("mix.mp4")
        let writer = try MediaWriter(url: url, size: CGSize(width: 320, height: 180), audio: false, fps: 10)
        for frame in 0..<10 {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(
                nil, 320, 180, kCVPixelFormatType_32BGRA,
                [kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]] as CFDictionary, &buffer)
            guard let buffer else { throw ShotError("像素缓冲初始化失败") }
            CVPixelBufferLockBaseAddress(buffer, [])
            let ctx = CGContext(
                data: CVPixelBufferGetBaseAddress(buffer), width: 320, height: 180, bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                    | CGBitmapInfo.byteOrder32Little.rawValue)!
            ctx.setFillColor(NSColor.systemBlue.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: 320, height: 180))
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(CGRect(x: frame * 25, y: 44, width: 64, height: 64))
            CVPixelBufferUnlockBaseAddress(buffer, [])
            var format: CMVideoFormatDescription?
            CMVideoFormatDescriptionCreateForImageBuffer(
                allocator: nil, imageBuffer: buffer, formatDescriptionOut: &format)
            var timing = CMSampleTimingInfo(
                duration: CMTime(value: 1, timescale: 10),
                presentationTimeStamp: CMTime(value: Int64(frame), timescale: 10), decodeTimeStamp: .invalid)
            var sample: CMSampleBuffer?
            CMSampleBufferCreateReadyWithImageBuffer(
                allocator: nil, imageBuffer: buffer, formatDescription: format!, sampleTiming: &timing,
                sampleBufferOut: &sample)
            writer.queue.sync { writer.append(sample!, to: writer.video!) }
            try await Task.sleep(for: .milliseconds(15))
        }
        let recording = Recorder()
        recording.kind = "record"
        recording.base = url
        recording.writer = writer
        let emptyMic = try MediaWriter(url: root.appendingPathComponent("empty-input.m4a"), size: nil, audio: true)
        recording.micFile = emptyMic.writer.outputURL
        let surviving = try await recording.finishTracks(duration: 1, microphoneWriter: emptyMic)
        try expect(writer.closed && emptyMic.closed && surviving.sources == [url] && surviving.missing == ["麦克风声音"],
                   "指定麦克风零样本仍封装十帧录屏，标明缺失麦克风并关闭两路写入器")
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        try expect(duration > 0.85 && duration < 1.15, "H.264 录制与时长读回")
        try await MediaTool.gif(url, to: gif, fps: 10)
        let decoder = CGImageSourceCreateWithURL(gif as CFURL, nil)!
        try expect(CGImageSourceGetCount(decoder) == 10, "GIF 逐帧导出，10 FPS")
        for i in 0..<10 {
            guard let frame = CGImageSourceCreateImageAtIndex(decoder, i, nil) else { throw ShotError("GIF 第 \(i + 1) 帧无法解码") }
            let bitmap = NSBitmapImageRep(cgImage: frame)
            func red(_ x: Int) -> CGFloat {
                bitmap.colorAt(x: x, y: 82)?.usingColorSpace(.sRGB)?.redComponent ?? -1
            }
            let x = i * 25
            guard red(x + 8) > 0.8, red(x + 56) > 0.8, (0...0.55).contains(red(x + 75)) else {
                throw ShotError("GIF 第 \(i + 1) 帧白块位置不符")
            }
        }
        try expect(true, "GIF 解码 10 帧，逐帧核对移动白块和蓝色背景的位置")
        do {
            let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
            var settings = format.settings
            settings[AVLinearPCMIsNonInterleaved] = false
            let file = try AVAudioFile(forWriting: sound, settings: settings)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000)!
            buffer.frameLength = 48000
            for i in 0..<2 { buffer.floatChannelData?[i].initialize(repeating: 0, count: 48000) }
            try file.write(from: buffer)
        }
        try await MediaTool.exportPCM([sound], to: wave)
        let pcm = try AVAudioFile(forReading: wave)
        try expect(pcm.length == 48000, "WAV 静音音轨读回")
        // Simulate a selected input or system capture writing lossless frames into a MOV container.
        let trackURL = root.appendingPathComponent("capture.mov")
        let lossless = try MediaWriter(url: trackURL, size: nil, audio: true)
        let assetAudio = AVURLAsset(url: sound)
        let tracksIn = try await assetAudio.loadTracks(withMediaType: .audio)
        let audioReader = try AVAssetReader(asset: assetAudio)
        let samples = AVAssetReaderTrackOutput(track: tracksIn[0], outputSettings: MediaTool.pcm())
        audioReader.add(samples)
        guard audioReader.startReading() else { throw ShotError("无法读取测试音频") }
        while let sample = samples.copyNextSampleBuffer() {
            for _ in 0..<120 {
                if lossless.queue.sync(execute: { lossless.sound?.isReadyForMoreMediaData == true }) { break }
                try await Task.sleep(for: .milliseconds(5))
            }
            lossless.queue.sync { lossless.append(sample, to: lossless.sound!) }
        }
        let system = try MediaWriter(url: root.appendingPathComponent("empty-system.mov"), size: nil, audio: true)
        let audioOnly = Recorder()
        audioOnly.kind = "audio"
        audioOnly.base = system.writer.outputURL
        audioOnly.writer = system
        audioOnly.micFile = trackURL
        let recovered = try await audioOnly.finishTracks(duration: 1, microphoneWriter: lossless)
        try expect(system.closed && lossless.closed && recovered.sources == [trackURL] && recovered.missing == ["系统声音"],
                   "纯录音系统轨零样本，仍能封装并读回有效麦克风 PCM 轨")
        let noVideo = try MediaWriter(url: root.appendingPathComponent("empty-video.mp4"),
                                      size: CGSize(width: 320, height: 180), audio: false)
        recording.base = noVideo.writer.outputURL
        recording.writer = noVideo
        recording.micFile = sound
        var videoError = ""
        do { _ = try await recording.finishTracks(duration: 1, microphoneWriter: nil) }
        catch { videoError = error.localizedDescription }
        try expect(noVideo.closed && videoError.contains("录屏画面") && !videoError.contains("麦克风"),
                   "录屏无画面时拒绝把有效声音当作视频导出")
        let noSystem = try MediaWriter(url: root.appendingPathComponent("zero-system.m4a"), size: nil, audio: true)
        let noMic = try MediaWriter(url: root.appendingPathComponent("zero-mic.m4a"), size: nil, audio: true)
        audioOnly.base = noSystem.writer.outputURL
        audioOnly.writer = noSystem
        audioOnly.micFile = noMic.writer.outputURL
        var audioError = ""
        do { _ = try await audioOnly.finishTracks(duration: 1, microphoneWriter: noMic) }
        catch { audioError = error.localizedDescription }
        try expect(noSystem.closed && noMic.closed && audioError.contains("系统声音") && audioError.contains("麦克风声音"),
                   "双音源均无样本时关闭两路并报告全部错误")
        let sourceTracks = try await AVURLAsset(url: trackURL).loadTracks(withMediaType: .audio)
        let details = try await sourceTracks.first?.load(.formatDescriptions)
        try expect(details?.first?.mediaSubType.rawValue == kAudioFormatLinearPCM, "无压缩录音在采集阶段保留 PCM，跳过 AAC")
        let aiff = root.appendingPathComponent("test.aiff")
        try await MediaTool.exportPCM([trackURL, sound], to: aiff)
        let audioFile = try AVAudioFile(forReading: aiff)
        let descriptor = audioFile.fileFormat.streamDescription.pointee
        try expect(
            audioFile.length == 48000 && descriptor.mSampleRate == 48000 && descriptor.mBitsPerChannel == 16
                && descriptor.mFormatFlags & kAudioFormatFlagIsBigEndian != 0, "AIFF 48 kHz 16 位大端双轨混合及读回")
        try await MediaTool.mix([url, sound], into: mix, video: true)
        let tracks = try await AVURLAsset(url: mix).load(.tracks)
        try expect(tracks.count == 2, "MP4 音视频合成")
        let trim = root.appendingPathComponent("trim.mp4")
        let range = CMTimeRange(start: CMTime(value: 2, timescale: 10), end: CMTime(value: 7, timescale: 10))
        try await MediaTool.export(AVURLAsset(url: mix), to: trim, video: true, range: range)
        let clipped = AVURLAsset(url: trim)
        let (clipDuration, clipTracks) = try await clipped.load(.duration, .tracks)
        try expect(abs(clipDuration.seconds - 0.5) < 0.05 && clipTracks.count == 2,
                   "剪辑取 0.2 到 0.7 秒，读回半秒 MP4 及音视频双轨")
        let m4a = root.appendingPathComponent("mix.m4a")
        try await MediaTool.mix([sound, wave], into: m4a, video: false)
        let audio = try await AVURLAsset(url: m4a).load(.duration).seconds
        try expect(audio > 0.95, "M4A 双音轨混合")
        try await recordingOutputChecks(root)
    }
    static func recordingOutputChecks(_ root: URL) async throws {
        let drafts = RecordingDrafts(in: root)
        let folder = try drafts.begin()
        let working = folder.appendingPathComponent("screen.mp4")
        let userFile = folder.appendingPathComponent("保留.txt")
        try Data([1, 2, 3]).write(to: working, options: .withoutOverwriting)
        try Data([4, 5, 6]).write(to: userFile, options: .withoutOverwriting)
        let fm = FileManager.default
        let isolated = RecordingDrafts(in: root)
        let expectedFolder = try isolated.prepare().appendingPathComponent(
            folder.lastPathComponent, isDirectory: true)
        try expect(folder == expectedFolder && fm.fileExists(atPath: working.path), "重新打开恢复目录可找到保留的录制片段")
        drafts.discardCompleted(folder)
        let success = try drafts.begin()
        drafts.discardCompleted(success)
        try expect(
            !fm.fileExists(atPath: working.path) && fm.fileExists(atPath: userFile.path)
                && !fm.fileExists(atPath: success.path), "录制成功只清理本次工作文件，不移除额外放入的文件")
        try expect(
            RecordingDrafts.remaining(seconds: 15, bytes: 1024, available: 7168) == 105
                && RecordingDrafts.remaining(seconds: 9, bytes: 1024, available: 7168) == nil
                && RecordingDrafts.remaining(seconds: 10, bytes: 0, available: 4096) == nil,
            "磁盘时长估算使用平均写入速度，样本不足时不报警")
        let source = root.appendingPathComponent("levels.wav")
        // Constant channel values are test data, never sent to a playback device.
        do {
            let file = try AVAudioFile(
                forWriting: source, settings: MediaTool.pcm(), commonFormat: .pcmFormatInt16,
                interleaved: true)
            let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 48000)!
            input.frameLength = 48000
            let samples = input.int16ChannelData![0]
            for i in 0..<48000 {
                samples[i * 2] = 24000
                samples[i * 2 + 1] = -8000
            }
            try file.write(from: input)
        }
        for (name, mono, gain) in [
            ("mono.wav", true, 50), ("loud.aiff", false, 200), ("mono.m4a", true, 100),
        ] {
            let target = root.appendingPathComponent(name)
            try await MediaTool.exportPCM([source], to: target, mono: mono, volume: gain)
            let result = try AVAudioFile(forReading: target, commonFormat: .pcmFormatInt16, interleaved: true)
            let buffer = AVAudioPCMBuffer(pcmFormat: result.processingFormat, frameCapacity: 512)!
            try result.read(into: buffer)
            let data = buffer.int16ChannelData![0]
            if name == "mono.wav" {
                try expect(
                    result.fileFormat.channelCount == 1 && abs(Int(data[32]) - 4000) <= 2,
                    "单声道 WAV 取左右均值后按 50% 音量写入")
            } else if name == "loud.aiff" {
                try expect(
                    result.fileFormat.channelCount == 2 && data[32] == 32767
                        && abs(Int(data[33]) + 16000) <= 2, "双声道 AIFF 放大到 200% 时限制溢出并保留负采样")
            } else {
                try expect(
                    result.fileFormat.channelCount == 1 && result.length >= 47000 && buffer.frameLength > 0,
                    "M4A 可从 PCM 混合输出单声道 AAC")
            }
        }
    }
}
