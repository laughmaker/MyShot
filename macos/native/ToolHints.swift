import AppKit

// Keep an alternate glyph on systems that lack a particular symbol.
enum CaptureIcon {
    static func image(_ name: String) -> NSImage? {
        guard NSImage(systemSymbolName: name, accessibilityDescription: nil) == nil else { return nil }
        let replacement = name == "arrow.up.and.down.square" ? "arrow.up.and.down" : "pencil"
        return NSImage(systemSymbolName: replacement, accessibilityDescription: nil)
    }
}

final class ShortcutHint: GlassSurface {
    let name: String
    let binding: String
    init(_ text: String) {
        let parts = text.components(separatedBy: "  ")
        name = parts[0]
        binding = parts.count > 1 ? parts[1] : ""
        let title = NSTextField(labelWithString: name)
        title.font = .systemFont(ofSize: 12, weight: .medium)
        title.sizeToFit()
        let key = NSTextField(labelWithString: binding)
        key.font = .systemFont(ofSize: 12, weight: .semibold)
        key.textColor = .secondaryLabelColor
        key.sizeToFit()
        let width = ceil(title.frame.width) + 24 + (binding.isEmpty ? 0 : ceil(key.frame.width) + 8)
        super.init(frame: CGRect(x: 0, y: 0, width: width, height: 32), radius: 16, interactive: false)
        title.frame.origin = CGPoint(x: 12, y: round((32 - title.frame.height) / 2))
        content.addSubview(title)
        if !binding.isEmpty {
            key.frame.origin = CGPoint(x: title.frame.maxX + 8, y: round((32 - key.frame.height) / 2))
            content.addSubview(key)
        }
    }
    required init?(coder: NSCoder) { fatalError() }
}

extension Overlay {
    func resetHint() {
        hintTimer?.invalidate()
        hintTimer = nil
        hintView?.removeFromSuperview()
        hintView = nil
        hoveredButton = nil
    }
    func updateHint() {
        let cursorPoint = viewport.onScreen(self.cursorPoint)
        guard prefs.flag("showTooltip", true), let bar = toolbar, !(bar is VideoControls),
            !(bar is GIFControls),
            bar.frame.contains(cursorPoint),
            let button = bar.controls.subviews.compactMap({ $0 as? NSButton }).first(where: {
                $0.frame.contains(bar.controls.convert(cursorPoint, from: self))
            }),
            let label = button.accessibilityLabel(), button.isEnabled
        else {
            resetHint()
            return
        }
        if button === hoveredButton { return }
        resetHint()
        hoveredButton = button
        let timer = Timer(
            timeInterval: min(3, max(0, (prefs.raw["tipDelay"] as? NSNumber)?.doubleValue ?? 0.5)),
            repeats: false
        ) { [weak self, weak bar, weak button] _ in
            Task { @MainActor in
                guard let self, let bar, let button, button === self.hoveredButton, bar === self.toolbar,
                    self.window != nil
                else { return }
                let hint = ShortcutHint(label)
                let x = bar.frame.minX + button.frame.midX - hint.frame.width / 2
                let upper = self.palette.map { max($0.frame.maxY, bar.frame.maxY) } ?? bar.frame.maxY
                let lower = self.palette.map { min($0.frame.minY, bar.frame.minY) } ?? bar.frame.minY
                let y =
                    upper + hint.frame.height + 14 < self.bounds.height
                    ? upper + 7 : lower - hint.frame.height - 7
                let rect = CGRect(x: x, y: y, width: hint.frame.width, height: hint.frame.height)
                hint.setFrameOrigin(rect.bounded(self.bounds.insetBy(dx: 6, dy: 6)).origin)
                self.hintView = hint
                self.addSubview(hint)
            }
        }
        hintTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
}
