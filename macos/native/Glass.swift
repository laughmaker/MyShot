import AppKit

/// The app and the NSH window share the user's display preferences. No setting is written.
struct DisplayOptions: Equatable {
    let solid: Bool
    let contrast: Bool
    let still: Bool

    static var current: Self {
        let workspace = NSWorkspace.shared
        return Self(
            solid: workspace.accessibilityDisplayShouldReduceTransparency,
            contrast: workspace.accessibilityDisplayShouldIncreaseContrast,
            still: workspace.accessibilityDisplayShouldReduceMotion)
    }
    var flags: [String: Bool] {
        let glass: Bool
        if #available(macOS 26, *) { glass = true } else { glass = false }
        return ["solid": solid, "contrast": contrast, "still": still, "glass": glass]
    }
}

/// The controls live in the same view through a change of material, including an in-progress edit.
class GlassSurface: NSView {
    let content = NSView()
    let radius: CGFloat
    let interactive: Bool
    let floating: Bool
    private(set) var effect: NSView?
    private var options: DisplayOptions?

    init(frame: CGRect, radius: CGFloat, interactive: Bool = true, floating: Bool = false) {
        self.radius = radius
        self.interactive = interactive
        self.floating = floating
        super.init(frame: frame)
        content.autoresizingMask = [.width, .height]
        rebuild(.current)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(optionsChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func optionsChanged() { rebuild(.current) }
    func rebuild(_ next: DisplayOptions) {
        guard options != next else { return }
        if #available(macOS 26, *), !next.solid, !next.contrast, let glass = effect as? NSGlassEffectView {
            if #available(macOS 27, *) { glass.effectIsInteractive = interactive && !next.still }
            options = next
            return
        }
        let responder = window?.firstResponder as? NSView
        let restore = responder?.isDescendant(of: content) == true
        let editor = responder as? NSTextView
        let field = editor?.delegate as? NSTextField
        let selection = editor?.selectedRange()
        options = next
        if #available(macOS 26, *), let glass = effect as? NSGlassEffectView { glass.contentView = nil }
        content.removeFromSuperview()
        effect?.removeFromSuperview()
        // NSGlassEffectView turns off autoresizing-mask translation on its content.
        // Restore it before reparenting or trailing controls can collapse to x < 0.
        content.translatesAutoresizingMaskIntoConstraints = true
        content.autoresizingMask = [.width, .height]
        content.frame = bounds
        let host: NSView
        if next.solid || next.contrast {
            host = NSView(frame: bounds)
            host.addSubview(content)
        } else if #available(macOS 26, *) {
            let glass = NSGlassEffectView(frame: bounds)
            glass.style = .regular
            glass.cornerRadius = radius
            if #available(macOS 27, *) { glass.effectIsInteractive = interactive && !next.still }
            glass.contentView = content
            host = glass
        } else {
            let backdrop = NSVisualEffectView(frame: bounds)
            backdrop.state = .active
            backdrop.blendingMode = floating ? .behindWindow : .withinWindow
            backdrop.material = .popover
            backdrop.addSubview(content)
            host = backdrop
        }
        host.autoresizingMask = [.width, .height]
        if next.solid || next.contrast || host is NSVisualEffectView {
            host.wantsLayer = true
            host.layer?.cornerRadius = radius
            host.layer?.cornerCurve = .continuous
            host.layer?.masksToBounds = true
        }
        addSubview(host)
        effect = host
        updateColors()
        if let field, field.isDescendant(of: content), let selection, window?.makeFirstResponder(field) == true {
            field.currentEditor()?.selectedRange = NSIntersectionRange(
                selection, NSRange(location: 0, length: (field.stringValue as NSString).length))
        } else if restore, let responder {
            window?.makeFirstResponder(responder)
        }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }
    private func updateColors() {
        guard let options, let layer = effect?.layer else { return }
        let opaque = options.solid || options.contrast
        guard opaque || effect is NSVisualEffectView else { return }
        if opaque { layer.backgroundColor = NSColor.windowBackgroundColor.cgColor }
        layer.borderWidth = options.contrast ? 1.5 : opaque || effect is NSVisualEffectView ? 0.75 : 0
        layer.borderColor = (options.contrast ? NSColor.labelColor : .separatorColor).cgColor
    }
    override var mouseDownCanMoveWindow: Bool { floating }
    override func hitTest(_ point: NSPoint) -> NSView? { interactive ? super.hitTest(point) : nil }
}

extension NSView {
    var controls: NSView { (self as? GlassSurface)?.content ?? self }
    func capsule(_ frame: CGRect, radius: CGFloat? = nil) -> GlassSurface {
        let bar = GlassSurface(frame: frame, radius: radius ?? frame.height / 2)
        addSubview(bar)
        return bar
    }
}

extension ActionButton {
    func useGlassBezel() {
        if #available(macOS 26, *) { bezelStyle = .glass }
    }
    func textAction(primary: Bool = false) {
        imageHugsTitle = true
        isBordered = false
        tracksHighlight = true
        emphasized = primary
        let color = primary ? NSColor.white : .labelColor
        contentTintColor = color
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .foregroundColor: color,
                .font: NSFont.systemFont(ofSize: 13, weight: primary ? .semibold : .medium),
            ])
    }
    func tool(_ label: String, selected: Bool = false, primary: Bool = false) {
        isBordered = false
        imageScaling = .scaleProportionallyDown
        imagePosition = .imageOnly
        setAccessibilityLabel(label)
        setAccessibilitySelected(selected)
        emphasized = primary
        chosen = selected
        contentTintColor = primary ? .white : selected ? .controlAccentColor : .labelColor
        tracksHighlight = true
    }
}
