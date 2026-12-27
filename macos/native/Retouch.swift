import AppKit
import Vision

// Local edits are part of the annotation history, so they keep earlier text and shapes editable.
extension Tool {
    var retouches: Bool { self == .erase || self == .repair || self == .cutout }
}

extension Overlay {
    var hasSubject: Bool { marks.contains { $0.subject != nil && $0.subjectVisible } }
    func drawSubjects(preview: Bool) {
        guard hasSubject, let context = NSGraphicsContext.current?.cgContext else { return }
        if preview { fill(selection, NSColor(patternImage: checkerboard)) } else { context.clear(selection) }
        for mark in marks where mark.subjectVisible {
            guard let subject = mark.subject else { continue }
            let r = mark.area
            if mark.opacity < 1, let original = image.section(r, in: frameOfImage) {
                context.saveGState()
                context.setAlpha(1 - mark.opacity)
                context.draw(original, in: r)
                context.restoreGState()
            }
            context.draw(subject, in: r)
        }
    }
    func abandonRetouch() {
        retouchTask?.cancel()
        retouchTask = nil
        retouchRect = nil
        if case .retouch = drag { drag = .none }
    }
    func retouchBar(_ kind: Tool) -> GlassSurface {
        let count = marks.filter { $0.tool == kind }.count
        var entries = [(String, Bool, (Overlay) -> Void)]()
        if kind == .cutout {
            if !stitched {
                entries.append(
                    (
                        count == 0 ? "自动抠图" : "重新识别", true,
                        { $0.processPatch(.cutout, in: $0.selection, automatic: true) }
                    ))
            }
            let visible = hasSubject
            entries.append(
                (
                    visible ? "查看原图" : "显示抠图", count > 0,
                    { view in
                        view.checkpoint()
                        for i in view.marks.indices where view.marks[i].tool == .cutout {
                            view.marks[i].subjectVisible = !visible
                        }
                        view.needsDisplay = true
                        view.bars()
                    }
                ))
            let percent = Int(((marks.last(where: { $0.tool == .cutout })?.opacity ?? 1) * 100).rounded())
            entries.append(("移除程度 \(percent)% ▾", count > 0, { $0.chooseStrength() }))
        } else if kind == .repair {
            entries.append(("自动去水印", true, { $0.processPatch(.repair, in: $0.selection, automatic: true) }))
        } else {
            entries.append(("识别并擦除文字", true, { $0.processPatch(.erase, in: $0.selection, automatic: true) }))
        }
        entries.append(("撤回上一处", count > 0, { $0.removePatches(kind, all: false) }))
        entries.append(("重置", count > 0, { $0.removePatches(kind, all: true) }))
        let busy = retouchTask != nil
        if busy {
            entries = [
                (
                    "取消处理", true,
                    {
                        $0.abandonRetouch()
                        $0.bars()
                    }
                )
            ]
        }
        let message = busy ? "正在处理…" : kind == .cutout ? "拖动框选主体" : kind == .repair ? "框选水印" : "框选要擦除的内容"
        let label = NSTextField(labelWithString: message)
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.textColor = .secondaryLabelColor
        label.sizeToFit()
        var x = ceil(label.frame.width) + 26
        var buttons = [ActionButton]()
        for (title, enabled, action) in entries {
            let button = ActionButton(title) { [weak self] in if let self { action(self) } }
            button.textAction()
            button.setAccessibilityLabel(title)
            button.isEnabled = enabled
            let width = ceil(button.attributedTitle.size().width) + 24
            button.frame = CGRect(x: x, y: 7, width: width, height: 32)
            x += width + 2
            buttons.append(button)
        }
        let surface = GlassSurface(frame: CGRect(x: 0, y: 0, width: x + 8, height: 46), radius: 23)
        label.setFrameOrigin(CGPoint(x: 16, y: round((46 - label.frame.height) / 2)))
        surface.content.addSubview(label)
        for button in buttons { surface.content.addSubview(button) }
        return surface
    }
    func chooseStrength() {
        guard let palette, let last = marks.last(where: { $0.subject != nil }) else { return }
        let menu = NSMenu()
        for percent in [0, 25, 50, 75, 90, 100] {
            let item = menu.addItem(
                withTitle: "\(percent)%", action: #selector(changeStrength(_:)), keyEquivalent: "")
            item.tag = percent
            item.target = self
            item.state = percent == Int((last.opacity * 100).rounded()) ? .on : .off
        }
        menu.popUp(positioning: nil, at: CGPoint(x: palette.bounds.midX, y: -4), in: palette)
    }
    @objc func changeStrength(_ item: NSMenuItem) {
        guard let i = marks.lastIndex(where: { $0.subject != nil }) else { return }
        checkpoint()
        marks[i].opacity = CGFloat(item.tag) / 100
        for j in marks.indices where marks[j].subject != nil { marks[j].subjectVisible = true }
        needsDisplay = true
        bars()
    }
    func removePatches(_ kind: Tool, all: Bool) {
        guard let i = marks.lastIndex(where: { $0.tool == kind }) else { return }
        abandonRetouch()
        checkpoint()
        current = nil
        if all { marks.removeAll { $0.tool == kind } } else { marks.remove(at: i) }
        needsDisplay = true
        bars()
    }
    func commitPatch(_ kind: Tool, rects: [CGRect], subject: CGImage? = nil, replace: Bool = false) {
        guard kind.retouches, !rects.isEmpty, kind != .cutout || subject != nil else { return }
        checkpoint()
        current = nil
        if replace { marks.removeAll { $0.tool == kind } }
        if kind == .cutout {
            for i in marks.indices where marks[i].subject != nil { marks[i].subjectVisible = true }
        }
        for r in rects {
            marks.append(
                Mark(
                    tool: kind, points: [r.origin, CGPoint(x: r.maxX, y: r.maxY)], color: .clear, width: 1,
                    subject: subject))
        }
        needsDisplay = true
        bars()
    }
    func processPatch(_ kind: Tool, in rect: CGRect, automatic: Bool = false) {
        let region = rect.intersection(selection)
        guard kind.retouches, region.width * scale >= 3, region.height * scale >= 3 else {
            bars()
            return
        }
        if kind != .cutout && !automatic {
            commitPatch(kind, rects: [region])
            return
        }
        guard let crop = image.section(region, in: frameOfImage) else {
            bars()
            return
        }
        guard crop.width * crop.height <= 30_000_000 else {
            engine.tip("请缩小选区再试")
            bars()
            return
        }
        if kind == .cutout && (crop.width < 24 || crop.height < 24) {
            engine.tip("请扩大选区，保留主体周围的背景")
            bars()
            return
        }
        abandonRetouch()
        retouchTask = Task { [weak self] in
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    () throws -> (CGImage?, [CGRect]) in
                    if kind == .cutout { return (try VisionTool.subject(crop), [region]) }
                    let lines = try Reading.local(crop, language: nil)
                    let matches = kind == .repair ? RetouchCandidates.repeatedText(lines, photo: crop) : lines
                    let boxes = matches.map { line in
                        let box = line.rect
                        return CGRect(
                            x: region.minX + box.minX * region.width,
                            y: region.minY + box.minY * region.height, width: box.width * region.width,
                            height: box.height * region.height
                        ).insetBy(dx: -1.5, dy: -1.5).intersection(region)
                    }.filter { !$0.isEmpty }
                    return (nil, boxes)
                }.value
                try Task.checkCancellation()
                guard let self else { return }
                self.retouchTask = nil
                guard !result.1.isEmpty else {
                    throw ShotError(kind == .repair ? "未识别到重复的半透明文字，请框选水印" : "未识别到文字，请框选要擦除的内容")
                }
                self.commitPatch(
                    kind, rects: result.1, subject: result.0, replace: kind == .cutout && automatic)
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.retouchTask = nil
                self.bars()
                engine.tip(kind == .cutout ? "未识别到主体，请重新框选并留少量背景" : error.localizedDescription)
            }
        }
        bars()
    }
}

