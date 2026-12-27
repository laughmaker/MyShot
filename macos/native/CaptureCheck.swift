import AppKit
import ScreenCaptureKit

extension SelfCheck {
    #if MYSHOT_HOST_TEST
    // Run the real overlay in the worker while the independent NSH host samples its own window.
    static func showHostFixture(_ channel: String) {
        guard let screen = NSScreen.main else { return }
        let frame = CGRect(x: screen.visibleFrame.midX - 310, y: screen.visibleFrame.midY - 166, width: 620, height: 332)
        let bounds = CGRect(origin: .zero, size: frame.size)
        guard let sample = raster(frame.size, paint: { fill(bounds, NSColor(code: "#315878")) }) else { return }
        let overlay = Overlay(screen: screen, source: sample, mode: "area", windows: [])
        overlay.frameOfImage = bounds
        engine.overlays = [overlay]
        overlay.present(active: true, in: frame)
        Task {
            try? await Task.sleep(for: .milliseconds(220))
            guard let panel = overlay.panel, panel.isVisible, panel.isKeyWindow,
                panel.firstResponder === overlay, panel.styleMask.contains(.nonactivatingPanel) else { return }
            panel.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: panel.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!)
            guard engine.overlays.isEmpty && !panel.isVisible else { return }
            DistributedNotificationCenter.default().postNotificationName(.init(channel), object: "area",
                userInfo: ["presented": true], deliverImmediately: true)
        }
    }
    #endif
    static func windowSelectionChecks(_ own: SCWindow, _ screen: NSScreen, _ blue: CGImage) async throws {
        let region = screen.localRect(own.frame)
        let picker = Overlay(screen: screen, source: blue, mode: "area", windows: [own])
        defer { picker.dismiss() }
        let center = CGPoint(x: region.midX, y: region.midY)
        try expect(picker.windowAt(center)?.windowID == own.windowID, "单击选窗命中真实自建窗口")
        for index in 1...5 {
            engine.selectWindows([own], using: picker, quick: false)
            await picker.windowCapture?.value
            guard let layer = picker.windowLayer else { throw ShotError("第 \(index) 次单击选窗未取得独立窗口图层") }
            let color = layer.pixel(at: center, in: picker.bounds).usingColorSpace(.sRGB) ?? .black
            guard picker.selectedWindow?.windowID == own.windowID, picker.selection == region,
                  color.blueComponent > 0.7, picker.toolbar != nil else {
                throw ShotError("第 \(index) 次选窗尺寸、颜色或工具栏错误")
            }
        }
        try expect(true, "通过实际选窗路径连续采集 5 次，每次校验窗口、颜色、尺寸与工具栏")
        picker.hideBars()
        engine.selectWindows([own], using: picker, quick: false)
        let pending = picker.windowCapture
        copyText("未确认")
        picker.finish("copy")
        picker.select(region.insetBy(dx: 12, dy: 8))
        await pending?.value
        try expect(pending?.isCancelled == true && picker.windowLayer == nil && picker.selectedWindow == nil
                   && picker.pendingWindowAction == nil && engine.privateBoard?.string(forType: .string) == "未确认"
                   && picker.toolbar == nil && picker.selection == region.insetBy(dx: 12, dy: 8),
                   "重新框选后旧的单窗请求取消，晚到的结果不会覆盖选区")
    }

    @available(macOS 14.4, *)
    static func multipleWindowChecks(_ own: SCWindow, _ screen: NSScreen, _ blue: CGImage) async throws {
        let original = prefs
        let before = engine.previous
        let a = screen.localRect(own.frame)
        let target = CGRect(x: screen.frame.minX + a.maxX + 16, y: screen.frame.minY + a.midY - 45,
                            width: 104, height: 90)
        let second = NSPanel(contentRect: target, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        second.hasShadow = false
        second.hidesOnDeactivate = false
        second.ignoresMouseEvents = true
        second.backgroundColor = .red
        second.orderFrontRegardless()
        defer {
            second.orderOut(nil)
            engine.closeOverlays()
            engine.preferences = original
            engine.previous = before
        }
        try await Task.sleep(for: .milliseconds(110))
        let visible = try await SCShareableContent.currentProcess
        guard let other = visible.windows.first(where: {
            Int($0.windowID) == second.windowNumber && $0.owningApplication?.processID == getpid()
        }), let board = engine.privateBoard else { throw ShotError("找不到自建红色对照窗口或隔离剪贴板") }
        let b = screen.localRect(other.frame)
        let picker = Overlay(screen: screen, source: blue, mode: "area", windows: [own, other])
        engine.overlays = [picker]
        for r in [a, b, b, b] {
            let p = CGPoint(x: r.midX, y: r.midY)
            func mouse(_ type: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: p, modifierFlags: .shift, timestamp: 0,
                    windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            }
            picker.mouseDown(with: mouse(.leftMouseDown))
            picker.mouseUp(with: mouse(.leftMouseUp))
        }
        try expect(engine.selectedWindows.map(\.windowID) == [own.windowID, other.windowID] && !picker.hasSelection,
                   "按住 Shift 选择两个自建窗口，取消并再次选中第二个窗口")
        picker.flagsChanged(with: NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: [], timestamp: 1,
            windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 56)!)
        await picker.windowCapture?.value
        guard let image = picker.render() else { throw ShotError("多窗口采集未能合成") }
        let union = a.union(b)
        func color(_ x: CGFloat) -> NSColor {
            image.pixel(at: CGPoint(x: x, y: a.midY), in: union).usingColorSpace(.sRGB) ?? .black
        }
        let gap = Int(((a.maxX + b.minX) / 2 - union.minX) * screen.backingScaleFactor)
        let gapAlpha = NSBitmapImageRep(cgImage: image).colorAt(x: gap, y: image.height / 2)?.alphaComponent
        try expect(picker.selection == union && picker.selectedWindow == nil && engine.selectedWindows.isEmpty
            && color(a.midX).blueComponent > 0.7 && color(b.midX).redComponent > 0.7 && gapAlpha == 0,
            "松开 Shift 合成蓝、红两窗，窗口间隙透明且两侧像素正确")
        engine.closeOverlays()
        engine.preferences.raw = ["action": "保存至剪贴板"]
        let single = Overlay(screen: screen, source: blue, mode: "under", windows: [other])
        engine.overlays = [single]
        board.clearContents()
        engine.selectWindows([other], using: single, quick: true)
        await single.windowCapture?.value
        guard let data = board.data(forType: .png), let result = NSBitmapImageRep(data: data)?.cgImage else {
            throw ShotError("独立选窗直接输出缺少图像")
        }
        let pixel = result.pixel(at: CGPoint(x: b.midX, y: b.midY), in: b).usingColorSpace(.sRGB) ?? .black
        try expect(engine.overlays.isEmpty && result.width == Int(b.width * screen.backingScaleFactor)
            && result.height == Int(b.height * screen.backingScaleFactor) && pixel.redComponent > 0.7,
            "光标下窗口的独立采集路径直接复制红色窗口，不保留浮层")
        // The background and the window have opposite colors. Hitting Return immediately
        // after picking the window must never export the desktop before the window is ready.
        let fast = Overlay(screen: screen, source: blue, mode: "area", windows: [other])
        engine.overlays = [fast]
        board.clearContents()
        engine.selectWindows([other], using: fast, quick: false)
        let pending = fast.windowCapture
        fast.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!)
        await pending?.value
        let actual = board.data(forType: .png).flatMap { NSBitmapImageRep(data: $0)?.cgImage }
        let swatch = actual?.pixel(at: CGPoint(x: b.midX, y: b.midY), in: b).usingColorSpace(.sRGB) ?? .black
        try expect(engine.overlays.isEmpty && actual?.dimensions == result.dimensions && swatch.redComponent > 0.7,
                   "单击独立窗口后立即回车，等目标图层到达再复制，不误导出背后的画面")
        let options = Overlay(screen: screen, source: blue, mode: "area", windows: [other])
        engine.overlays = [options]
        engine.selectWindows([other], using: options, quick: false)
        let reading = options.windowCapture
        options.use(16)
        let waiting = options.mode == "area" && options.contentImage() == nil && options.gifReturn == nil
        await reading?.value
        let ready = options.mode == "gif" && options.gifReturn?.window?.windowID == other.windowID
        options.backFromGIF()
        let returned = options.render()?.pixel(at: CGPoint(x: b.midX, y: b.midY), in: b).usingColorSpace(.sRGB)
        try expect(waiting && ready && (returned?.redComponent ?? 0) > 0.7 && options.selectedWindow?.windowID == other.windowID,
                   "选窗后立即进入 GIF 选项，返回标注仍保留所选窗口和正确画面")
        engine.closeOverlays()
    }

    static func pinWindowChecks(_ photo: CGImage, _ root: URL) throws {
        guard let board = engine.privateBoard, engine.pinWindows.isEmpty,
              prefs.folder.deletingLastPathComponent() == root else { throw ShotError("贴图测试未隔离") }
        let original = prefs
        defer {
            engine.pinWindows.forEach { $0.close() }
            engine.preferences = original
        }
        engine.preferences.raw["pinCount"] = 10
        engine.preferences.raw["pinCapture"] = "保存至剪贴板"
        engine.deliver(photo, action: "pin", stitched: true)
        engine.pastePin()
        guard let pin = engine.pinWindows.first else { throw ShotError("截图转贴图未打开窗口") }
        try expect(engine.pinWindows.count == 2 && engine.pinWindows.allSatisfy { $0.bitmap.dimensions == photo.dimensions && $0.isVisible },
                   "截图转贴图并复制、从图像剪贴板再次贴图")
        guard let archive = pin.libraryFile else { throw ShotError("贴图未关联图库文件") }
        let before = try engine.entries("library")
        let library = Gallery("library")
        library.pick(archive, 0)
        guard let again = engine.pinWindows.last else { throw ShotError("重开图库贴图失败") }
        try expect(engine.pinWindows.count == 3 && engine.pinWindows.allSatisfy(\.stitched) && again.libraryFile == archive
                   && (try? engine.entries("library")) == before,
                   "长图经剪贴板贴图和图库重开保留拼接来源，重开不增加图库副本")
        again.view.invoke(9)
        let rotated = NSImage(contentsOf: archive)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        try expect(rotated?.width == photo.height && rotated?.height == photo.width && (try? engine.entries("library")) == before,
                   "从图库重开的贴图旋转后原文件可读，图库其他条目仍在")
        again.close()
        let file = root.appendingPathComponent("pin-sample.png")
        try photo.encoded("PNG").write(to: file, options: .withoutOverwriting)
        board.clearContents()
        board.writeObjects([file as NSURL])
        engine.pastePin()
        try expect(engine.pinWindows.count == 3 && engine.pinWindows.last?.bitmap.dimensions == photo.dimensions,
                   "从剪贴板文件 URL 创建贴图")
        copyText("MyShot 贴图 365")
        engine.pastePin()
        let text = NSAttributedString(string: "Rich text 365", attributes: [.font: NSFont.boldSystemFont(ofSize: 18)])
        let rtf = try text.data(from: NSRange(location: 0, length: text.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        board.clearContents()
        board.setString(text.string, forType: .string)
        board.setData(rtf, forType: .rtf)
        engine.pastePin()
        try expect(engine.pinWindows.count == 5 && engine.pinWindows.suffix(2).allSatisfy { $0.isVisible && $0.bitmap.height >= 104 },
                   "从纯文本和富文本创建便签贴图")
        let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .option, timestamp: 0,
            windowNumber: pin.windowNumber, context: nil, characters: "h", charactersIgnoringModifiers: "h", isARepeat: false, keyCode: 4)!
        pin.view.keyDown(with: key)
        try expect(engine.pinWindows.allSatisfy { !$0.isVisible && $0.hasShadow }, "⌥H 隐藏全部贴图，不误切换阴影")
        engine.handle("{\"cmd\":\"hide\"}")
        try expect(engine.pinWindows.allSatisfy { $0.isVisible }, "菜单命令重新显示全部贴图")
        let double = NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: pin.windowNumber, context: nil, eventNumber: 1, clickCount: 2, pressure: 1)!
        engine.preferences.raw["pinDouble"] = false
        pin.resize(0.5)
        pin.view.mouseDown(with: double)
        try expect(pin.isVisible && pin.zoom == 1, "关闭双击退出时双击仅还原贴图尺寸")
        engine.preferences.raw["pinDouble"] = true
        pin.view.mouseDown(with: double)
        try expect(!pin.isVisible && engine.pinWindows.count == 4, "双击仅关闭当前贴图")
        engine.pinWindows.first?.view.invoke(11)
        try expect(engine.pinWindows.isEmpty, "关闭全部贴图清理窗口列表")
    }

    // Exercise real panel ordering, AppKit event dispatch and WindowServer composition, using
    // only synthetic content and this process's window IDs. No global events or desktop filter.
    @available(macOS 14.4, *)
    static func capturePanelChecks(_ fixture: NSPanel, _ screen: NSScreen, _ blue: CGImage, _ root: URL) async throws {
        let old = engine.preferences
        defer {
            engine.closeOverlays()
            engine.preferences = old
        }
        engine.preferences.raw["tool_7"] = "8"
        let sourceNumber = fixture.windowNumber
        let box = CGRect(x: 0, y: 0, width: 688, height: 414)
        let target = CGRect(x: fixture.frame.midX - box.midX, y: fixture.frame.midY - box.midY,
                            width: box.width, height: box.height).bounded(screen.visibleFrame)
        let selection = CGRect(x: 40, y: 106, width: 604, height: 250)
        let scale = screen.backingScaleFactor
        guard let background = blue.resized(CGSize(width: box.width * scale, height: box.height * scale))
        else { throw ShotError("无法生成与测试窗口同分辨率的底图") }
        let foreground = NSWorkspace.shared.frontmostApplication?.processIdentifier
        var unchanged: Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == foreground }
        // AppKit marks a nonactivating key panel locally active while typing. The system's
        // frontmost application is the signal for a real foreground application switch.
        for pass in 1...3 {
            let view = Overlay(screen: screen, source: background, mode: "area", windows: [])
            view.frameOfImage = box
            view.select(selection)
            engine.overlays = [view]
            view.present(active: true, in: target)
            guard let panel = view.panel else { throw ShotError("截图浮层没有出现") }
            defer { engine.closeOverlays() }
            let id = panel.windowNumber
            guard panel.isVisible, panel.styleMask.contains(.nonactivatingPanel),
                  panel.animationBehavior == .none, !panel.canBecomeMain,
                  !panel.isOpaque, panel.backgroundColor.alphaComponent == 0,
                  view.toolbar != nil, view.hud?.size.isHidden == false else {
                throw ShotError("第 \(pass) 轮截图浮层首次显示的背景或布局异常")
            }
            func sample() async throws -> CGImage {
                let available = try await SCShareableContent.currentProcess
                guard let window = available.windows.first(where: {
                    $0.owningApplication?.processID == getpid() && Int($0.windowID) == id
                }) else { throw ShotError("找不到本进程截图浮层") }
                let config = SCStreamConfiguration()
                config.width = Int(box.width * screen.backingScaleFactor)
                config.height = Int(box.height * screen.backingScaleFactor)
                config.showsCursor = false
                config.ignoreShadowsSingleWindow = true
                return try await SCScreenshotManager.captureImage(
                    contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: config)
            }
            // Only the observer waits for the new WindowServer surface. A window can be listed
            // before it has a readable surface. Never throw away a frame once pixels are returned.
            CATransaction.flush()
            try await Task.sleep(for: .milliseconds(40))
            let opening: CGImage
            do {
                opening = try await sample()
            } catch let error as NSError where error.domain == SCStreamErrorDomain && error.code == -3802 {
                print("第 \(pass) 轮窗口已列出但还不能采集，等候下一帧再读一次")
                try await Task.sleep(for: .milliseconds(40))
                opening = try await sample()
            }
            let pixel = opening.pixel(at: CGPoint(x: 300, y: 232), in: box).usingColorSpace(.sRGB) ?? .black
            if pass == 1 { try opening.encoded("PNG").write(to: root.appendingPathComponent("live-opening.png")) }
            let alpha = NSBitmapImageRep(cgImage: opening).colorAt(x: opening.width / 2, y: opening.height / 2)?.alphaComponent ?? 0
            try expect(pixel.blueComponent > 0.7 && pixel.redComponent < 0.25 && alpha > 0.95
                       && fixture.isVisible && fixture.windowNumber == sourceNumber && unchanged,
                       "第 \(pass) 轮截图首个可采集帧含目标像素，源窗口持续可见，辅助进程未切到前台")
            try expect(panel.isKeyWindow && panel.firstResponder === view,
                       "第 \(pass) 轮非激活浮层可接收按键")
            func key(_ code: UInt16, _ text: String) {
                panel.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: id, context: nil,
                    characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!)
            }
            func mouse(_ type: NSEvent.EventType, _ whereAt: CGPoint) {
                panel.sendEvent(NSEvent.mouseEvent(with: type, location: whereAt, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: id, context: nil,
                    eventNumber: 1, clickCount: 1, pressure: 1)!)
            }
            let p = CGPoint(x: 112, y: 205), q = CGPoint(x: 371, y: 259)
            key(28, "8")
            mouse(.leftMouseDown, p)
            mouse(.leftMouseUp, p)
            guard let field = view.textEditor else { throw ShotError("实窗按 8 点按后没有输入框") }
            field.insertText("步骤", replacementRange: NSRange(location: 0, length: 0))
            mouse(.leftMouseDown, p)
            mouse(.leftMouseDragged, q)
            mouse(.leftMouseUp, q)
            try expect(view.textEditor === field && panel.firstResponder === field && panel.isKeyWindow
                       && view.marks.first?.start == q && field.frame.minX > q.x && field.string == "步骤",
                       "第 \(pass) 轮经 NSWindow 分发按键和拖动，输入框、焦点与草稿均在")
            // Publish the drag transaction. ScreenCaptureKit may briefly vend the *identical*
            // opening surface. Wait only for that exact duplicate, never discard a changed frame.
            panel.displayIfNeeded()
            CATransaction.flush()
            try await Task.sleep(for: .milliseconds(50))
            var moved = try await sample()
            if let baseline = opening.dataProvider?.data {
                for _ in 0..<3 {
                    guard let candidate = moved.dataProvider?.data, CFEqual(candidate, baseline) else { break }
                    print("第 \(pass) 轮取到逐字节相同的首帧，等待下一次合成")
                    try await Task.sleep(for: .milliseconds(20))
                    moved = try await sample()
                }
            }
            if pass == 1 { try moved.encoded("PNG").write(to: root.appendingPathComponent("live-step.png")) }
            let pin = moved.pixel(at: q + CGPoint(x: -7, y: 0), in: box).usingColorSpace(.sRGB) ?? .black
            let oldSpot = moved.pixel(at: p, in: box).usingColorSpace(.sRGB) ?? .black
            let blank = CGPoint(x: field.frame.maxX - 10, y: field.frame.midY)
            let paper = moved.pixel(at: blank, in: box).usingColorSpace(.sRGB) ?? .blue
            let hasField = paper.redComponent > 0.45 || paper.blueComponent < 0.65
            try expect(pin.redComponent > 0.65 && pin.blueComponent < 0.55 && hasField
                && oldSpot.blueComponent > 0.7 && oldSpot.redComponent < 0.25 && unchanged,
                "第 \(pass) 轮实采像素确认新位置有序号和说明框，原位置恢复底图")
            // Recheck after the compositor has yielded. Cover immediate Return as well as a
            // pause between typing and committing, including a second asynchronous read.
            try expect(view.textEditor === field && panel.firstResponder === field && panel.isKeyWindow
                       && field.string == "步骤" && field.selectedRange() == NSRange(location: 2, length: 0),
                       "第 \(pass) 轮窗口完成合成后仍保留同一输入框、文字与光标")
            key(18, "1")
            try expect(field.string == "步骤1" && !field.hasMarkedText() && field.renderedText() == "步骤1"
                       && field.selectedRange() == NSRange(location: 3, length: 0),
                       "第 \(pass) 轮数字键写入原说明末尾，提交前逐字核对内容和光标")
            if pass == 2 {
                panel.displayIfNeeded()
                try await Task.sleep(for: .milliseconds(300))
                _ = try await sample()
                try expect(unchanged && panel.isKeyWindow && panel.firstResponder === field && view.textEditor === field
                           && field.string == "步骤1" && !field.hasMarkedText() && field.selectedRange().location == 3,
                           "续写后停顿 300 毫秒并异步取像，回车前输入焦点、文字和光标保持不变")
            }
            key(36, "\r")
            try expect(view.marks.count == 1 && view.marks.first?.caption == "步骤1" && view.textEditor == nil,
                       "第 \(pass) 轮拖动后直接续写并回车提交，未创建第二个图层")
            // Moving an already committed step must recreate the native text view and put the
            // caret at the end. The next key should go straight into this same step.
            mouse(.leftMouseDown, q)
            mouse(.leftMouseDragged, p)
            mouse(.leftMouseUp, p)
            guard let reopened = view.textEditor, reopened.string == "步骤1", panel.firstResponder === reopened,
                  reopened.frame.maxX < q.x, view.marks.first?.start == p else {
                throw ShotError("第 \(pass) 轮已确认序号移回后没有可编辑的原说明框")
            }
            if pass == 3 {
                // A second nonactivating panel simulates the other display on a single-screen Mac.
                let siblingScreen = NSScreen.screens.first { $0 != screen } ?? screen
                let other = Overlay(screen: siblingScreen, source: background, mode: "area", windows: [])
                let origin = siblingScreen.visibleFrame.origin + CGPoint(x: 18, y: 18)
                let secondary = CGRect(origin: origin, size: CGSize(width: 324, height: 186))
                other.frameOfImage = CGRect(origin: .zero, size: secondary.size)
                engine.overlays.append(other)
                other.present(active: false, in: secondary)
                guard let sibling = other.panel else { throw ShotError("未能创建第二个测试浮层") }
                print("两个截图浮层位于不同显示器", panel.screen != sibling.screen)
                func pointer(_ type: NSEvent.EventType, _ x: CGFloat) -> NSEvent {
                    NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: 68), modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: sibling.windowNumber,
                        context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
                }
                other.mouseMoved(with: pointer(.mouseMoved, 40))
                try expect(panel.isKeyWindow && !sibling.isKeyWindow && panel.firstResponder === reopened
                           && view.textEditor === reopened && reopened.string == "步骤1",
                           "拖动后移鼠标到第二个截图浮层，原说明框仍接收键盘输入")
                key(19, "2")
                try expect(reopened.string == "步骤12" && other.tool == nil,
                           "鼠标在另一块浮层上时数字键续写原说明，不触发工具快捷键")
                other.mouseDown(with: pointer(.leftMouseDown, 40))
                other.mouseUp(with: pointer(.leftMouseUp, 40))
                try expect(sibling.isKeyWindow && sibling.firstResponder === other,
                           "在第二个浮层明确按下鼠标仍能切换选区焦点")
                mouse(.mouseMoved, p)
                try expect(panel.isKeyWindow && panel.firstResponder === reopened && reopened.string == "步骤12",
                           "移回原选区后保留同一个说明框和原文")
            } else {
                key(19, "2")
            }
            key(36, "\r")
            try expect(view.marks.count == 1 && view.marks.first?.caption == "步骤12" && view.textEditor == nil,
                       "第 \(pass) 轮重新拖动已确认的序号，松手后直接输入并保留原说明")
            key(53, "\u{1b}")
            try expect(!panel.isVisible && view.panel == nil && engine.overlays.isEmpty && fixture.isVisible
                       && fixture.windowNumber == sourceNumber && unchanged,
                       "第 \(pass) 轮 Esc 只退出选区，源窗口编号和应用激活状态不变")
        }
    }
}
