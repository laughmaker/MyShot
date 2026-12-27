import AppKit
import ScreenCaptureKit
import Vision

func blit(_ image: CGImage, _ frame: CGRect) { draw(image, in: frame) }
func inputText(_ title: String, initial: String = "", multiline: Bool = false) -> String? {
    let box = NSAlert()
    box.messageText = title
    box.addButton(withTitle: "确定")
    box.addButton(withTitle: "取消")
    let field = NSTextView(frame: CGRect(x: 0, y: 0, width: 340, height: multiline ? 88 : 32))
    field.font = .systemFont(ofSize: 15)
    field.textContainerInset = NSSize(width: 5, height: 6)
    field.isRichText = false
    field.string = initial
    box.accessoryView = field
    box.window.initialFirstResponder = field
    box.window.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
    guard box.runModal() == .alertFirstButtonReturn, !field.string.isEmpty else { return nil }
    return field.string
}
final class Overlay: NSView {
    let screen: NSScreen, windows: [SCWindow]
    var mode: String
    var gifControls: GIFControls?
    var gifReturn: GIFReturnState?
    var viewport = EditorViewport()
    var zoomControls: EditorZoomControls?
    private(set) var source: CGImage
    var windowLayer: CGImage?
    var windowCapture: Task<Void, Never>?
    // Pass the overlay into the deferred command so it need not capture its owner.
    var pendingWindowAction: ((Overlay) -> Void)?
    func deferUntilWindowReady(_ command: @escaping (Overlay) -> Void) -> Bool {
        guard windowCapture != nil else { return false }
        if pendingWindowAction == nil { pendingWindowAction = command }
        return true
    }
    func cancelWindowCapture() {
        windowCapture?.cancel()
        windowCapture = nil
        pendingWindowAction = nil
    }
    var shellModel: String?
    var videoControls: VideoControls?
    var textEditor: InlineText?
    weak var hoveredButton: NSButton?
    var hintTimer: Timer?, hintView: ShortcutHint?
    var frameOfImage: CGRect
    var image: CGImage { windowLayer ?? source }
    var scale: CGFloat { CGFloat(image.width) / frameOfImage.width }
    var mouse: CGPoint { NSEvent.mouseLocation - screen.frame.origin }
    var panel: FloatPanel?
    var aspectLock = CGSize.zero, savedWatermark: Mark?, selectedFamily = "", families = [Tool: String](),
        styleColor: NSColor?
    var hidePalette = false
    var retouchRect: CGRect?, retouchTask: Task<Void, Never>?, savedTextAccent: NSColor?
    var inlineTask: Task<Void, Never>?, inlineImage: CGImage?, showInline = false
    var selection: CGRect = .zero {
        didSet {
            if selection != oldValue {
                cancelWindowCapture()
                // A moved crop no longer corresponds to the selected window(s). This also
                // covers a multi-window composite, where selectedWindow is always nil.
                if !liveInk {
                    selectedWindow = nil
                    windowLayer = nil
                }
                clearInline()
                abandonRetouch()
            }
            needsLayout = true
        }
    }
    var elementTask: Task<Void, Never>?
    var elementFrame: CGRect? {
        didSet {
            if oldValue != elementFrame {
                needsLayout = true
                needsDisplay = true
            }
        }
    }
    var pressedElement: CGRect?
    var hover: SCWindow? { didSet { needsLayout = true } }
    var cursorPoint = CGPoint.zero { didSet { if !hasSelection { needsLayout = true } } }
    var anchor = CGPoint.zero, original = CGRect.zero
    var hud: SelectionHUD?
    var spotlight: CGRect {
        hasSelection
            ? selection
            : mode == "color"
                ? .zero
                : elementFrame ?? hover.map { screen.localRect($0.frame).intersection(bounds) } ?? .zero
    }
    override func layout() {
        super.layout()
        hud?.layout(in: self)
    }
    enum Drag {
        case none, select, move
        case retouch(Tool)
        case resize(Int)
        case mark(Int, Mark, captionOnly: Bool)
        case bend(Int, CGPoint)
        case deform(Int, Int, Mark)
        case paint
    }
    var drag = Drag.none
    private var dragRecorded = false
    func draggableMark(at point: CGPoint) -> Int? {
        guard !recording, tool?.retouches != true, selection.contains(point) else { return nil }
        if let i = marks.lastIndex(where: { $0.hit(point) }) { return i }
        // Only fall back to the unpainted interior when no visible mark was hit. Other tools
        // can still annotate inside a hollow shape.
        guard tool == nil || tool == .box || tool == .oval || tool == .light else { return nil }
        return marks.lastIndex { mark in
            guard tool == nil || tool == mark.tool else { return false }
            if mark.tool == .box || mark.tool == .light { return mark.area.contains(point) }
            if mark.tool == .oval { return NSBezierPath(ovalIn: mark.area).contains(point) }
            return false
        }
    }
    private func trackChange(_ delta: CGPoint) -> Bool {
        if dragRecorded { return true }
        guard delta.length * viewport.zoom >= 1 else { return false }
        // Positioning a new step before its first confirmation belongs to the creation undo.
        if textEditor?.initialStep != true { checkpoint() }
        dragRecorded = true
        return true
    }
    struct Revision {
        let marks: [Mark]
        let output: CanvasOutput
        let merged: CGImage?
        let arranged: ImageLayout?
        let frame: CGRect
        let translation: CGImage?
        let showTranslation: Bool
        let crop: CGRect
    }
    var canvasOutput = CanvasOutput()
    var arrangement: ImageLayout?
    var marks: [Mark] = [], undoList: [Revision] = [], redoList: [Revision] = []
    var tool: Tool?, current: Int?
    var variant = "", variants = [Tool: String](), styles = [Tool: (NSColor, CGFloat, CGFloat)](),
        nextNumber = 1
    var selectedWindow: SCWindow?
    var tint = NSColor(code: prefs.text("inkColor", "#ff3b30")), thickness = prefs.number("thickness", 3),
        solid = false, alpha: CGFloat = 1
    var toolbar: NSView?, palette: NSView?, lastAlt = 0.0, optionDown = false
    var corner = prefs.flag("rounded") ? prefs.number("radius", 18) : 0
    var radiusTrack = CGRect.zero, draggingRadius = false, scrollStamp = 0.0
    private var sliderOffset: CGFloat = 0
    func setCorner(_ point: CGPoint) {
        corner = round(
            max(0, min(1, (point.x - sliderOffset - radiusTrack.minX) / max(1, radiusTrack.width)))
                * min(100, selection.width / 2, selection.height / 2))
        needsLayout = true
        needsDisplay = true
    }
    var confirmAction: String {
        engine.pinSource != nil && prefs.flag("pinUpdate", true) ? "updatePin" : "copy"
    }
    var stitched: Bool { mode == "stitched" }
    var editing: Bool { mode == "edit" || stitched }
    var hasSelection: Bool { selection.width >= 2 && selection.height >= 2 }
    var recording: Bool { mode == "record" || mode == "gif" }
    override var acceptsFirstResponder: Bool { true }
    init(screen: NSScreen, source: CGImage, mode: String, windows: [SCWindow]) {
        self.screen = screen
        self.source = source
        self.mode = mode
        self.windows = windows
        let frame = CGRect(origin: .zero, size: screen.frame.size)
        frameOfImage = frame
        super.init(frame: frame)
        if !liveInk { hud = SelectionHUD(self) }
        cursorPoint = mouse
        needsLayout = true
        if editing {
            frameOfImage = editorBounds(for: source)
            selection = frameOfImage
            let zoom = EditorZoomControls(self)
            zoomControls = zoom
            addSubview(zoom)
        } else if mode == "preset" {
            let size = CGSize(width: prefs.number("width", 400), height: prefs.number("height", 300))
            selection = CGRect(
                x: mouse.x - size.width / 2, y: mouse.y - size.height / 2, width: size.width,
                height: size.height
            ).bounded(frame)
        } else if recording && prefs.flag("remember"), let rect = savedSelection {
            selection = rect
        }
    }
    var savedSelection: CGRect? {
        guard let (display, rect) = recording ? engine.previousRecording : engine.previous,
              screen.displayID == display, frameOfImage.contains(rect), rect.width >= 2, rect.height >= 2
        else { return nil }
        return rect
    }
    required init?(coder: NSCoder) { fatalError() }
    func present(active: Bool, in frame: CGRect? = nil) {
        let rect = frame ?? screen.frame
        // A capture borrows keyboard focus without activating the helper or reordering its windows.
        // The standalone editor still owns its menus and document dialogs.
        let style: NSWindow.StyleMask = editing ? [.borderless] : [.borderless, .nonactivatingPanel]
        let p = FloatPanel(contentRect: rect, styleMask: style, backing: .buffered, defer: false)
        panel = p
        p.isReleasedWhenClosed = false
        p.animationBehavior = .none
        p.setFrame(rect, display: false)
        p.level = .screenSaver
        p.hidesOnDeactivate = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.acceptsMouseMovedEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.contentView = self
        p.makeFirstResponder(self)
        addTrackingArea(
            NSTrackingArea(
                rect: bounds, options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect],
                owner: self, userInfo: nil))
        // Build the first complete frame while hidden. An empty or fully shaded intermediate
        // frame makes the target window flash when the hover highlight arrives.
        if active {
            if hasSelection { bars() } else { hover = windowAt(mouse) }
        }
        needsLayout = true
        needsDisplay = true
        layoutSubtreeIfNeeded()
        p.displayIfNeeded()
        if active {
            if editing { activate() }
            p.makeKeyAndOrderFront(nil)
        } else {
            p.orderFrontRegardless()
        }
    }
    func dismiss() {
        cancelWindowCapture()
        resetElement()
        abandonRetouch()
        clearInline()
        if NSColorPanel.sharedColorPanelExists {
            NSColorPanel.shared.orderOut(nil)
            NSColorPanel.shared.setTarget(nil)
        }
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        hideBars()
    }
    func select(_ r: CGRect) {
        cancelWindowCapture()
        resetElement()
        selectedWindow = nil
        windowLayer = nil
        selection = r.intersection(frameOfImage)
        needsDisplay = true
    }
    func windowAt(_ point: CGPoint) -> SCWindow? {
        windows.first { screen.localRect($0.frame).contains(point) }
    }
    func focus(onHover: Bool = false) {
        guard let panel, !panel.isKeyWindow else { return }
        // Pointer movement alone must not redirect typing to another display's tool shortcuts.
        // An explicit press can still start a selection there without discarding this draft.
        if onHover && engine.overlays.contains(where: {
            $0 !== self && $0.textEditor != nil && $0.panel?.isKeyWindow == true
        }) { return }
        panel.makeKey()
        panel.makeFirstResponder(textEditor ?? self)
    }
    func afterSelection(quick: Bool = false) {
        guard hasSelection else { return }
        if mode == "retryWide" || mode == "retryLong" {
            finish(mode == "retryWide" ? "wide" : "long")
            return
        }
        if quick || mode == "quick" {
            finish(mode == "quick" ? "quick" : "direct")
            return
        }
        if mode == "ocr" || mode == "translate" {
            finish(mode)
            return
        }
        bars()
        needsDisplay = true
    }
    func sample(_ point: CGPoint) -> Sample {
        Sample(color: image.pixel(at: point, in: frameOfImage))
    }
    func takeColor(_ key: String) {
        let s = sample(cursorPoint)
        let value = key == "r" ? s.rgb : key == "z" ? s.custom : s.hex
        copyText(value)
        engine.closeOverlays()
        engine.tip("已复制  \(value)")
    }
    func render() -> CGImage? {
        guard let bitmap = contentImage() else { return nil }
        return editing ? canvasOutput.compose(bitmap) : bitmap
    }
    func contentImage() -> CGImage? {
        guard hasSelection, windowCapture == nil else { return nil }
        if marks.isEmpty && !showInline {
            return image.section(selection, in: frameOfImage)
        }
        return raster(selection.size, scale: scale) {
            NSGraphicsContext.current?.cgContext.translateBy(x: -self.selection.minX, y: -self.selection.minY)
            blit(self.image, self.frameOfImage)
            if self.showInline, let changed = self.inlineImage { blit(changed, self.selection) }
            drawSubjects(preview: false)
            Mark.paintAll(self.marks, on: self.image, frame: self.frameOfImage, clip: self.selection)
        }
    }
    func finish(_ action: String) {
        guard hasSelection, !liveInk else { return }
        // The selection outline appears before an independent window's pixels arrive.
        // Keep one confirmation bound to that capture, including a fast Return key.
        if deferUntilWindowReady({ $0.finish(action) }) { return }
        if retouchTask != nil {
            engine.tip("请等待处理完成，或按 Esc 取消")
            return
        }
        completeText()
        let ref = engine.pinSource
        if action == "record" || action == "gif" {
            if prefs.flag("remember") { engine.remember(selection, screen: screen, recording: true) }
        } else if !editing && !["full", "shell", "delay", "under", "last", "ocr", "translate"].contains(mode)
        {
            engine.remember(selection, screen: screen)
        }
        if action == "ocr" && !editing { engine.ocrRegion = ReadingRegion(screen, selection) }
        if ["record", "gif", "long", "wide"].contains(action) {
            guard !editing else {
                engine.tip("该操作需要屏幕选区")
                return
            }
            let controls = action == "record" ? videoControls : nil
            let inputID = controls?.microphone.selectedItem?.representedObject as? String
            let options = action == "gif" ? gifControls?.choices : controls?.choices
            let movieWindow = controls?.singleWindow == true ? selectedWindow : nil
            engine.closeOverlays()
            if action == "long" || action == "wide" {
                let roller = LongShot(screen: screen, rect: selection, horizontal: action == "wide")
                engine.scroller = roller
                roller.begin()
            } else {
                engine.recorder.start(
                    screen: screen, rect: selection, kind: action,
                    inputID: inputID, settings: options, window: movieWindow)
            }
            return
        }
        let rendered = ["ocr", "translate", "inline"].contains(action) ? contentImage() : render()
        guard var snap = rendered else {
            engine.tip("图像太大，请缩小选区")
            return
        }
        if action == "shell" {
            snap = snap.framed(shellModel ?? prefs.text("shell")) ?? snap
        } else if !editing
            && !["ocr", "translate", "inline", "edit", "cutout", "erase", "pin"].contains(action)
        {
            if selectedWindow == nil && !hasSubject {
                snap = snap.decorate(scale, radiusOverride: corner)
            }
        }
        let outputScale = editing ? 1 : scale
        if ["copy", "save", "saveAs", "both", "preview"].contains(action), panel != nil {
            let session = engine.token
            for overlay in engine.overlays { overlay.panel?.orderOut(nil) }
            let done = engine.deliver(snap, action: action, source: ref, pixelScale: outputScale, stitched: stitched)
            guard session == engine.token else { return }
            if done {
                engine.closeOverlays()
            } else {
                for overlay in engine.overlays where overlay !== self {
                    overlay.panel?.orderFrontRegardless()
                }
                panel?.makeKeyAndOrderFront(nil)
                panel?.makeFirstResponder(self)
                bars()
            }
            return
        }
        engine.closeOverlays()
        engine.deliver(snap, action: action, source: ref, pixelScale: outputScale, stitched: stitched)
    }
    override func draw(_ dirtyRect: NSRect) {
        if liveInk {
            drawInk()
            return
        }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        if editing {
            fill(bounds, .underPageBackgroundColor)
            NSGraphicsContext.current?.cgContext.concatenate(viewport.transform)
            if let grid = NSColor(patternImage: checkerboard) as NSColor? { fill(frameOfImage, grid) }
        }
        blit(source, frameOfImage)
        let shade = NSBezierPath(rect: bounds.applying(viewport.transform.inverted()))
        shade.windingRule = .evenOdd
        if !spotlight.isEmpty { shade.appendRect(spotlight) }
        NSColor.black.withAlphaComponent(editing ? 0.05 : mode == "color" ? 0.07 : 0.38).setFill()
        shade.fill()
        for window in engine.selectedWindows {
            let rect = screen.localRect(window.frame)
            fill(rect, .systemBlue.withAlphaComponent(0.28))
            stroke(rect, .white, 2)
        }
        if !spotlight.isEmpty {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: spotlight).addClip()
            if let layer = windowLayer {
                fill(spotlight, .darkGray)
                blit(layer, frameOfImage)
            }
            if mode != "gif" {
                if showInline, let inlineImage { blit(inlineImage, selection) }
                drawSubjects(preview: true)
                Mark.paintAll(
                    marks, on: image, frame: frameOfImage, clip: spotlight, editing: textEditor)
            }
            if let r = retouchRect {
                fill(r, .systemBlue.withAlphaComponent(0.15))
                stroke(r, .white, 2)
                stroke(r, .systemBlue, 1)
            }
            let unit = 1 / viewport.zoom
            if let i = current, marks.indices.contains(i) {
                if let handle = marks[i].bendHandle {
                    let dot = CGRect(origin: handle, size: .zero).insetBy(dx: -5 * unit, dy: -5 * unit)
                    fill(dot, .systemBlue, 5 * unit)
                    stroke(dot, .white, 1.5 * unit, 5 * unit)
                }
                let r = marks[i].area.insetBy(dx: -4 * unit, dy: -4 * unit)
                stroke(r, .systemBlue, unit)
                for p in r.knobs {
                    fill(CGRect(origin: p, size: .zero).insetBy(dx: -2 * unit, dy: -2 * unit), .white)
                }
            }
            NSGraphicsContext.restoreGraphicsState()
            let accent = NSColor.systemBlue
            stroke(spotlight, accent, unit)
            if hasSelection {
                for (i, pt) in spotlight.knobs.enumerated() where i % 2 == 0 {
                    let size = min(14 * unit, spotlight.width / 3, spotlight.height / 3)
                    let dx = pt.x < spotlight.midX ? size : -size
                    let dy = pt.y < spotlight.midY ? size : -size
                    let angle = NSBezierPath()
                    angle.lineWidth = 3.5 * unit
                    angle.lineCapStyle = .round
                    angle.lineJoinStyle = .round
                    angle.move(to: pt + CGPoint(x: dx, y: 0))
                    angle.line(to: pt)
                    angle.line(to: pt + CGPoint(x: 0, y: dy))
                    accent.setStroke()
                    angle.stroke()
                }
            }
            if draggingRadius {
                stroke(spotlight.insetBy(dx: 1, dy: 1), .white, 1.5, corner)
            }
        }
        if !hasSelection && bounds.contains(cursorPoint) {
            if prefs.flag("cross", true) {
                let lines = NSBezierPath()
                lines.move(to: CGPoint(x: 0, y: cursorPoint.y))
                lines.line(to: CGPoint(x: bounds.width, y: cursorPoint.y))
                lines.move(to: CGPoint(x: cursorPoint.x, y: 0))
                lines.line(to: CGPoint(x: cursorPoint.x, y: bounds.height))
                NSColor.white.withAlphaComponent(0.65).setStroke()
                lines.lineWidth = 0.65
                lines.stroke()
            }
        }
    }
    lazy var checkerboard = NSImage(size: CGSize(width: 16, height: 16), flipped: false) { r in
        fill(r, .gray)
        fill(CGRect(x: 0, y: 0, width: 8, height: 8), .lightGray)
        fill(CGRect(x: 8, y: 8, width: 8, height: 8), .lightGray)
        return true
    }
    func revision(merging: Bool = false) -> Revision {
        Revision(
            marks: marks, output: canvasOutput, merged: merging ? source : nil,
            arranged: merging ? arrangement : nil, frame: frameOfImage,
            translation: merging ? inlineImage : nil, showTranslation: showInline, crop: selection)
    }
    func checkpoint(merging: Bool = false) {
        undoList.append(revision(merging: merging))
        if undoList.count > 80 { undoList.removeFirst() }
        if merging {
            // Merging and rearranging can retain large source bitmaps. Keep the newest edit undoable.
            var pixels = 0
            for i in undoList.indices.reversed() {
                guard let image = undoList[i].merged else { continue }
                pixels += image.width * image.height + (undoList[i].arranged?.pixelCount ?? 0)
                if pixels > 150_000_000 && i != undoList.count - 1 {
                    undoList.removeFirst(i + 1)
                    break
                }
            }
        }
        redoList = []
    }
    func editorBounds(for image: CGImage) -> CGRect {
        let ratio = min(
            1 / screen.backingScaleFactor, (bounds.width - 80) / CGFloat(image.width),
            (bounds.height - 206) / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * ratio, height: CGFloat(image.height) * ratio)
        return CGRect(
            x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2 + 26, width: size.width,
            height: size.height)
    }
    func arrangeImages(pasting: Bool = false) {
        guard editing, inlineTask == nil, retouchTask == nil, selection == frameOfImage else {
            engine.tip("请先恢复原图范围并等待处理完成")
            return
        }
        completeText()
        let sheet = ImageLayoutDialog(arrangement ?? ImageLayout(base: source))
        if pasting { sheet.paste() }
        guard sheet.dialog.runModal() == .alertFirstButtonReturn else { return }
        if !applyArrangement(sheet.preview.layoutModel) { engine.tip("画布尺寸超限，未更改排版") }
    }
    @discardableResult func applyArrangement(_ value: ImageLayout) -> Bool {
        guard editing, selection == frameOfImage, let bitmap = value.rendered() else { return false }
        let oldPage = arrangement?.page ?? CGRect(origin: .zero, size: source.dimensions)
        let oldFrame = frameOfImage
        let oldScale = scale
        let next = editorBounds(for: bitmap)
        guard next.width >= 2 && next.height >= 2 else { return false }
        let sourceOrigin = oldFrame.origin + (value.page.origin - oldPage.origin).scaled(1 / oldScale)
        let expanded = CGRect(
            origin: sourceOrigin,
            size: CGSize(width: value.page.width / oldScale, height: value.page.height / oldScale))
        checkpoint(merging: true)
        clearInline()
        source = bitmap
        arrangement = value.items.isEmpty ? nil : value
        frameOfImage = next
        if expanded != next { install(marks, from: expanded, crop: expanded) }
        selection = next
        viewport = EditorViewport()
        zoomControls?.update(self)
        choose(nil)
        return true
    }
    func configureCanvas() {
        guard editing, hasSelection, inlineTask == nil, retouchTask == nil else { return }
        completeText()
        guard let content = contentImage() else { return }
        let sheet = CanvasDialog(content, output: canvasOutput)
        guard sheet.dialog.runModal() == .alertFirstButtonReturn, let value = sheet.output else { return }
        checkpoint()
        canvasOutput = value
        bars()
        needsLayout = true
    }
    func mergeAnnotations() {
        guard editing, selection == frameOfImage, retouchTask == nil, inlineTask == nil else { return }
        completeText()
        guard !marks.isEmpty || showInline || arrangement != nil, let flattened = contentImage(),
            flattened.dimensions == source.dimensions
        else { return }
        checkpoint(merging: true)
        source = flattened
        arrangement = nil
        clearInline()
        marks = []
        nextNumber = 1
        choose(nil)
    }
    func undo(_ redo: Bool = false) {
        abandonRetouch()
        guard let restore = redo ? redoList.popLast() : undoList.popLast() else { return }
        let previous = revision(merging: restore.merged != nil)
        if redo { undoList.append(previous) } else { redoList.append(previous) }
        marks = restore.marks
        canvasOutput = restore.output
        if let merged = restore.merged {
            clearInline()
            source = merged
            arrangement = restore.arranged
            if frameOfImage != restore.frame {
                frameOfImage = restore.frame
                viewport = EditorViewport()
                zoomControls?.update(self)
                selection = restore.crop
            }
            if selection == restore.crop {
                inlineImage = restore.translation
                showInline = restore.showTranslation
            }
        }
        needsLayout = true
        nextNumber = (marks.filter { $0.tool == .number }.compactMap { Int($0.text) }.last ?? 0) + 1
        current = nil
        needsDisplay = true
        bars()
    }
    func hideBars() {
        resetHint()
        toolbar?.removeFromSuperview()
        palette?.removeFromSuperview()
        toolbar = nil
        palette = nil
    }
    func choose(_ selected: Tool?) {
        abandonRetouch()
        current = nil
        tool = tool == selected ? nil : selected
        if let tool { loadStyle(for: tool) }
        bars()
        needsDisplay = true
    }
    func applyStyle() {
        if let activeTool { styles[activeTool] = (tint, thickness, alpha) }
        if let i = current, marks.indices.contains(i) {
            checkpoint()
            marks[i].color = tint
            marks[i].width = thickness
            marks[i].solid = solid
            marks[i].variant = variant
            marks[i].family = selectedFamily
            marks[i].styleColor = styleColor
            if marks[i].tool == .arrow && variant != "可弯箭头" {
                marks[i].points = [marks[i].start, marks[i].end]
            }
            marks[i].opacity = alpha
            marks[i].constrainCaption(to: selection)
        }
        needsDisplay = true
        bars()
    }
    func addMark(_ kind: Tool, at pt: CGPoint, text: String = "") {
        checkpoint()
        marks.append(
            Mark(
                tool: kind, points: [pt], color: tint, width: thickness, opacity: alpha, text: text,
                solid: solid, variant: variant, family: selectedFamily, styleColor: styleColor))
        current = nil
    }
    func use(_ index: Int) {
        if liveInk && index == 26 {
            engine.recorder.endInk()
            return
        }
        guard supports(index) else { return }
        // GIF saves a return image. Inline translation and retouch tools read the selected pixels.
        if index == 16 || index == 20 || Tool(rawValue: index)?.retouches == true {
            if deferUntilWindowReady({ $0.use(index) }) { return }
        }
        if let kind = Tool(rawValue: index) {
            choose(kind)
            if tool == .cutout && !stitched && !marks.contains(where: { $0.subject != nil }) {
                processPatch(.cutout, in: selection, automatic: true)
            }
            return
        }
        switch index {
        case 23: undo()
        case 24: undo(true)
        case 25: finish("saveAs")
        case 26: engine.closeOverlays()
        case 27: finish("save")
        case 28: finish("copy")
        case 29: finish("updatePin")
        case 11: finish("pin")
        case 12: finish("ocr")
        case 13: finish("long")
        case 14: finish("wide")
        case 16: prepareGIF()
        case 17: configureWatermark()
        case 20: toggleInline()
        case 21:
            checkpoint()
            marks = []
            nextNumber = 1
            current = nil
            needsDisplay = true
            bars()
        default: break
        }
    }
    override func magnify(with event: NSEvent) {
        if editing {
            changeViewport(zoom: viewport.zoom * (1 + event.magnification), anchor: event.locationInWindow)
        } else {
            super.magnify(with: event)
        }
    }
    override func smartMagnify(with event: NSEvent) {
        guard editing else {
            super.smartMagnify(with: event)
            return
        }
        changeViewport(zoom: viewport.zoom > 1 ? 1 : max(2, actualZoom), anchor: event.locationInWindow)
    }
    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseExited(with event: NSEvent) {
        resetElement()
        resetHint()
    }
    override func mouseMoved(with event: NSEvent) {
        focus(onHover: true)
        cursorPoint = viewport.inCanvas(event.locationInWindow)
        if !liveInk { updateHint() }
        if !hasSelection {
            hover = windowAt(cursorPoint)
            updateElement(event.modifierFlags)
            needsDisplay = true
        }
        if draggingRadius || (hasSelection && !radiusTrack.isEmpty && radiusTrack.contains(cursorPoint)) {
            NSCursor.pointingHand.set()
            return
        }
        if textEditor?.frame.contains(event.locationInWindow) == true {
            NSCursor.iBeam.set()
            return
        }
        if (!liveInk && toolbar?.frame.contains(event.locationInWindow) == true)
            || (!liveInk && palette?.frame.contains(event.locationInWindow) == true)
            || zoomControls?.frame.contains(event.locationInWindow) == true
        {
            NSCursor.arrow.set()
        } else if let i = selection.knobs.firstIndex(where: { ($0 - cursorPoint).length < 7 / viewport.zoom }
        ), hasSelection {
            (i % 4 == 1 ? NSCursor.resizeUpDown : NSCursor.resizeLeftRight).set()
        } else if draggableMark(at: cursorPoint) != nil
            || (hasSelection && selection.contains(cursorPoint) && tool == nil)
        {
            NSCursor.openHand.set()
        } else {
            NSCursor.crosshair.set()
        }
    }
    override func mouseDown(with e: NSEvent) {
        focus()
        dragRecorded = false
        if let editor = textEditor {
            let point = viewport.inCanvas(e.locationInWindow)
            if editor.isCaption, let i = editor.existing, draggableMark(at: point) == i {
                anchor = point
                cursorPoint = point
                drag = .mark(i, marks[i], captionOnly: marks[i].hitsCaption(point))
                if window?.isVisible == true { NSCursor.closedHand.set() }
                return
            }
            completeText()
            // A press outside the field can grab a mark or place the next step immediately.
            if draggableMark(at: point) == nil
                && !(editor.isCaption && tool == .number && selection.contains(point))
            {
                return
            }
        }
        guard retouchTask == nil else { return }
        panel?.makeFirstResponder(self)
        anchor = viewport.inCanvas(e.locationInWindow)
        cursorPoint = anchor
        original = selection
        pressedElement =
            e.modifierFlags.contains(.option) && !e.modifierFlags.contains(.shift)
                && elementFrame?.contains(anchor) == true ? elementFrame : nil
        resetElement()
        if mode == "color" {
            takeColor("h")
            return
        }
        if hasSelection, let hud, !hud.size.isHidden,
            hud.dimensions.frame.offsetBy(dx: hud.size.frame.minX, dy: hud.size.frame.minY).contains(
                e.locationInWindow)
        {
            editSize()
            return
        }
        if hasSelection && !radiusTrack.isEmpty && radiusTrack.insetBy(dx: -6, dy: -4).contains(anchor) {
            let ratio = min(1, corner / max(1, min(100, selection.width / 2, selection.height / 2)))
            let offset = anchor.x - (radiusTrack.minX + ratio * radiusTrack.width)
            sliderOffset = abs(offset) <= 8 ? offset : 0
            draggingRadius = true
            setCorner(anchor)
            return
        }
        hideBars()
        defer { needsDisplay = true }
        if !liveInk, hasSelection,
            let i = selection.knobs.firstIndex(where: { ($0 - anchor).length <= 7 / viewport.zoom })
        {
            drag = .resize(i)
            return
        }
        if hasSelection && selection.contains(anchor) {
            if let tool, tool.retouches {
                drag = .retouch(tool)
                retouchRect = CGRect(origin: anchor, size: .zero)
                return
            }
            if let i = current, marks.indices.contains(i), let handle = marks[i].bendHandle,
                (handle - anchor).length <= 9 / viewport.zoom
            {
                drag = .bend(i, handle - anchor)
                return
            }
            if let i = current, marks.indices.contains(i),
                let knob = marks[i].area.insetBy(dx: -4 / viewport.zoom, dy: -4 / viewport.zoom).knobs
                    .firstIndex(where: {
                        ($0 - anchor).length < 3.5 / viewport.zoom
                    })
            {
                drag = .deform(i, knob, marks[i])
                return
            }
            if let i = draggableMark(at: anchor) {
                let mark = marks[i]
                current = i
                variant = mark.variant
                selectedFamily = mark.family
                styleColor = mark.styleColor
                tint = mark.color
                thickness = mark.width
                solid = mark.solid
                alpha = mark.opacity
                drag = .mark(i, mark, captionOnly: mark.hitsCaption(anchor))
                if window?.isVisible == true { NSCursor.closedHand.set() }
                return
            }
            if !liveInk && e.clickCount == 2 && prefs.flag("doubleCopy", true) && tool == nil {
                let commands = [
                    "保存至本地": "save", "另存为": "saveAs", "贴图": "pin", "打开编辑器": "edit", "保存至本地和剪贴板": "both",
                ]
                if !recording && prefs.text("doubleAction") == "打开编辑器" {
                    if editing { bars() } else { openEditor() }
                } else {
                    finish(recording ? mode : commands[prefs.text("doubleAction")] ?? confirmAction)
                }
                return
            }
            if let kind = tool {
                if let i = current, marks.indices.contains(i), marks[i].tool != kind { loadStyle(for: kind) }
                if kind == .text {
                    beginText(at: anchor)
                    return
                }
                if kind == .number {
                    addMark(kind, at: anchor, text: String(nextNumber))
                    nextNumber = min(9999, nextNumber + 1)
                    let index = marks.count - 1
                    current = index
                    beginText(at: anchor, replacing: index, initialStep: true)
                    // A single press-drag can place the step before typing.
                    if textEditor != nil { drag = .mark(index, marks[index], captionOnly: false) }
                    return
                }
                addMark(kind, at: anchor)
                drag = .paint
                return
            }
            current = nil
            drag = liveInk ? .none : .move
            return
        }
        if editing && !frameOfImage.contains(anchor) {
            bars()
            return
        }
        current = nil
        tool = nil
        windowLayer = nil
        selectedWindow = nil
        selection = .zero
        drag = .select
    }
    override func mouseDragged(with e: NSEvent) {
        if draggingRadius {
            setCorner(e.locationInWindow)
            return
        }
        cursorPoint = viewport.inCanvas(e.locationInWindow).clamped(to: frameOfImage)
        let delta = cursorPoint - anchor
        switch drag {
        case .retouch: retouchRect = anchor.rect(to: cursorPoint.clamped(to: selection))
        case .select: selection = selectionRect(cursorPoint)
        case .resize(let i): selection = original.resizing(at: i, to: cursorPoint).intersection(frameOfImage)
        case .move: selection = original.offsetBy(dx: delta.x, dy: delta.y).bounded(frameOfImage)
        case .bend(let i, let offset):
            guard marks.indices.contains(i), trackChange(delta) else { return }
            marks[i].setBend((cursorPoint + offset).clamped(to: selection))
        case .mark(let i, let before, let captionOnly):
            guard marks.indices.contains(i), trackChange(delta) else { return }
            var moved = before
            if captionOnly, let box = before.captionBox {
                let target = box.offsetBy(dx: delta.x, dy: delta.y).bounded(selection)
                moved.points[1] = before.end + (target.origin - box.origin)
            } else {
                let box = before.occupiedBounds
                var translation = delta
                if selection.contains(box) {
                    translation =
                        box.offsetBy(dx: delta.x, dy: delta.y).bounded(selection).origin - box.origin
                }
                moved.move(translation)
            }
            marks[i] = moved
            if textEditor?.existing == i { textEditor?.fit() }
        case .deform(let i, let k, let before):
            guard marks.indices.contains(i), trackChange(delta) else { return }
            let old = before.area
            let new = old.resizing(at: k, to: cursorPoint.clamped(to: selection))
            if before.tool == .number || before.tool == .text {
                thickness = max(1, min(64, before.width * new.height / max(1, old.height)))
                marks[i].width = thickness
                marks[i].constrainCaption(to: selection)
            } else {
                marks[i].points = before.points.map { point in
                    let x = (point.x - old.minX) / max(0.01, old.width)
                    let y = (point.y - old.minY) / max(0.01, old.height)
                    return CGPoint(x: new.minX + x * new.width, y: new.minY + y * new.height)
                }
            }
        case .paint:
            guard let i = marks.indices.last else { return }
            if tool == .pen {
                marks[i].points.append(cursorPoint)
            } else {
                var pt = cursorPoint
                if tool == .measure && !e.modifierFlags.intersection([.shift, .option]).isEmpty {
                    let step = CGFloat.pi / (e.modifierFlags.contains(.shift) ? 4 : 12)
                    let angle = (atan2(delta.y, delta.x) / step).rounded() * step
                    pt = anchor + CGPoint(x: cos(angle) * delta.length, y: sin(angle) * delta.length)
                } else if e.modifierFlags.contains(.shift)
                    || (prefs.flag("lineSnap") != e.modifierFlags.contains(.command))
                {
                    if tool == .arrow || tool == .line {
                        let a = (atan2(delta.y, delta.x) * 4 / .pi).rounded() * .pi / 4
                        pt = anchor + CGPoint(x: cos(a) * delta.length, y: sin(a) * delta.length)
                    } else if e.modifierFlags.contains(.shift) {
                        let s = max(abs(delta.x), abs(delta.y))
                        pt = anchor + CGPoint(x: delta.x < 0 ? -s : s, y: delta.y < 0 ? -s : s)
                    }
                }
                marks[i].points = [anchor, pt.clamped(to: selection)]
            }
        case .none: break
        }
        needsDisplay = true
    }
    override func mouseUp(with e: NSEvent) {
        if let editor = textEditor {
            if case .mark = drag {
                drag = .none
                if window?.isVisible == true { NSCursor.openHand.set() }
                if window?.firstResponder !== editor { window?.makeFirstResponder(editor) }
            }
            return
        }
        if draggingRadius {
            draggingRadius = false
            setCorner(e.locationInWindow)
            return
        }
        let previous = drag
        if case .mark(let i, let before, _) = previous {
            if window?.isVisible == true { NSCursor.openHand.set() }
            let editAfterMove = dragRecorded && before.tool == .number
            let doubleClick = !dragRecorded && e.clickCount == 2 && (before.tool == .text || before.tool == .number)
            if marks.indices.contains(i), editAfterMove || doubleClick {
                beginText(at: marks[i].start, replacing: i)
                return
            }
        }
        drag = .none
        defer { needsDisplay = true }
        if case .retouch(let kind) = previous, let region = retouchRect {
            retouchRect = nil
            processPatch(kind, in: region)
            return
        }
        if case .select = previous {
            defer { pressedElement = nil }
            if !hasSelection, let pressedElement {
                selectElement(pressedElement)
                return
            }
            if !hasSelection && !editing,
                let win =
                    (hover.flatMap { screen.localRect($0.frame).contains(anchor) ? $0 : nil }
                        ?? windowAt(anchor))
            {
                if e.modifierFlags.contains(.shift) {
                    if let i = engine.selectedWindows.firstIndex(where: { $0.windowID == win.windowID }) {
                        engine.selectedWindows.remove(at: i)
                    } else {
                        engine.selectedWindows.append(win)
                    }
                    return
                }
                engine.selectWindows([win], using: self, quick: false)
                return
            }
            if !hasSelection {
                selection = original
                bars()
                return
            }
            afterSelection()
            return
        }
        if case .paint = previous, let mark = marks.last, mark.tool != .pen && mark.points.count < 2 {
            marks.removeLast()
            _ = undoList.popLast()
        }
        if case .paint = previous, marks.last?.bendHandle != nil { current = marks.indices.last }
        if hasSelection { bars() }
    }
    override func scrollWheel(with e: NSEvent) {
        guard textEditor == nil else { return }
        if editorScroll(e) { return }
        if !hasSelection && !editing && mode != "color" {
            guard abs(e.scrollingDeltaY) > 0.1,
                e.timestamp - scrollStamp > (e.hasPreciseScrollingDeltas ? 0.14 : 0.03)
            else { return }
            scrollStamp = e.timestamp
            cycleWindow(e.scrollingDeltaY > 0 ? -1 : 1)
            updateElement(e.modifierFlags)
            return
        }
        guard hasSelection, tool?.retouches != true, tool != nil || current != nil else { return }
        let step = max(-2, min(2, e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 0.055 : 0.75)))
        if let i = current, marks.indices.contains(i) {
            if e.timestamp - scrollStamp > 0.45 { checkpoint() }
            scrollStamp = e.timestamp
            if marks[i].tool == .number && marks[i].area.contains(viewport.inCanvas(e.locationInWindow))
                && step != 0
            {
                let n = max(1, min(9999, (Int(marks[i].text) ?? 1) + (step > 0 ? 1 : -1)))
                marks[i].text = String(n)
                nextNumber = n + 1
            } else if marks[i].hit(viewport.inCanvas(e.locationInWindow)) {
                alpha = min(1, max(0.08, alpha + step * 0.12))
                marks[i].opacity = alpha
            } else {
                thickness = max(1, min(64, thickness + step))
                marks[i].width = thickness
                marks[i].constrainCaption(to: selection)
            }
        } else {
            thickness = max(1, min(64, thickness + step))
        }
        needsDisplay = true
        if let activeTool { styles[activeTool] = (tint, thickness, alpha) }
        if e.phase == .ended || !e.hasPreciseScrollingDeltas { bars() }
    }
    override func rightMouseDown(with e: NSEvent) {
        if gifReturn != nil {
            backFromGIF()
            return
        }
        if mode == "gif" {
            engine.closeOverlays()
            return
        }
        if liveInk {
            use(21)
            return
        }
        if prefs.flag("rightExit", true) {
            engine.closeOverlays()
        } else if hasSelection {
            more()
        } else {
            engine.closeOverlays()
        }
    }
    override func flagsChanged(with e: NSEvent) {
        if liveInk || textEditor != nil { return }
        if !hasSelection { updateElement(e.modifierFlags) }
        if !e.modifierFlags.contains(.shift), !engine.selectedWindows.isEmpty {
            engine.selectWindows(engine.selectedWindows, using: self, quick: false)
            return
        }
        let modifier: NSEvent.ModifierFlags =
            ["Command": .command, "Shift": .shift, "Control": .control][prefs.text("doubleModifier")]
            ?? .option
        let alt = e.modifierFlags.contains(modifier)
        if alt && !optionDown && hasSelection && !recording && prefs.flag("doubleOption", true) {
            if lastAlt > 0 && e.timestamp - lastAlt < 0.4 { finish("preview") }
            lastAlt = e.timestamp
        }
        optionDown = alt
    }
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        if textEditor != nil || (window?.firstResponder is NSTextView) {
            return super.performKeyEquivalent(with: e)
        }
        if e.modifierFlags.contains(.command), let k = e.charactersIgnoringModifiers?.lowercased(),
            ["z", "s", "c", "a", "y"].contains(k) || (editing && (k == "v" || EditorZoom.shortcuts[k] != nil))
        {
            keyDown(with: e)
            return true
        }
        return super.performKeyEquivalent(with: e)
    }
    override func keyDown(with e: NSEvent) {
        let key = e.charactersIgnoringModifiers?.lowercased() ?? ""
        let cmd = e.modifierFlags.contains(.command)
        let shift = e.modifierFlags.contains(.shift)
        if cmd && editing && key == "v" {
            arrangeImages(pasting: true)
            return
        }
        if cmd && editing, let action = EditorZoom.shortcuts[key] {
            adjustView(action)
            return
        }
        if e.keyCode == 53 {
            if gifReturn != nil {
                backFromGIF()
                return
            }
            if liveInk {
                engine.recorder.endInk()
                return
            }
            if tool?.retouches == true {
                choose(nil)
                return
            }
            engine.closeOverlays()
            return
        }
        if mode == "gif", hasSelection, case .none = drag {
            if e.keyCode == 36 || e.keyCode == 76 || key == " " {
                finish("gif")
                return
            }
            if key == "f" || (cmd && key == "a") {
                select(frameOfImage)
                bars()
                return
            }
            if !(123...126).contains(e.keyCode) { return }
        }
        if cmd && (key == "z" || key == "y") {
            undo(shift || key == "y")
            return
        }
        if !cmd && changeAspect(key) { return }
        if cmd && key == "a" {
            select(frameOfImage)
            bars()
            return
        }
        if !hasSelection {
            if ["h", "z", "r"].contains(key) {
                takeColor(key)
            } else if key == "f" {
                select(frameOfImage)
                afterSelection()
            } else if key == "d" {
                guard let rect = savedSelection else {
                    engine.tip("上次选区不可用，请重新框选区域")
                    return
                }
                select(rect)
                afterSelection()
            } else if [36, 76].contains(e.keyCode), let elementFrame {
                selectElement(elementFrame)
            } else if [36, 76].contains(e.keyCode), let win = hover {
                engine.selectWindows([win], using: self, quick: false)
            }
            return
        }
        if e.keyCode == 36 || e.keyCode == 76 || (cmd && key == "c") {
            finish(recording ? mode : cmd ? "copy" : confirmAction)
            return
        }
        if editing && cmd && shift && key == "s" {
            saveProject()
            return
        }
        if key == " " || (cmd && key == "s") {
            finish(recording ? mode : (cmd ? "saveAs" : "save"))
            return
        }
        if [51, 117].contains(e.keyCode) {
            if let i = current, marks.indices.contains(i) {
                checkpoint()
                marks.remove(at: i)
                nextNumber = (marks.filter { $0.tool == .number }.compactMap { Int($0.text) }.last ?? 0) + 1
                current = nil
                bars()
                needsDisplay = true
            } else {
                undo()
            }
            return
        }
        if (123...126).contains(e.keyCode) {
            let d: CGFloat = shift ? 10 : 1
            let delta = CGPoint(
                x: e.keyCode == 123 ? -d : e.keyCode == 124 ? d : 0,
                y: e.keyCode == 125 ? -d : e.keyCode == 126 ? d : 0)
            if let i = current, marks.indices.contains(i) {
                checkpoint()
                marks[i].move(delta)
            } else if liveInk {
                return
            } else if e.modifierFlags.contains(.option) {
                selection = selection.resizing(at: 2, to: selection.knobs[2] + delta).intersection(
                    frameOfImage)
            } else {
                selection = selection.offsetBy(dx: delta.x, dy: delta.y).bounded(frameOfImage)
            }
            needsDisplay = true
            bars()
            return
        }
        if !key.isEmpty && !recording, let i = (0...22).first(where: { prefs.text("tool_\($0)") == key }) {
            use(i)
        }
    }
}