// Conservative automatic mode. Only repeated, low-contrast lettering is considered.
nonisolated enum RetouchCandidates {
    static func repeatedText(_ rows: [TextLine], photo: CGImage) -> [TextLine] {
        let groups = Dictionary(grouping: rows) { $0.text.lowercased().filter { !$0.isWhitespace } }
        let candidates = groups.filter { $0.key.count >= 3 && $0.value.count >= 2 }.flatMap(\.value)
        return candidates.prefix(80).filter { line in
            let rect = VNImageRectForNormalizedRect(line.rect, photo.width, photo.height)
            guard line.rect.height < 0.22,
                let tile = photo.cropping(
                    to: CGRect(
                        x: rect.minX, y: CGFloat(photo.height) - rect.maxY, width: rect.width,
                        height: rect.height)),
                let ctx = CGContext(
                    data: nil, width: 80, height: 24, bitsPerComponent: 8, bytesPerRow: 80,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
                let ptr = ctx.data?.assumingMemoryBound(to: UInt8.self)
            else { return false }
            ctx.draw(tile, in: CGRect(x: 0, y: 0, width: 80, height: 24))
            let samples = UnsafeBufferPointer(start: ptr, count: 80 * 24)
            let contrast = Int(samples.max() ?? 0) - Int(samples.min() ?? 0)
            return contrast >= 8 && contrast < 110
        }
    }
}
