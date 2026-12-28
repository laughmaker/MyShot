import AppKit
import AVFoundation
import Translation

extension SelfCheck {
    // Exercise the same routing used by buttons and shortcuts. The pasteboard, selection defaults,
    // output files and both libraries are private to this run and contain only generated data.
    static func outputChecks(_ photo: CGImage, _ qr: CGImage, _ screen: NSScreen, _ root: URL) async throws {
        let original = prefs
        let before = engine.previous
        let fm = FileManager.default
        let folder = root.appendingPathComponent("Exports", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        guard let board = engine.privateBoard, board.name != .general,
              prefs.folder.deletingLastPathComponent() == root,
              engine.selectionStore !== UserDefaults.standard else { throw ShotError("测试目录未隔离") }
        defer {
            engine.preferences = original
            engine.previous = before
            engine.textPanel?.attempt?.cancel()
            engine.textPanel = nil
            engine.closeOverlays()
        }
        engine.preferences.raw = ["saveDir": folder.path, "scale": "标清", "copyScale": "高清",
                                  "copyContent": "文件和图像", "format": "PNG", "history": true,
                                  "action": "保存至本地和剪贴板", "quickAction": "保存至剪贴板"]
        func image(_ data: Data?) -> CGImage? {
            guard let data, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            return CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        func clipboardURL() -> URL? { board.string(forType: .fileURL).flatMap(URL.init(string:)) }
        func fileCount() throws -> Int { try fm.contentsOfDirectory(atPath: folder.path).count }
        guard let tone = Engine.captureSound else { throw ShotError("截图成功提示音无法加载") }
        try expect((0.20...0.30).contains(tone.duration) && tone.numberOfLoops == 0,
                   "内置成功提示音可解码、短于 300 毫秒且不循环")
        var sounds = 0
        let play = engine.playCaptureSound
        engine.playCaptureSound = { sounds += 1 }
        defer { engine.playCaptureSound = play }
        engine.preferences.raw["sound"] = true
        try expect(engine.deliver(photo, action: "direct", pixelScale: 2), "直接截图动作完成")
        try expect(sounds == 1, "一次截图同时保存、复制和写入历史只确认一次")
        engine.preferences.raw["sound"] = false
        guard let file = clipboardURL(), file.deletingLastPathComponent() == folder else { throw ShotError("文件路径未写入专用剪贴板") }
        let saved = try Data(contentsOf: file)
        let history = try engine.entries("history")
        try expect(image(saved)?.width == 480 && image(board.data(forType: .png))?.width == 960
                   && image(board.data(forType: .tiff))?.width == 960 && history.count == 1
                   && image(try? Data(contentsOf: history[0]))?.width == 480,
                   "同次截图写入标清文件、标清历史副本与高清 PNG、TIFF 和文件链接")
        engine.preferences.raw["copyContent"] = "仅文件"
        engine.preferences.raw["format"] = "JPG"
        engine.preferences.raw["history"] = false
        engine.deliver(photo, action: "copy", pixelScale: 2)
        try expect(clipboardURL()?.pathExtension == "jpg" && board.data(forType: .png) == nil
                   && board.data(forType: .tiff) == nil && (try? fileCount()) == 2, "仅文件复制不附带图像数据")
        try expect(sounds == 1, "关闭截图音效后仍写入文件和剪贴板，保持安静")
        engine.preferences.raw["sound"] = true
        engine.preferences.raw["copyContent"] = "仅图像"
        let area = Overlay(screen: screen, source: photo, mode: "quick", windows: [])
        area.frameOfImage = CGRect(x: 0, y: 0, width: 480, height: 280)
        let rect = CGRect(x: 10, y: 155, width: 168, height: 84)
        area.select(rect)
        engine.overlays = [area]
        area.afterSelection()
        try expect(engine.overlays.isEmpty && engine.loadSelection(recording: false)?.1 == rect
                   && image(board.data(forType: .png))?.dimensions == CGSize(width: 336, height: 168)
                   && clipboardURL() == nil && (try? fileCount()) == 2, "快速截图自动结束、记忆区域，仅复制裁切图")
        try expect(sounds == 2, "快速截图成功后只播放一次提示音")
        func press(_ index: Int) {
            let view = Overlay(screen: screen, source: photo, mode: "area", windows: [])
            view.frameOfImage = area.frameOfImage
            view.select(rect)
            engine.overlays = [view]
            view.use(index)
        }
        board.clearContents()
        press(26)
        try expect(sounds == 2 && engine.overlays.isEmpty && board.data(forType: .png) == nil,
                   "点击取消不播放成功提示音")
        press(28)
        try expect(sounds == 3 && engine.overlays.isEmpty && board.data(forType: .png) != nil,
                   "点击完成写入剪贴板并触发一次成功提示音")
        engine.preferences.raw["saveDir"] = file.path // A regular file cannot be a destination folder.
        let failed = engine.deliver(photo, action: "save")
        engine.preferences.raw["saveDir"] = folder.path
        try expect(!failed && sounds == 3, "保存失败不播放成功提示音")
        let library = engine.preferences.folder
        engine.preferences.folder = file
        engine.preferences.raw["history"] = true
        let partial = engine.deliver(photo, action: "copy")
        engine.preferences.folder = library
        engine.preferences.raw["history"] = false
        try expect(partial && sounds == 3, "历史副本写入失败时保留复制结果，不播放成功提示音")
        engine.preferences.raw["width"] = 186
        engine.preferences.raw["height"] = 112
        let preset = Overlay(screen: screen, source: photo, mode: "preset", windows: [])
        try expect(preset.selection.size == CGSize(width: 186, height: 112) && preset.bounds.contains(preset.selection),
                   "预设区域按设置的点数显示并约束到屏幕内")
        engine.preferences.raw["copySave"] = true
        engine.preferences.raw["format"] = "TIFF"
        engine.deliver(photo, action: "copy", pixelScale: 2)
        try expect((try? fileCount()) == 3 && clipboardURL() == nil && image(board.data(forType: .png))?.width == 960,
                   "复制时额外保存，不改变剪贴板类型和分辨率")
        board.clearContents()
        engine.preferences.raw["saveCopy"] = true
        engine.preferences.raw["format"] = "HEIC"
        engine.preferences.raw["copyScale"] = "标清"
        engine.deliver(photo, action: "save", pixelScale: 2)
        let exports = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        let readBack = try exports.map { image(try Data(contentsOf: $0))?.width }
        try expect(Set(exports.map(\.pathExtension)) == ["png", "jpg", "heic", "tiff"] && readBack.allSatisfy { $0 == 480 }
                   && image(board.data(forType: .png))?.width == 480 && (try? engine.entries("history")) == history,
                   "四种保存格式实际落盘可解码，保存附带标清复制，关闭历史后不再归档")
        try expect(sounds == 5, "复制时保存和保存时复制各确认一次")
        engine.preferences.raw["sound"] = false
        engine.preferences.raw["customColor"] = "_R/_G/_B {hex}"
        let color = Overlay(screen: screen, source: photo, mode: "color", windows: [])
        color.frameOfImage = area.frameOfImage
        color.cursorPoint = CGPoint(x: 26, y: 203)
        for (key, code, value) in [("h", 4, "#087AFE"), ("r", 15, "8, 122, 254"), ("z", 6, "8/122/254 #087AFE")] {
            color.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: UInt16(code))!)
            try expect(board.string(forType: .string) == value, "取色键 \(key.uppercased()) 输出 \(value)")
        }
        for profile in ["原生", "普通 RGB", "sRGB", "Display P3", "Adobe RGB"] {
            engine.preferences.raw["profile"] = profile
            let sample = color.sample(color.cursorPoint)
            try expect(sample.hex.count == 7 && sample.hex != "#000000" && sample.custom.contains(sample.hex),
                       "\(profile) 转换并生成 HEX 与自定义格式")
        }
        engine.preferences.raw["profile"] = "sRGB"
        try galleryChecks(photo, history[0], board)
        engine.preferences.raw["ocrDirect"] = true
        engine.preferences.raw["language"] = "英语"
        engine.preferences.raw["qr"] = true
        engine.recognize(photo, mode: "ocr")
        guard let panel = engine.textPanel else { throw ShotError("未建立文字面板") }
        await panel.attempt?.value
        let first = board.string(forType: .string) ?? ""
        try expect(!panel.panel.isVisible && first.contains("365") && first == panel.original, "本机 OCR 直接复制文字且不弹窗")
        engine.preferences.raw["continuous"] = true
        engine.recognize(qr, mode: "ocr")
        await panel.attempt?.value
        try expect(board.string(forType: .string) == first + "\nNSH365" && panel.source.hasSuffix("NSH365"),
                   "连续识别优先读取二维码并保留前一张文字")
        _ = panel.begin(direct: true, translating: true)
        try expect(panel.translationMode && panel.source.isEmpty && panel.editor.string.isEmpty && panel.lines.isEmpty,
                   "截图翻译开始时清空连续识别原文与分段缓存")
        panel.display("PREVIOUS", append: false)
        panel.showTranslation("上一轮译文")
        engine.recognize(qr, mode: "ocr")
        await panel.attempt?.value
        try expect(board.string(forType: .string) == "NSH365" && panel.source == "NSH365" && panel.lines.count == 1
                   && !panel.translationMode && panel.translation.isEmpty && panel.original == panel.editor.string,
                   "翻译后直接拷贝二维码，剪贴板和面板均不混入上一轮原文或译文")
        engine.recognize(photo, mode: "ocr")
        await panel.attempt?.value
        try expect(board.string(forType: .string) == "NSH365\n" + first && panel.source == panel.original,
                   "翻译后恢复连续识别，第二次 OCR 只拼接本轮两张图")
        _ = panel.begin(direct: true, translating: true)
        panel.cancelRecognition()
        engine.recognize(qr, mode: "ocr")
        await panel.attempt?.value
        try expect(board.string(forType: .string) == "NSH365", "取消截图翻译后也不会复用更早的 OCR 段落")
        engine.preferences.raw["continuous"] = false
        try await stitchedRecognitionChecks(photo, screen, panel, board)
        try webTranslationChecks()
        engine.recognize(photo, mode: "ocr")
        let cancelled = panel.attempt
        panel.cancelRecognition()
        copyText("保持原文")
        await cancelled?.value
        try expect(board.string(forType: .string) == "保持原文" && panel.status.stringValue == "已取消识别",
                   "取消识别后迟到的结果不覆盖剪贴板和状态")
        engine.recognize(photo, mode: "ocr")
        let obsolete = panel.attempt
        panel.editor.string = "手动修改 123"
        panel.textDidChange(Notification(name: NSText.didChangeNotification, object: panel.editor))
        await obsolete?.value
        try expect(panel.editor.string == "手动修改 123" && board.string(forType: .string) == "保持原文",
                   "识别中手动改字后，旧识别结果不会覆盖输入或剪贴板")
        panel.display("Hello world.", append: false)
        panel.showTranslation("你好，世界。")
        panel.perform(1)
        let source = panel.editor.string
        panel.perform(1)
        panel.perform(5)
        try expect(source == "Hello world." && board.string(forType: .string) == "你好，世界。", "原译文往返切换并复制当前文本")
        if #available(macOS 26.0, *) {
            let status = await LanguageAvailability().status(from: Locale.Language(identifier: "en-US"), to: Locale.Language(identifier: "zh-Hans"))
            if status == .installed {
                engine.preferences.raw["sourceLanguage"] = "英语"
                engine.preferences.raw["translateAction"] = "拷贝译文"
                panel.targetMenu.selectItem(withTitle: "简体中文")
                await panel.translate(source)
                try expect(!panel.translation.isEmpty && panel.translation != source && panel.translation == board.string(forType: .string)
                           && panel.status.stringValue.contains("Apple"), "使用本机语言包完成英译中并自动拷贝")
            } else {
                do {
                    _ = try await LocalTranslator.translate([source], from: "en-US", to: "zh-Hans")
                    throw ShotError("语言包状态不一致")
                } catch let problem as ShotError {
                    try expect(problem.explanation.contains("语言包") || problem.explanation.contains("暂不支持"),
                               "英译中语言包未就绪时提示原因，不请求联网下载")
                }
            }
        }
    }

    static func stitchedRecognitionChecks(_ photo: CGImage, _ screen: NSScreen, _ panel: TextPanel,
                                          _ board: NSPasteboard) async throws {
        let original = prefs
        defer { engine.preferences = original }
        engine.preferences.raw["qr"] = false
        for provider in [Service.baidu, .tencent] {
            try expect(Engine.cloudRecognizer(provider.rawValue, image: photo, stitched: false) == provider
                       && Engine.cloudRecognizer(provider.rawValue, image: photo, stitched: true) == nil,
                       "\(provider.rawValue)可供普通图选择，同尺寸拼接图不进入云识别")
        }
        // The cloud entry fails immediately on this private pasteboard. A result must come from Vision.
        engine.preferences.raw["recognizer"] = Service.baidu.rawValue
        let shot = LongShot(screen: screen, rect: CGRect(x: 10, y: 10, width: 480, height: 280), horizontal: false)
        try shot.ingest(photo)
        copyText("等待拼接结果")
        let before = panel.request
        shot.finish("ocr")
        await panel.attempt?.value
        try expect(panel.request > before && panel.original.contains("365") && board.string(forType: .string) == panel.original,
                   "960 × 560 短长图从滚动面板直接 OCR，选中百度仍由本机 Vision 读回 365")
        engine.preferences.raw["recognizer"] = Service.tencent.rawValue
        let edit = Overlay(screen: screen, source: photo, mode: "stitched", windows: [])
        let reopened = try EditProject.open(EditProject(edit).data(), on: screen)
        copyText("等待项目结果")
        let previous = panel.request
        reopened.finish("ocr")
        await panel.attempt?.value
        try expect(reopened.stitched && panel.request > previous && panel.original.contains("365")
                   && board.string(forType: .string) == panel.original,
                   "拼接图保存项目后重开，从编辑器 OCR 仍在本机识别")
    }

    static func webTranslationChecks() throws {
        let codes = ["zh-Hans", "zh-Hant", "ja-JP", "ko-KR", "en-US", "fr-FR", "de-DE", "es-ES"]
        let expected: [WebTranslation: [String]] = [
            .google: ["zh-CN", "zh-TW", "ja", "ko", "en", "fr", "de", "es"],
            .baidu: ["zh", "cht", "jp", "kor", "en", "fra", "de", "spa"],
            .deepL: ["zh-Hans", "zh-Hant", "ja", "ko", "en", "fr", "de", "es"],
        ]
        let text = "示例 + &/#%?=\n二行目 ✨"
        for web in WebTranslation.allCases {
            guard let values = expected[web] else { throw ShotError("缺少网页语言对照表") }
            for from in 0...codes.count {
                let source = from < codes.count ? codes[from] : nil
                let original = source == nil ? "auto" : (web == .deepL && from < 2 ? "zh" : values[from])
                for to in codes.indices {
                    let url = try web.url(text: text, source: source, target: codes[to])
                    guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), parts.scheme == "https",
                          !url.absoluteString.contains("+") else { throw ShotError("网页参数编码有误") }
                    if web == .google {
                        let query = parts.queryItems ?? []
                        guard parts.host == "translate.google.com", query.count == 4,
                              query.first(where: { $0.name == "sl" })?.value == original,
                              query.first(where: { $0.name == "tl" })?.value == values[to],
                              query.first(where: { $0.name == "text" })?.value == text else { throw ShotError("Google 语言或原文不匹配") }
                    } else {
                        let path = parts.percentEncodedFragment?.components(separatedBy: "/") ?? []
                        guard parts.host == (web == .baidu ? "fanyi.baidu.com" : "www.deepl.com"),
                              path.count == 3, path[0] == original, path[1] == values[to],
                              path[2].removingPercentEncoding == text else { throw ShotError("\(web.rawValue)语言或原文不匹配") }
                    }
                }
            }
            try expect(true, "\(web.rawValue) 72 种语言参数组合，含自动原文、日语转繁体和特殊字符往返")
        }
        let invalid = try? WebTranslation.baidu.url(text: text, source: "unknown", target: "ja-JP")
        try expect(invalid == nil && Set(languageCodes.values) == Set(codes), "网页覆盖全部八种语言，拒绝未知原文代码")
    }

    // Only drive the transport controls. There is no capture session or input device in this test.
    static func audioControlChecks(_ panel: AudioWindow) throws {
        let recorder = engine.recorder
        guard !recorder.active, recorder.audioWindow == nil, recorder.folder == nil,
              recorder.microphone == nil, recorder.writer == nil else { throw ShotError("录音测试未隔离") }
        let kind = recorder.kind
        recorder.kind = "audio"
        recorder.audioWindow = panel
        defer {
            recorder.reset()
            recorder.accumulated = 0
            recorder.kind = kind
            recorder.audioWindow = nil
        }
        panel.device.selectItem(at: 0)
        panel.system.state = .off
        panel.update(.idle)
        panel.perform(1)
        try expect(!recorder.active && recorder.folder == nil, "两个音源均关闭时不会发起录音和授权请求")
        recorder.phase = .preparing
        let locked = !panel.device.isEnabled && !panel.system.isEnabled
        let token = recorder.serial
        panel.perform(2)
        try expect(locked && !recorder.active && recorder.serial != token && panel.device.isEnabled && panel.system.isEnabled,
                   "准备中停止录音使旧任务失效，音源恢复可选")
        recorder.started = CACurrentMediaTime() - 62.1
        recorder.phase = .live
        panel.perform(0)
        let paused = recorder.elapsed
        let frozen = panel.timer.stringValue == "00:01:02" && recorder.phase == .paused && !panel.device.isEnabled
        recorder.started -= 30
        recorder.tick()
        let stayed = recorder.elapsed == paused && panel.timer.stringValue == "00:01:02"
        panel.perform(0)
        try expect(frozen && stayed && recorder.phase == .live && abs(recorder.elapsed - paused) < 0.25,
                   "用录音面板暂停和继续，计时排除暂停区间")
        recorder.phase = .finishing
        let finishing = panel.timer.stringValue == "正在导出…" && !panel.device.isEnabled && !panel.system.isEnabled
        recorder.reset()
        try expect(finishing && panel.timer.stringValue == "00:00:00" && panel.device.isEnabled,
                   "导出期间锁定音源，复位后计时器清零并恢复选择")
    }

    static func captureActionChecks(_ photo: CGImage, _ screen: NSScreen) throws {
        let original = prefs, previous = engine.previous
        defer {
            engine.closeOverlays()
            engine.preferences = original
            engine.previous = previous
        }
        guard let board = engine.privateBoard else { throw ShotError("未隔离剪贴板") }
        engine.preferences.raw = ["action": "保存至剪贴板", "quickAction": "保存至剪贴板"]
        let box = CGRect(x: 0, y: 0, width: 480, height: 280)
        let crop = CGRect(x: 20, y: 44, width: 120, height: 98)
        func capture(_ mode: String) -> Overlay {
            let view = Overlay(screen: screen, source: photo, mode: mode, windows: [])
            view.frame = box
            view.frameOfImage = box
            engine.overlays = [view]
            return view
        }
        func dimensions() -> CGSize? {
            guard let data = board.data(forType: .png) else { return nil }
            return NSBitmapImageRep(data: data)?.cgImage?.dimensions
        }
        engine.previous = (screen.displayID, crop)
        for mode in ["full", "delay", "last", "shell"] {
            board.clearContents()
            let view = capture(mode)
            let device = DeviceFrame.all[0]
            engine.routeCapture(view, shell: device.name)
            let expected = mode == "shell" ? device.compose(photo)?.dimensions
                : mode == "last" ? CGSize(width: 240, height: 196) : photo.dimensions
            try expect(expected != nil && dimensions() == expected && engine.overlays.isEmpty && engine.previous?.1 == crop,
                       "\(mode) 采集后按指定动作输出正确尺寸，不覆盖上次选区")
        }
        copyText("不覆盖")
        for saved in [(screen.displayID &+ 1, crop), (screen.displayID, crop.offsetBy(dx: 433, dy: 0))] {
            engine.previous = saved
            engine.routeCapture(capture("last"))
            try expect(board.string(forType: .string) == "不覆盖" && engine.overlays.isEmpty,
                       saved.0 == screen.displayID ? "分辨率变化后拒绝残缺的上次选区" : "已移除显示器时不从另一屏截取同坐标")
        }
        let stale = capture("quick")
        stale.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, characters: "d", charactersIgnoringModifiers: "d", isARepeat: false, keyCode: 2)!)
        try expect(!stale.hasSelection && board.string(forType: .string) == "不覆盖" && engine.overlays.first === stale,
                   "快速截图按 D 遇到越界选区时不截残图，仍能重新框选")
        engine.closeOverlays()
        let view = capture("area")
        view.select(crop)
        view.windowLayer = photo.resized(CGSize(width: 480, height: 280))
        view.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 124)!)
        try expect(view.selection.minX == crop.minX + 1 && view.windowLayer == nil && view.image === photo,
                   "多窗口合成后微调选区，恢复对应屏幕底图")
        view.rightMouseDown(with: NSEvent.mouseEvent(with: .rightMouseDown, location: crop.origin,
            modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!)
        try expect(engine.overlays.isEmpty && board.string(forType: .string) == "不覆盖", "右键取消截图不写剪贴板")
        let layout = ImageLayoutDialog(ImageLayout(base: photo))
        copyImage(photo)
        layout.paste()
        try expect(layout.preview.layoutModel.items.count == 1 && layout.preview.selected == 0,
                   "深度编辑从专用剪贴板插图并选中新图")
    }

    static func galleryChecks(_ photo: CGImage, _ entry: URL, _ board: NSPasteboard) throws {
        let fm = FileManager.default
        let list = Gallery("history")
        list.showEntries([entry])
        guard let item = list.scroll.documentView?.subviews.compactMap({ $0 as? GalleryItem }).first,
              let command = item.menu?.items.first(where: { $0.tag == 5 }) else { throw ShotError("图库缺少拷贝文件命令") }
        list.galleryCommand(command)
        try expect(board.string(forType: .fileURL).flatMap(URL.init(string:)) == entry, "历史菜单拷贝文件指向实际归档")
        list.pick(entry, 2)
        try expect(board.data(forType: .png) != nil && board.string(forType: .fileURL) == nil, "历史复制图像不残留旧文件链接")
        engine.preferences.raw["history"] = true
        engine.preferences.raw["historyFormat"] = "HEIC"
        engine.preferences.raw["historyDays"] = "永久"
        try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -360_000)], ofItemAtPath: entry.path)
        try engine.archive(photo, in: "history")
        let preserved = try engine.entries("history")
        try expect(preserved.count == 2 && preserved.contains(entry) && preserved.first?.pathExtension == "heic", "永久保留历史与新增 HEIC 副本")
        engine.preferences.raw["historyDays"] = 1
        try engine.prune("history")
        try expect(!fm.fileExists(atPath: entry.path) && (try? engine.entries("history").count) == 1, "保留一天时只移除过期测试副本")
        let dir = try engine.libraryDirectory("history")
        let expired = dir.appendingPathComponent("shot-9999999999999-expired.png")
        try Data(repeating: 0, count: 1_048_600).write(to: expired, options: .withoutOverwriting)
        try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -360_000)], ofItemAtPath: expired.path)
        engine.preferences.raw["historyMB"] = 1
        try engine.prune("history")
        try expect(!fm.fileExists(atPath: expired.path) && (try? engine.entries("history").count) == 1,
                   "已过期文件不占用剩余历史容量，有效副本保留")
        let oversize = dir.appendingPathComponent("shot-9999999999998-oversize.png")
        try Data(repeating: 0, count: 1_048_600).write(to: oversize, options: .withoutOverwriting)
        engine.preferences.raw["history"] = false
        try engine.prune("history")
        try expect((try? engine.entries("history").count) == 2, "关闭历史并选择保留时，不执行容量淘汰")
        engine.preferences.raw["history"] = true
        try engine.prune("history")
        try expect((try? engine.entries("history")) == Array(preserved.prefix(1)), "单张超过总容量时不连带删除有效历史")
        let data = try photo.encoded("PNG")
        for i in 0..<24 {
            try data.write(to: dir.appendingPathComponent("shot-0000\(i).png"), options: .withoutOverwriting)
        }
        let entries = try engine.entries("history")
        list.showEntries(entries)
        let count = list.scroll.documentView?.subviews.compactMap { $0 as? GalleryItem }.count
        list.offset = 24
        list.showEntries(entries)
        let last = list.scroll.documentView?.subviews.compactMap { $0 as? GalleryItem }.count
        list.showEntries(Array(entries.prefix(24)))
        try expect(count == 24 && last == 1 && list.offset == 0, "历史 25 张按 24 + 1 分页，末页移空后回到有效页")
        engine.preferences.raw["pinCount"] = 3
        engine.preferences.raw["pinOpacity"] = 40
        let first = try engine.archive(photo, in: "library")
        let second = try engine.archive(photo, in: "library")
        let current = try engine.archive(photo, in: "library", stitched: true)
        let before = try engine.entries("library")
        let firstBytes = try Data(contentsOf: first), secondBytes = try Data(contentsOf: second)
        try expect(Set(before) == [first, second, current] && current.isStitchedArchive && !first.isStitchedArchive,
                   "图库限三张，建立三份独立记录并标记拼接图")
        let pin = PinPanel(image: photo, position: nil, stitched: true)
        pin.libraryFile = current
        defer { pin.close() }
        try expect(abs(pin.alphaValue - 0.4) < 0.01 && pin.level == .floating, "贴图初始透明度和置顶")
        pin.view.opacity.doubleValue = 0.55
        pin.view.adjustOpacity()
        pin.view.invoke(7)
        try expect(pin.alphaValue == 1 && pin.view.opacity.doubleValue == 1, "恢复不透明同步更新滑块")
        for (tag, scale) in [(15, 0.5), (16, 2.0), (6, 1.0)] {
            pin.view.invoke(tag)
            try expect(pin.zoom == scale && abs(pin.frame.width - pin.base.width * scale) <= 1, "贴图缩放 \(Int(scale * 100))%")
        }
        pin.view.invoke(14)
        pin.view.invoke(19)
        try expect(!pin.hasShadow && pin.level == .normal, "贴图取消阴影和置顶")
        func hex(_ image: CGImage, x: CGFloat, y: CGFloat) -> String {
            Sample(color: image.pixel(at: CGPoint(x: x, y: y), in: CGRect(x: 0, y: 0, width: 1, height: 1))).hex
        }
        pin.view.invoke(9)
        try expect(pin.bitmap.width == photo.height && pin.bitmap.height == photo.width && hex(pin.bitmap, x: 0.75, y: 0.75) == "#087AFE", "贴图右旋交换宽高并核对蓝色象限")
        pin.view.invoke(17)
        try expect(pin.bitmap.dimensions == photo.dimensions && hex(pin.bitmap, x: 0.25, y: 0.25) == "#FF3B30", "左旋还原原始红色象限")
        pin.view.invoke(8)
        try expect(hex(pin.bitmap, x: 0.75, y: 0.25) == "#FF3B30", "贴图水平翻转像素位置")
        pin.view.invoke(18)
        try expect(hex(pin.bitmap, x: 0.75, y: 0.75) == "#FF3B30", "贴图垂直翻转像素位置")
        func stored(_ url: URL) throws -> CGImage {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw ShotError("图库图片无法解码") }
            return image
        }
        let flipped = try stored(current)
        try expect(hex(flipped, x: 0.75, y: 0.75) == "#FF3B30" && (try? engine.entries("library")) == before,
                   "四次旋转翻转同步写回同一文件，核对图库像素和顺序")
        let updated = engine.deliver(photo, action: "updatePin", source: pin)
        let restored = try stored(current)
        try expect(updated && pin.bitmap === photo && hex(restored, x: 0.25, y: 0.25) == "#FF3B30" && pin.libraryFile == current,
                   "编辑覆盖原贴图，原 URL 解码结果和当前画面一致")
        engine.deliver(flipped, action: "updatePin", source: pin)
        let library = try engine.entries("library")
        try expect(library == before && (try? Data(contentsOf: first)) == firstBytes && (try? Data(contentsOf: second)) == secondBytes,
                   "图库上限为三，连续两次更新同一张后其他两张文件字节未变")
        let named = try Gallery.rename(current, to: "拼接示例")
        engine.deliver(photo, action: "updatePin", source: pin)
        let saved = try stored(named)
        try expect(pin.libraryFile == named && named.isStitchedArchive && !fm.fileExists(atPath: current.path)
                   && hex(saved, x: 0.25, y: 0.25) == "#FF3B30", "重命名后仍写入原记录，保留拼接标志和自定义名称")
        let fourth = try engine.archive(flipped, in: "library")
        let remaining = try engine.entries("library")
        try expect(Set(remaining) == [second, named, fourth] && !fm.fileExists(atPath: first.path),
                   "只有真正新增第四张贴图才按上限淘汰最早的图片")
        let evicted = PinPanel(image: photo, position: nil)
        defer { evicted.close() }
        evicted.libraryFile = first
        engine.deliver(flipped, action: "updatePin", source: evicted)
        try expect(evicted.bitmap === flipped && (try? engine.entries("library")) == remaining && !fm.fileExists(atPath: first.path),
                   "旧贴图仍可编辑，已淘汰的图库记录不会重新出现")
    }
}
