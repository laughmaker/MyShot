import AppKit
import ImageIO

extension Engine {
    func libraryDirectory(_ id: String) throws -> URL {
        guard ["history", "library"].contains(id) else { throw ShotError("未知图库") }
        let dir = prefs.folder.appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return dir
    }
    func entries(_ id: String) throws -> [URL] {
        let dir = try libraryDirectory(id)
        return try FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ).filter { url in
            guard url.lastPathComponent.hasPrefix("shot-"), ["png", "heic"].contains(url.pathExtension),
                let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            else { return false }
            return values.isRegularFile == true && values.isSymbolicLink != true
        }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
    func prune(_ id: String) throws {
        let files = try entries(id)
        let maxAge =
            prefs.text("historyDays") == "永久"
            ? Double.infinity : Double(max(1, prefs.int("historyDays", 7))) * 86400
        let limit = max(1, prefs.int("historyMB", 1024)) * 1_048_576
        let now = Date()
        var remaining = limit
        for (index, url) in files.enumerated() {
            if id == "history" {
                let attrs = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                let expired = now.timeIntervalSince(attrs.contentModificationDate ?? now) > maxAge
                let size = attrs.fileSize ?? 0
                // Invalid or individually oversized entries cannot consume another entry's budget.
                if !expired {
                    guard prefs.flag("history") else { continue }
                    if size <= remaining {
                        remaining -= size
                        continue
                    }
                    // Evict the oldest files first, keeping a contiguous run of recent entries.
                    if size <= limit { remaining = 0 }
                }
            } else if index < max(1, prefs.int("pinCount", 10)) {
                continue
            }
            try FileManager.default.removeItem(at: url)
        }
    }
    @discardableResult
    func archive(_ image: CGImage, in id: String, stitched: Bool = false) throws -> URL {
        let dir = try libraryDirectory(id)
        let format = id == "history" ? prefs.text("historyFormat", "PNG") : "PNG"
        // The sortable prefix survives a gallery rename. Keep the origin for local-only OCR.
        let suffix = stitched ? "-stitched" : ""
        let url = dir.appendingPathComponent(
            "shot-\(Int(Date().timeIntervalSince1970*1000))-\(UUID().uuidString)\(suffix)"
        )
        .appendingPathExtension(format.lowercased())
        try image.encoded(format).write(to: url, options: .withoutOverwriting)
        try prune(id)
        if gallery?.kind == id { gallery?.reload() }
        if id == "history" { reportHistoryUsage() }
        return url
    }
    func clearHistory() {
        guard alert("清空截图历史？", "仅移除 MyShot 保存的历史副本。手动保存的图片和贴图不受影响。", approve: "清空") else { return }
        do {
            for url in try entries("history") { try FileManager.default.removeItem(at: url) }
            gallery?.reload()
            reportHistoryUsage()
            tip("已清空历史")
        } catch { fail(error.localizedDescription) }
    }
    func pastePin() {
        let pb = pasteboard
        let stitched = pb.types?.contains(.stitchedImage) == true
        if let image = NSImage(pasteboard: pb)?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            newPin(image, stitched: stitched)
            return
        }
        if let url =
            (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?
            .first,
            let img = NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        {
            newPin(img, stitched: stitched || url.isStitchedArchive)
            return
        }
        if let text = pb.string(forType: .string), !text.isEmpty {
            let rich = pb.data(forType: .rtf).flatMap { NSAttributedString(rtf: $0, documentAttributes: nil) }
            let attr =
                rich
                ?? NSAttributedString(
                    string: text,
                    attributes: [.font: NSFont.systemFont(ofSize: 16), .foregroundColor: NSColor.black])
            let r = attr.boundingRect(
                with: CGSize(width: 520, height: 2500), options: [.usesLineFragmentOrigin, .usesFontLeading]
            ).integral
            let size = CGSize(width: max(94, r.width + 36), height: max(52, r.height + 32))
            if let img = raster(
                size, scale: 2,
                paint: {
                    fill(CGRect(origin: .zero, size: size), NSColor(code: "#fff5b7"))
                    attr.draw(
                        with: CGRect(x: 18, y: 16, width: size.width - 36, height: size.height - 32),
                        options: [.usesLineFragmentOrigin, .usesFontLeading])
                })
            {
                newPin(img)
                return
            }
        }
        tip("剪贴板中没有图片或文字")
    }
    func newPin(_ image: CGImage, libraryFile: URL? = nil, position: CGRect? = nil, stitched: Bool = false) {
        let p = PinPanel(image: image, position: position, stitched: stitched)
        do { p.libraryFile = try libraryFile ?? archive(image, in: "library", stitched: stitched) }
        catch { tip("贴图已显示，图库写入失败") }
        pinWindows.append(p)
        p.orderFrontRegardless()
    }
    func togglePins() {
        guard !pinWindows.isEmpty else {
            tip("没有打开的贴图")
            return
        }
        let hide = pinWindows.contains { $0.isVisible }
        for pin in pinWindows {
            if hide { pin.orderOut(nil) } else { pin.orderFrontRegardless() }
        }
    }
    func openGallery(_ kind: String) {
        if gallery?.kind != kind {
            gallery?.panel.orderOut(nil)
            gallery = Gallery(kind)
        }
        gallery?.show()
    }
}
extension URL {
    var isStitchedArchive: Bool { archiveKey.hasPrefix("shot-") && archiveKey.hasSuffix("-stitched") }
    // Gallery.rename keeps this prefix unchanged, including the timestamp and UUID.
    fileprivate var archiveKey: String {
        deletingPathExtension().lastPathComponent.components(separatedBy: " — ")[0]
    }
}
final class PinPanel: NSPanel {
    var bitmap: CGImage
    var libraryFile: URL?
    let stitched: Bool
    let view = PinView()
    var base: CGSize, zoom: CGFloat = 1, mini = false
    override var canBecomeKey: Bool { true }
    init(image: CGImage, position: CGRect?, stitched: Bool = false) {
        self.stitched = stitched
        bitmap = image
        let target = screenAtCursor()
        let scale = target?.backingScaleFactor ?? 2
        let box = target?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1200, height: 700)
        base = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        zoom = min(1, box.width * 0.8 / base.width, box.height * 0.8 / base.height)
        let w = base.width * zoom
        let h = base.height * zoom
        let r =
            position
            ?? CGRect(
                x: NSEvent.mouseLocation.x - w / 2, y: NSEvent.mouseLocation.y - h / 2, width: w, height: h
            )
            .bounded(box)
        super.init(
            contentRect: r, styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered,
            defer: false)
        contentMinSize = CGSize(width: 20, height: 20)
        contentAspectRatio = base
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isFloatingPanel = true
        level = .floating
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        acceptsMouseMovedEvents = true
        collectionBehavior =
            prefs.flag("pinAll", true) ? [.canJoinAllSpaces, .fullScreenAuxiliary] : [.fullScreenAuxiliary]
        alphaValue = max(0.1, min(1, prefs.number("pinOpacity", 100) / 100))
        contentView = view
        view.setup()
        makeFirstResponder(view)
    }
    @discardableResult func update(_ image: CGImage) -> Bool {
        bitmap = image
        let f = screen?.backingScaleFactor ?? 2
        base = CGSize(width: CGFloat(image.width) / f, height: CGFloat(image.height) / f)
        contentAspectRatio = base
        resize(zoom)
        view.needsDisplay = true
        // Never recreate an evicted or deleted entry. A live pin can outlast its library file.
        guard let libraryFile else { return true }
        do {
            let records = try engine.entries("library")
            guard let file = records.first(where: {
                $0.archiveKey == libraryFile.archiveKey && $0.pathExtension == libraryFile.pathExtension
                    && $0.deletingLastPathComponent().standardizedFileURL
                        == libraryFile.deletingLastPathComponent().standardizedFileURL
            }) else { return true }
            try image.encoded(file.pathExtension).write(to: file, options: .atomic)
            self.libraryFile = file
            if engine.gallery?.kind == "library" { engine.gallery?.showEntries(records) }
            return true
        } catch {
            engine.tip("已更新贴图，图库副本写入失败")
            return false
        }
    }
    func resize(_ amount: CGFloat) {
        zoom = max(0.025, min(10, amount))
        let w = max(18, base.width * zoom)
        let h = max(18, base.height * zoom)
        setFrame(CGRect(x: frame.midX - w / 2, y: frame.midY - h / 2, width: w, height: h), display: true)
        invalidateShadow()
    }
    override func close() {
        engine.pinWindows.removeAll { $0 === self }
        super.close()
    }
}
final class PinView: NSView {
    var pin: PinPanel? { window as? PinPanel }
    private let shelf = GlassSurface(frame: CGRect(x: 0, y: 0, width: 100, height: 36), radius: 18)
    private var isInside = false
    var tools = [ActionButton]()
    lazy var opacity = NSSlider(
        value: 1, minValue: 0.1, maxValue: 1, target: self, action: #selector(adjustOpacity))
    @objc func adjustOpacity() { pin?.alphaValue = CGFloat(opacity.doubleValue) }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }
    func setup() {
        addTrackingArea(
            NSTrackingArea(
                rect: bounds, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self,
                userInfo: nil))
        shelf.isHidden = true
        addSubview(shelf)
        opacity.controlSize = .small
        opacity.isContinuous = true
        opacity.toolTip = "不透明度"
        opacity.setAccessibilityLabel("贴图不透明度")
        shelf.content.addSubview(opacity)
        for (i, name) in ["xmark", "pencil.tip", "doc.on.doc"].enumerated() {
            let b = ActionButton("", symbol: name) { [weak self] in self?.invoke(i) }
            let label = ["关闭", "编辑", "复制"][i]
            b.tool(label)
            b.toolTip = label
            shelf.content.addSubview(b)
            tools.append(b)
        }
        needsLayout = true
    }
    override func layout() {
        super.layout()
        shelf.isHidden =
            !isInside || !prefs.flag("pinButtons", true) || bounds.width < 112 || bounds.height < 48
        let width = bounds.width < 208 ? 100 : min(252, bounds.width - 12)
        shelf.frame = CGRect(x: 6, y: bounds.maxY - 42, width: width, height: 36)
        for (i, b) in tools.enumerated() {
            b.frame = CGRect(x: 5 + 30 * CGFloat(i), y: 4, width: 30, height: 28)
        }
        opacity.isHidden = width <= 100
        opacity.frame = CGRect(x: 101, y: 8, width: max(0, width - 115), height: 20)
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let pin else { return }
        let r = prefs.flag("pinRounded", true) ? prefs.number("pinRadius", 8) : 0
        NSBezierPath(roundedRect: bounds, xRadius: r, yRadius: r).addClip()
        blit(pin.bitmap, bounds)
        stroke(bounds.insetBy(dx: 0.5, dy: 0.5), .black.withAlphaComponent(0.19), 1, r)
    }
    override func mouseEntered(with event: NSEvent) {
        isInside = true
        opacity.doubleValue = Double(pin?.alphaValue ?? 1)
        needsLayout = true
    }
    override func mouseExited(with event: NSEvent) {
        isInside = false
        shelf.isHidden = true
    }
    override func mouseDown(with event: NSEvent) {
        guard let pin else { return }
        if event.clickCount == 2 {
            if prefs.flag("pinDouble", true) { pin.close() } else { pin.resize(1) }
            return
        }
        pin.makeKey()
        pin.makeFirstResponder(self)
        pin.performDrag(with: event)
    }
    override func scrollWheel(with e: NSEvent) {
        guard let pin else { return }
        let delta = max(-0.14, min(0.14, e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 0.004 : 0.08)))
        if e.modifierFlags.contains(.option) {
            pin.alphaValue = min(1, max(0.1, pin.alphaValue + delta))
            opacity.doubleValue = Double(pin.alphaValue)
        } else {
            pin.resize(pin.zoom * (1 + delta))
        }
    }
    override func magnify(with event: NSEvent) {
        if let pin { pin.resize(pin.zoom * (1 + event.magnification)) }
    }
    override func rightMouseDown(with e: NSEvent) {
        let menu = NSMenu()
        func add(_ i: Int, _ title: String, _ key: String = "", _ flags: NSEvent.ModifierFlags = []) {
            let item = menu.addItem(withTitle: title, action: #selector(selectItem(_:)), keyEquivalent: key)
            item.target = self
            item.tag = i
            item.keyEquivalentModifierMask = flags
        }
        add(2, "拷贝", "c", .command)
        add(12, "保存至贴图库", "s", .command)
        add(3, "另存为…", "s", [.command, .shift])
        add(13, "从文件打开…", "o", .command)
        menu.addItem(.separator())
        add(1, "标注", " ")
        add(4, "OCR 文字识别", "o")
        add(5, "截图翻译", "t")
        menu.addItem(.separator())
        add(14, pin?.hasShadow == true ? "取消阴影" : "添加阴影", "h")
        add(15, "50%", "0")
        add(6, "100%", "1")
        add(16, "200%", "2")
        add(7, "恢复不透明")
        add(19, pin?.level == .floating ? "取消置顶" : "贴图置顶")
        add(17, "向左旋转", "\u{f702}")
        add(9, "向右旋转", "\u{f703}")
        add(8, "水平翻转", "\u{f700}")
        add(18, "垂直翻转", "\u{f701}")
        menu.addItem(.separator())
        add(0, "关闭", "w", .command)
        add(11, "全部关闭", "w", [.shift, .command])
        add(10, "隐藏 / 显示全部贴图", "h", .option)
        NSMenu.popUpContextMenu(menu, with: e, for: self)
    }
    @objc func selectItem(_ sender: NSMenuItem) { invoke(sender.tag) }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command), let key = event.charactersIgnoringModifiers?.lowercased(),
            let id = [
                "c": 2, "s": event.modifierFlags.contains(.shift) ? 3 : 12, "o": 13,
                "w": event.modifierFlags.contains(.shift) ? 11 : 0,
            ][key]
        {
            invoke(id)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
    override func keyDown(with e: NSEvent) {
        if e.modifierFlags.contains(.option), e.charactersIgnoringModifiers?.lowercased() == "h" {
            invoke(10)
            return
        }
        if let id = [53: 0, 123: 17, 124: 9, 125: 18, 126: 8][Int(e.keyCode)] {
            invoke(id)
            return
        }
        if let key = e.charactersIgnoringModifiers?.lowercased(),
            let id = [" ": 1, "c": 2, "s": 3, "e": 1, "o": 4, "t": 5, "h": 14, "0": 15, "1": 6, "2": 16][key]
        {
            invoke(id)
        } else {
            super.keyDown(with: e)
        }
    }
    func invoke(_ index: Int) {
        guard let pin else { return }
        let image = pin.bitmap
        switch index {
        case 0: pin.close()
        case 1: engine.edit(image, source: pin)
        case 2:
            copyImage(image, stitched: pin.stitched)
            engine.tip("已复制贴图")
        case 3: _ = engine.saveAs(image)
        case 4, 5: engine.recognize(image, mode: index == 4 ? "ocr" : "translate", stitched: pin.stitched)
        case 6: pin.resize(1)
        case 7:
            opacity.doubleValue = 1
            adjustOpacity()
        case 8, 9, 17, 18:
            let orientation: CGImagePropertyOrientation =
                switch index {
                case 8: .upMirrored
                case 9: .right
                case 17: .left
                default: .downMirrored
                }
            let input = CIImage(cgImage: image).oriented(orientation)
            if let result = ciContext.createCGImage(input, from: input.extent) { pin.update(result) }
        case 10: engine.togglePins()
        case 11: engine.pinWindows.forEach { $0.close() }
        case 12:
            do {
                pin.libraryFile = try engine.archive(image, in: "library", stitched: pin.stitched)
                engine.tip("已保存至贴图库")
            } catch { fail(error.localizedDescription) }
        case 13:
            let dialog = NSOpenPanel()
            dialog.allowedContentTypes = [.image]
            activate()
            if dialog.runModal() == .OK, let url = dialog.url,
                let bitmap = NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            {
                engine.newPin(bitmap, stitched: url.isStitchedArchive)
            }
        case 14: pin.hasShadow.toggle()
        case 15: pin.resize(0.5)
        case 16: pin.resize(2)
        case 19: pin.level = pin.level == .floating ? .normal : .floating
        default: break
        }
    }
}
final class GalleryItem: NSView {
    let actions = GlassSurface(frame: CGRect(x: 23, y: 63, width: 114, height: 32), radius: 16)
    init(origin: CGPoint, preview: CGImage, action: @escaping (Int) -> Void) {
        super.init(frame: CGRect(origin: origin, size: CGSize(width: 160, height: 100)))
        wantsLayer = true
        layer?.cornerRadius = 13
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderColor = NSColor.separatorColor.cgColor
        layer?.borderWidth = 0.5
        layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        let image = ActionButton("") { action(0) }
        image.frame = bounds
        image.image = NSImage(cgImage: preview, size: .zero)
        image.imagePosition = .imageOnly
        image.imageScaling = .scaleProportionallyUpOrDown
        image.isBordered = false
        image.toolTip = "贴到桌面"
        image.setAccessibilityLabel("贴到桌面")
        addSubview(image)
        actions.isHidden = true
        addSubview(actions)
        for (i, symbol) in ["pin.fill", "pencil", "doc.on.doc", "trash"].enumerated() {
            let button = ActionButton("", symbol: symbol) { action(i) }
            button.frame = CGRect(x: 5 + 26 * i, y: 3, width: 26, height: 26)
            let label = ["贴图", "标注", "复制", "移到废纸篓"][i]
            button.tool(label)
            button.image = button.image?.withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
            button.toolTip = label
            if i == 3 { button.contentTintColor = .systemRed }
            actions.content.addSubview(button)
        }
        addTrackingArea(
            NSTrackingArea(
                rect: bounds, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseEntered(with event: NSEvent) { actions.isHidden = false }
    override func mouseExited(with event: NSEvent) { actions.isHidden = true }
}
final class Gallery: NSObject, NSWindowDelegate {
    let kind: String, panel: NSWindow, scroll = NSScrollView(), footer = NSTextField(labelWithString: "")
    var offset = 0
    private var commands = [ActionButton]()
    init(_ id: String) {
        kind = id
        panel = makeUtilityWindow(id == "library" ? "贴图库" : "截图历史", size: CGSize(width: 600, height: 533))
        super.init()
        panel.delegate = self
        guard let root = panel.contentView else { return }
        scroll.frame = NSRect(x: 21, y: 61, width: 558, height: 451)
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.autoresizingMask = [.width, .height]
        scroll.drawsBackground = false
        root.addSubview(scroll)
        let bar = root.capsule(CGRect(x: 16, y: 10, width: 568, height: 42))
        bar.autoresizingMask = [.width]
        footer.frame = CGRect(x: 16, y: 11, width: 166, height: 20)
        footer.textColor = .secondaryLabelColor
        bar.content.addSubview(footer)
        for (i, title) in ["上一页", "下一页", "打开文件夹", "清空…"].enumerated() {
            let b = ActionButton(title) { [weak self] in
                guard let self else { return }
                if i == 3 {
                    if id == "history" { engine.clearHistory() } else { self.clearLibrary() }
                } else if i == 2 {
                    if let url = try? engine.libraryDirectory(id) { NSWorkspace.shared.open(url) }
                } else {
                    self.offset = max(0, self.offset + (i == 0 ? -24 : 24))
                    self.reload()
                }
            }
            commands.append(b)
            b.frame = CGRect(x: 187 + CGFloat(i) * 94, y: 6, width: 92, height: 30)
            b.textAction()
            if i == 3 {
                b.attributedTitle = NSAttributedString(
                    string: title,
                    attributes: [
                        .foregroundColor: NSColor.systemRed,
                        .font: NSFont.systemFont(ofSize: 13, weight: .medium),
                    ])
            }
            b.autoresizingMask = [.minXMargin]
            bar.content.addSubview(b)
        }
    }
    func clearLibrary() {
        guard alert("清空贴图库？", "所有图库副本将移到废纸篓，正在显示的贴图和原文件不受影响。", approve: "移到废纸篓") else { return }
        do {
            for url in try engine.entries("library") {
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            }
            reload()
        } catch { fail(error.localizedDescription) }
    }
    func show() {
        offset = 0
        reload()
        activate()
        panel.makeKeyAndOrderFront(nil)
    }
    func windowDidResize(_ notification: Notification) { reload() }
    func reload() {
        do {
            try engine.prune(kind)
            showEntries(try engine.entries(kind))
            if kind == "history" { engine.reportHistoryUsage() }
        } catch { footer.stringValue = error.localizedDescription }
    }
    func showEntries(_ entries: [URL]) {
        offset = min(offset, max(0, (entries.count - 1) / 24 * 24))
        let shown = entries.dropFirst(offset).prefix(24)
        if commands.count == 4 {
            commands[0].isEnabled = offset > 0
            commands[1].isEnabled = offset + 24 < entries.count
            commands[3].isEnabled = !entries.isEmpty
        }
        let width = scroll.contentSize.width
        let cols = max(1, Int(width / 172))
        let cell = floor(width / CGFloat(cols))
        let h = max(scroll.contentSize.height, CGFloat((shown.count + cols - 1) / cols) * 112 + 3)
        let doc = NSView(frame: CGRect(x: 0, y: 0, width: width, height: h))
        scroll.documentView = doc
        footer.stringValue = entries.isEmpty ? "暂无图片" : "共 \(entries.count) 张    第 \(offset/24+1) 页"
        if entries.isEmpty {
            let icon = NSImageView(frame: CGRect(x: (width - 52) / 2, y: h / 2 + 14, width: 52, height: 52))
            icon.image = NSImage(
                systemSymbolName: kind == "library" ? "photo.on.rectangle.angled" : "clock.arrow.circlepath",
                accessibilityDescription: nil)?.withSymbolConfiguration(
                    .init(pointSize: 40, weight: .regular))
            icon.contentTintColor = .secondaryLabelColor
            doc.addSubview(icon)
            let title = NSTextField(
                labelWithString: kind == "library" ? "还没有贴图" : prefs.flag("history") ? "还没有截图历史" : "截图历史未开启")
            title.font = .systemFont(ofSize: 18, weight: .semibold)
            title.sizeToFit()
            title.frame.origin = CGPoint(x: (width - title.frame.width) / 2, y: h / 2 - 21)
            doc.addSubview(title)
            let label = NSTextField(
                labelWithString: kind == "library"
                    ? "截图后按 T，或从剪贴板贴图" : prefs.flag("history") ? "截图后可在这里找回图片" : "开启「自动保存截图副本」后，截图会出现在这里")
            label.textColor = .secondaryLabelColor
            label.sizeToFit()
            label.frame.origin = CGPoint(x: (width - label.frame.width) / 2, y: h / 2 - 48)
            doc.addSubview(label)
        }
        for (i, url) in shown.enumerated() {
            let x = floor(CGFloat(i % cols) * cell + (cell - 160) / 2)
            let y = h - 105 - CGFloat(i / cols) * 112
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                let thumb = CGImageSourceCreateThumbnailAtIndex(
                    src, 0,
                    [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceThumbnailMaxPixelSize: 320,
                    ] as CFDictionary)
            else { continue }
            let item = GalleryItem(origin: CGPoint(x: x, y: y), preview: thumb) { [weak self] in
                self?.pick(url, $0)
            }
            let context = menu(url, for: item)
            item.menu = context
            if let image = item.subviews.first as? NSButton {
                image.menu = context
                image.toolTip =
                    url.deletingPathExtension().lastPathComponent.components(separatedBy: " — ").last
            }
            if url.lastPathComponent.contains(" — ") {
                let field = NSTextField(
                    labelWithString: url.deletingPathExtension().lastPathComponent.components(
                        separatedBy: " — "
                    ).last ?? "")
                field.frame = CGRect(x: 0, y: 0, width: 160, height: 19)
                field.font = .systemFont(ofSize: 11)
                field.textColor = .white
                field.drawsBackground = true
                field.backgroundColor = .black.withAlphaComponent(0.65)
                field.alignment = .center
                field.lineBreakMode = .byTruncatingMiddle
                field.menu = context
                item.addSubview(field)
            }
            doc.addSubview(item)
        }
        doc.scroll(NSPoint(x: 0, y: h - scroll.contentSize.height))
    }
    func pick(_ file: URL, _ index: Int) {
        if index == 3 {
            do {
                try FileManager.default.trashItem(at: file, resultingItemURL: nil)
                if kind == "history" { engine.reportHistoryUsage() }
                reload()
            } catch { fail(error.localizedDescription) }
            return
        }
        guard let src = CGImageSourceCreateWithURL(file as CFURL, nil),
            let image = CGImageSourceCreateImageAtIndex(src, 0, nil)
        else { return }
        if index == 6 {
            _ = engine.saveAs(image)
            return
        }
        if index == 0 {
            engine.newPin(image, libraryFile: kind == "library" ? file : nil, stitched: file.isStitchedArchive)
        } else if index == 1 {
            panel.orderOut(nil)
            engine.edit(image, stitched: file.isStitchedArchive)
        } else {
            copyImage(image, stitched: file.isStitchedArchive)
            engine.tip("已复制到剪贴板")
        }
    }
}
