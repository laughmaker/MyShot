import AppKit

// Keep composition and editing inside AppKit so IMEs, paste and undo work while the overlay is active.
final class InlineText: NSTextView {
    weak var owner: Overlay?
    let existing: Int?
    let mark: Mark
    let initialStep: Bool
    var isCaption: Bool { mark.tool == .number }
    private var attrs: [NSAttributedString.Key: Any] { isCaption ? mark.stepAttributes : mark.attrs }
    private(set) var alignLeftOfPin = false
    private(set) var canvasBox = CGRect.zero
    private let storage = NSTextStorage()
    init(_ host: Overlay, at point: CGPoint, replacing index: Int?, initialStep: Bool) {
        self.initialStep = initialStep
        owner = host
        existing = index
        if let index {
            mark = host.marks[index]
        } else {
            mark = Mark(
                tool: .text, points: [point], color: host.tint, width: host.thickness, opacity: host.alpha,
                solid: host.solid, variant: host.variant, family: host.selectedFamily,
                styleColor: host.styleColor)
        }
        // Passing nil to NSTextView's designated initializer creates a view without a text system.
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: 100, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        super.init(
            frame: CGRect(origin: point, size: CGSize(width: 100, height: 36)), textContainer: container)
        isRichText = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isContinuousSpellCheckingEnabled = false
        allowsUndo = true
        drawsBackground = false
        isVerticallyResizable = false
        isHorizontallyResizable = false
        wantsLayer = true
        layer?.borderColor = NSColor.controlAccentColor.cgColor
        layer?.borderWidth = 1
        layer?.cornerRadius = 4
        if mark.solid {
            layer?.backgroundColor = (mark.styleColor ?? mark.color).withAlphaComponent(mark.opacity).cgColor
        }
        font = attrs[.font] as? NSFont
        textColor = attrs[.foregroundColor] as? NSColor
        insertionPointColor = .controlAccentColor
        textContainerInset = CGSize(width: 6, height: 4)
        textContainer?.lineFragmentPadding = 0
        textContainer?.widthTracksTextView = true
        textContainer?.containerSize = CGSize(width: host.selection.width, height: .greatestFiniteMagnitude)
        string = isCaption ? (mark.caption ?? "") : mark.text
        if isCaption {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byCharWrapping
            var attributes = attrs
            attributes[.paragraphStyle] = paragraph
            storage.setAttributes(attributes, range: NSRange(location: 0, length: storage.length))
            typingAttributes = attributes
            layer?.backgroundColor = NSColor.textBackgroundColor.withAlphaComponent(0.86).cgColor
            setAccessibilityLabel("步骤 \(mark.text) 的说明")
            setAccessibilityPlaceholderValue("输入说明")
        } else {
            setAccessibilityLabel("标注文字")
        }
        toolTip = "回车完成，⇧ 回车换行，Esc 取消"
        fit()
    }
    required init?(coder: NSCoder) { fatalError() }
    func fit() {
        guard let owner else { return }
        // The snapshot is the cancel baseline. While dragging, anchor the same text system
        // to the live pin so selection, marked text and the field undo stack survive the move.
        let mark: Mark
        if isCaption, let existing, owner.marks.indices.contains(existing) {
            mark = owner.marks[existing]
        } else {
            mark = self.mark
        }
        var available = owner.selection
        if isCaption {
            let visible = owner.bounds.applying(owner.viewport.transform.inverted()).intersection(available)
            if visible.width >= 24 && visible.height >= 24 { available = visible }
        }
        let sz = ((string.isEmpty ? "字" : string) as NSString).size(withAttributes: attrs)
        var width = min(available.width, max(isCaption ? 118 : 86, ceil(sz.width) + 17))
        var x = mark.start.x - 6
        var center = mark.start.y
        if isCaption {
            let gap = 17 * mark.stepScale
            if let box = mark.captionBox {
                x = box.minX - 5
                center = box.midY
                alignLeftOfPin = box.maxX <= mark.area.minX
                if alignLeftOfPin { x = box.maxX + 5 - width }
            } else {
                let right = available.maxX - mark.area.maxX - gap
                let left = mark.area.minX - available.minX - gap
                alignLeftOfPin = right < 118 && left > right
                let space = alignLeftOfPin ? left : right
                if space >= min(72, width) {
                    width = min(width, space)
                    x = alignLeftOfPin ? mark.area.minX - gap - width : mark.area.maxX + gap
                } else {
                    x = mark.start.x - width / 2
                    center += (available.midY > mark.start.y ? 1 : -1) * (mark.area.height / 2 + 28)
                    alignLeftOfPin = false
                }
            }
        }
        if isCaption {
            let side: NSTextAlignment = alignLeftOfPin ? .right : .left
            if alignment != side { alignment = side }
        }
        let estimate = ((string + "\u{200B}") as NSString).boundingRect(
            with: CGSize(width: max(1, width - 12), height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs)
        let height = min(available.height, max(30, ceil(estimate.height) + 10))
        let point = mark.start
        let top =
            isCaption
            ? center + height / 2
            : (existing == nil ? point.y + (font?.pointSize ?? 18) * 0.65 + 4 : mark.area.maxY + 3)
        canvasBox = CGRect(x: x, y: top - height, width: width, height: height).bounded(available)
        frame = owner.viewport.onScreen(canvasBox)
        if owner.viewport.zoom != 1 { bounds = CGRect(origin: .zero, size: canvasBox.size) }
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if isCaption && string.isEmpty && !hasMarkedText() {
            let hint = "输入说明" as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.secondaryLabelColor,
            ]
            let size = hint.size(withAttributes: attributes)
            if size.width + 16 <= bounds.width {
                hint.draw(
                    at: CGPoint(
                        x: alignLeftOfPin ? bounds.width - size.width - 9 : 9,
                        y: (bounds.height - size.height) / 2), withAttributes: attributes)
            }
        }
    }
    override func didChangeText() {
        super.didChangeText()
        fit()
        needsDisplay = true
        owner?.needsDisplay = true
    }
    override func keyDown(with event: NSEvent) {
        if !hasMarkedText() {
            if event.keyCode == 53 {
                owner?.completeText(cancel: true)
                return
            }
            if event.keyCode == 36 || event.keyCode == 76 {
                if event.modifierFlags.contains(.shift) || event.modifierFlags.contains(.option) {
                    insertNewlineIgnoringFieldEditor(self)
                } else {
                    owner?.completeText()
                }
                return
            }
        }
        super.keyDown(with: event)
    }
    func renderedText() -> String {
        // Retain soft wraps in the flattened annotation, including CJK line breaks.
        guard !string.isEmpty, let manager = layoutManager, let container = textContainer else {
            return string
        }
        manager.ensureLayout(for: container)
        let source = string as NSString
        var breaks = [Int]()
        manager.enumerateLineFragments(forGlyphRange: manager.glyphRange(for: container)) {
            _, _, _, range, _ in
            let start = manager.characterRange(forGlyphRange: range, actualGlyphRange: nil).location
            if start > 0 && start < source.length && ![10, 13].contains(source.character(at: start - 1)) {
                breaks.append(start)
            }
        }
        let result = NSMutableString(string: string)
        for index in breaks.reversed() { result.insert("\n", at: index) }
        return result as String
    }
}

extension Overlay {
    func beginText(at point: CGPoint, replacing index: Int? = nil, initialStep: Bool = false) {
        guard selection.width > 16 && selection.height > 16 else {
            bars()
            return
        }
        hideBars()
        current = nil
        drag = .none
        let editor = InlineText(self, at: point, replacing: index, initialStep: initialStep)
        textEditor = editor
        if editor.isCaption { bars() }
        addSubview(editor)
        window?.makeFirstResponder(editor)
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        needsDisplay = true
    }
    func completeText(cancel: Bool = false) {
        guard let editor = textEditor else { return }
        textEditor = nil
        drag = .none
        let content = editor.renderedText()
        if editor.isCaption, let i = editor.existing, marks.indices.contains(i) {
            current = i
            if !cancel, content != (editor.mark.caption ?? "") {
                // Creating the number and entering its first label are one undoable action.
                if !editor.initialStep { checkpoint() }
                let width = ceil((content as NSString).size(withAttributes: editor.mark.stepAttributes).width)
                let box = editor.canvasBox
                let x = editor.alignLeftOfPin ? box.maxX - 6 - width / 2 : box.minX + 6 + width / 2
                marks[i].placeCaption(content, center: CGPoint(x: x, y: box.midY), within: selection)
            }
        } else if !editor.isCaption && !cancel && content != editor.mark.text {
            var mark = editor.mark
            mark.text = content
            let box = editor.canvasBox
            let target = CGPoint(x: box.minX + 6, y: box.maxY - 4 - mark.area.height / 2)
            mark.points = [target]
            let bounded = mark.area.bounded(selection)
            mark.move(bounded.origin - mark.area.origin)
            if let i = editor.existing, marks.indices.contains(i) {
                checkpoint()
                if content.isEmpty {
                    marks.remove(at: i)
                } else {
                    marks[i] = mark
                    current = i
                }
            } else if !content.isEmpty {
                checkpoint()
                marks.append(mark)
                current = marks.count - 1
            }
        }
        editor.removeFromSuperview()
        window?.makeFirstResponder(self)
        bars()
        needsDisplay = true
    }
}
