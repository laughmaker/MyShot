import AppKit
import UniformTypeIdentifiers

// Output framing is separate from the viewport, crop and editable annotation coordinates.
struct CanvasStyle: Codable, Equatable {
    enum Backdrop: String, Codable, CaseIterable {
        case clear = "透明"
        case solid = "纯色"
        case gradient = "渐变"
        case photo = "自定义壁纸"
    }
    var backdrop = Backdrop.clear
    var top = "D6ECFF", bottom = "B4B3FF"
    var inset = 0, corner = 0, shadow = 0
    var width = 0, height = 0
    var locked = true
    var isValid: Bool {
        [top, bottom].allSatisfy { $0.utf8.count == 6 && $0.allSatisfy(\.isHexDigit) }
            && (0...1024).contains(inset) && (0...1024).contains(corner) && (0...512).contains(shadow)
            && (0...65535).contains(width) && (0...65535).contains(height)
    }
    func size(for input: CGSize) -> CGSize? {
        guard isValid, input.width >= 1, input.height >= 1 else { return nil }
        let padded = CGSize(
            width: input.width + CGFloat(inset * 2), height: input.height + CGFloat(inset * 2))
        let x = width > 0 ? CGFloat(width) / padded.width : 1
        let y = height > 0 ? CGFloat(height) / padded.height : 1
        let factor = width > 0 ? x : y
        let size = CGSize(
            width: (padded.width * (locked ? factor : x)).rounded(),
            height: (padded.height * (locked ? factor : y)).rounded())
        guard size.width >= 1, size.height >= 1, size.width <= 65535, size.height <= 65535,
            size.width * size.height <= 145_000_000
        else { return nil }
        return size
    }
}

struct CanvasOutput {
    var style = CanvasStyle()
    var photo: CGImage?
    func compose(_ image: CGImage, limit: CGFloat? = nil) -> CGImage? {
        guard let target = style.size(for: image.dimensions), style.backdrop != .photo || photo != nil else {
            return nil
        }
        let factor = min(1, (limit ?? max(target.width, target.height)) / max(target.width, target.height))
        let pixels = CGSize(
            width: max(1, (target.width * factor).rounded()),
            height: max(1, (target.height * factor).rounded()))
        if style == CanvasStyle() && pixels == image.dimensions { return image }
        let margin = CGFloat(style.inset)
        let frame = CGRect(origin: .zero, size: image.dimensions).insetBy(dx: -margin, dy: -margin)
        let content = CGRect(origin: .zero, size: image.dimensions)
        return raster(pixels) {
            guard let context = NSGraphicsContext.current?.cgContext else { return }
            context.scaleBy(x: pixels.width / frame.width, y: pixels.height / frame.height)
            context.translateBy(x: margin, y: margin)
            switch style.backdrop {
            case .clear: break
            case .solid: fill(frame, NSColor(code: style.top))
            case .gradient:
                NSGradient(starting: NSColor(code: style.bottom), ending: NSColor(code: style.top))?.draw(
                    in: frame, angle: 60)
            case .photo:
                if let photo {
                    let k = max(frame.width / CGFloat(photo.width), frame.height / CGFloat(photo.height))
                    let w = CGFloat(photo.width) * k
                    let h = CGFloat(photo.height) * k
                    blit(photo, CGRect(x: frame.midX - w / 2, y: frame.midY - h / 2, width: w, height: h))
                }
            }
            let radius = min(CGFloat(style.corner), min(content.width, content.height) / 2)
            let path = NSBezierPath(roundedRect: content, xRadius: radius, yRadius: radius)
            if style.shadow > 0 && margin > 0 {
                context.saveGState()
                let outside = NSBezierPath(rect: frame)
                outside.windingRule = .evenOdd
                outside.append(path)
                outside.addClip()
                let distance = CGFloat(style.shadow)
                context.setShadow(
                    offset: CGSize(width: 0, height: -distance * factor / 3), blur: distance * factor,
                    color: NSColor.black.withAlphaComponent(0.4).cgColor)
                NSColor.black.setFill()
                path.fill()
                context.restoreGState()
            }
            path.addClip()
            blit(image, content)
        }
    }
}

// Background presets store style metadata only. The selected wallpaper is embedded in the project, never linked by file path.
struct Backgrounds {
    var store: UserDefaults = .standard
    private var storageName: String { "editorBackgroundPresets.v1" }
    var styles: [String: CanvasStyle] {
        guard let data = store.data(forKey: storageName),
            let decoded = try? PropertyListDecoder().decode([String: CanvasStyle].self, from: data)
        else { return [:] }
        return decoded.filter { $0.value.isValid && $0.value.backdrop != .photo }
    }
    func update(_ name: String, style: CanvasStyle?) throws {
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...48).contains(label.count) else { throw ShotError("预设名称需要 1 至 48 个字符。") }
        var list = styles
        if var style {
            guard style.isValid, style.backdrop != .photo else { throw ShotError("预设支持透明、纯色和渐变。自定义壁纸随项目保存。") }
            style.width = 0
            style.height = 0
            style.locked = true
            list[label] = style
        } else {
            list[label] = nil
        }
        guard list.count <= 50 else { throw ShotError("最多可存 50 个背景预设。") }
        store.set(try PropertyListEncoder().encode(list), forKey: storageName)
    }
}

final class CanvasDialog: NSObject, NSTextFieldDelegate {
    let bitmap: CGImage
    let dialog = NSAlert()
    let preview = NSImageView()
    let message = NSTextField(labelWithString: "")
    let mode = NSPopUpButton()
    let presets = NSPopUpButton()
    let shelf: Backgrounds
    let top = NSTextField(), bottom = NSTextField(), margin = NSTextField(), radius = NSTextField(),
        shadow = NSTextField()
    let width = NSTextField(), height = NSTextField()
    let locked = NSButton(checkboxWithTitle: "保持比例", target: nil, action: nil)
    let form = NSView(frame: CGRect(x: 0, y: 0, width: 482, height: 387))
    var photo: CGImage?
    var output: CanvasOutput?
    private var preferredWidth = true
    private var delayed: Task<Void, Never>?
    init(_ bitmap: CGImage, output: CanvasOutput, shelf: Backgrounds = Backgrounds()) {
        self.bitmap = bitmap
        self.photo = output.photo
        self.shelf = shelf
        super.init()
        dialog.messageText = "画布与输出尺寸"
        dialog.informativeText = "预览包含当前选区和标注。尺寸单位为像素，留空使用原始尺寸。"
        dialog.addButton(withTitle: "应用")
        dialog.addButton(withTitle: "取消")
        dialog.window.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        func add(_ view: NSView, _ x: Int, _ y: Int, _ w: Int, _ h: Int = 26) {
            view.frame = CGRect(x: x, y: y, width: w, height: h)
            form.addSubview(view)
        }
        func label(_ text: String, _ x: Int, _ y: Int, _ w: Int) {
            add(NSTextField(labelWithString: text), x, y + 3, w, 20)
        }
        func field(_ text: String, _ editor: NSTextField, _ x: Int, _ y: Int, _ w: Int, _ offset: Int = 48) {
            label(text, x, y, offset - 2)
            editor.setAccessibilityLabel(text)
            editor.delegate = self
            editor.bezelStyle = .roundedBezel
            editor.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
            add(editor, x + offset, y, w, 24)
        }
        func button(_ title: String, _ x: Int, _ y: Int, _ w: Int, _ action: @escaping () -> Void) {
            let button = ActionButton(title, action: action)
            add(button, x, y, w, 29)
        }
        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.wantsLayer = true
        preview.layer?.cornerRadius = 10
        preview.layer?.backgroundColor = NSColor.quaternaryLabelColor.cgColor
        add(preview, 1, 242, 480, 144)
        message.alignment = .center
        message.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        add(message, 0, 214, 482, 20)
        mode.addItems(withTitles: CanvasStyle.Backdrop.allCases.map(\.rawValue))
        mode.target = self
        mode.action = #selector(refresh)
        mode.setAccessibilityLabel("画布背景")
        label("背景", 0, 178, 46)
        add(mode, 48, 178, 142)
        button("导入壁纸…", 194, 177, 122) { [weak self] in self?.chooseImage() }
        button("恢复原始尺寸", 333, 177, 149) { [weak self] in self?.restoreSize() }
        field("颜色 #", top, 0, 143, 97, 50)
        field("渐变色 #", bottom, 166, 143, 85, 67)
        button("重置画布", 333, 142, 149) { [weak self] in self?.load(CanvasStyle()) }
        field("边距", margin, 0, 109, 92)
        field("圆角", radius, 166, 109, 92)
        field("阴影", shadow, 332, 109, 96)
        field("宽度", width, 0, 75, 92)
        field("高度", height, 166, 75, 92)
        locked.target = self
        locked.action = #selector(refresh)
        add(locked, 333, 75, 145)
        let line = NSBox()
        line.boxType = .separator
        add(line, 0, 60, 482, 1)
        presets.setAccessibilityLabel("背景预设")
        presets.target = self
        presets.action = #selector(choosePreset)
        add(presets, 0, 17, 182)
        button("存为预设…", 187, 16, 111) { [weak self] in self?.savePreset(new: true) }
        button("更新预设", 300, 16, 95) { [weak self] in self?.savePreset(new: false) }
        button("删除…", 396, 16, 86) { [weak self] in self?.deletePreset() }
        dialog.accessoryView = form
        reloadPresets()
        load(output.style)
    }
    private func load(_ style: CanvasStyle) {
        mode.selectItem(withTitle: style.backdrop.rawValue)
        top.stringValue = style.top
        bottom.stringValue = style.bottom
        margin.integerValue = style.inset
        radius.integerValue = style.corner
        shadow.integerValue = style.shadow
        locked.state = style.locked ? .on : .off
        width.stringValue = style.width > 0 ? String(style.width) : ""
        height.stringValue = style.height > 0 ? String(style.height) : ""
        preferredWidth = style.width > 0 || style.height == 0
        refresh()
    }
    private func restoreSize() {
        width.stringValue = ""
        height.stringValue = ""
        preferredWidth = true
        refresh()
    }
    private func reloadPresets(name: String? = nil) {
        presets.removeAllItems()
        presets.addItem(withTitle: "背景预设")
        presets.addItems(withTitles: shelf.styles.keys.sorted())
        if let name { presets.selectItem(withTitle: name) }
    }
    @objc private func choosePreset() {
        guard presets.indexOfSelectedItem > 0, var style = shelf.styles[presets.titleOfSelectedItem ?? ""]
        else { return }
        style.width = max(0, width.integerValue)
        style.height = max(0, height.integerValue)
        style.locked = locked.state == .on
        load(style)
    }
    private func savePreset(new: Bool) {
        refresh()
        guard let output else { return }
        let name: String
        if new {
            guard let value = inputText("输入背景预设名称", initial: "预设 \(shelf.styles.count + 1)") else { return }
            name = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard shelf.styles[name] == nil && name != "背景预设" else {
                warn("请换一个预设名称，或选择已有预设后点更新。")
                return
            }
        } else {
            guard presets.indexOfSelectedItem > 0, let existing = presets.titleOfSelectedItem else {
                warn("请先选择一个预设。")
                return
            }
            name = existing
        }
        do {
            try shelf.update(name, style: output.style)
            reloadPresets(name: name)
        } catch { warn(error.localizedDescription) }
    }
    private func deletePreset() {
        guard presets.indexOfSelectedItem > 0, let name = presets.titleOfSelectedItem else {
            warn("请先选择一个预设。")
            return
        }
        let ask = NSAlert()
        ask.messageText = "删除背景预设“\(name)”？"
        ask.informativeText = "当前画布和已保存的项目会保留原样。"
        ask.addButton(withTitle: "取消")
        ask.addButton(withTitle: "删除")
        ask.window.level = NSWindow.Level(rawValue: dialog.window.level.rawValue + 1)
        if ask.runModal() == .alertSecondButtonReturn {
            do {
                try shelf.update(name, style: nil)
                reloadPresets()
            } catch { warn(error.localizedDescription) }
        }
    }
    private func chooseImage() {
        let picker = NSOpenPanel()
        picker.level = NSWindow.Level(rawValue: dialog.window.level.rawValue + 1)
        picker.allowedContentTypes = [.image]
        guard picker.runModal() == .OK, let url = picker.url else { return }
        guard let input = CGImageSourceCreateWithURL(url as CFURL, nil),
            let bitmap = CGImageSourceCreateThumbnailAtIndex(
                input, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 4096,
                ] as CFDictionary)
        else {
            warn("无法打开壁纸图片。")
            return
        }
        photo = bitmap
        mode.selectItem(withTitle: CanvasStyle.Backdrop.photo.rawValue)
        if margin.integerValue == 0 { margin.integerValue = 64 }
        refresh()
    }
    func controlTextDidChange(_ note: Notification) {
        if let field = note.object as? NSTextField, field === width || field === height {
            preferredWidth = field === width
            if locked.state == .on { (preferredWidth ? height : width).stringValue = "" }
        }
        delayed?.cancel()
        dialog.buttons.first?.isEnabled = false
        delayed = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
            self?.refresh()
        }
    }
    private func warn(_ message: String) {
        self.message.stringValue = message
        self.message.textColor = .systemRed
    }
    @objc func refresh() {
        delayed?.cancel()
        output = nil
        dialog.buttons.first?.isEnabled = false
        let fill = CanvasStyle.Backdrop(rawValue: mode.titleOfSelectedItem ?? "") ?? .clear
        top.isEnabled = fill == .solid || fill == .gradient
        bottom.isEnabled = fill == .gradient
        let hold = locked.state == .on
        if hold { (preferredWidth ? height : width).stringValue = "" }
        func pixel(_ field: NSTextField) -> Int {
            field.stringValue.isEmpty ? 0 : Int(field.stringValue) ?? -1
        }
        func hex(_ field: NSTextField) -> String {
            field.stringValue.trimmingCharacters(in: CharacterSet(charactersIn: "# ")).uppercased()
        }
        let style = CanvasStyle(
            backdrop: fill, top: top.isEnabled ? hex(top) : "D6ECFF",
            bottom: bottom.isEnabled ? hex(bottom) : "B4B3FF", inset: pixel(margin), corner: pixel(radius),
            shadow: pixel(shadow), width: pixel(width), height: pixel(height), locked: hold)
        guard fill != .photo || photo != nil else {
            warn("请选择一张本地壁纸。")
            return
        }
        guard let size = style.size(for: bitmap.dimensions) else {
            warn("请检查六位十六进制颜色、边距和输出尺寸。")
            return
        }
        width.placeholderString = String(Int(size.width))
        height.placeholderString = String(Int(size.height))
        let candidate = CanvasOutput(style: style, photo: fill == .photo ? photo : nil)
        guard let thumbnail = candidate.compose(bitmap, limit: 960) else {
            warn("无法生成预览。")
            return
        }
        preview.image = NSImage(cgImage: thumbnail, size: thumbnail.dimensions)
        message.textColor = .secondaryLabelColor
        let padding = style.inset == 0 && (style.shadow > 0 || fill != .clear) ? "    增加边距可露出背景或阴影" : ""
        message.stringValue = "输出 \(Int(size.width)) × \(Int(size.height)) px" + padding
        dialog.buttons.first?.isEnabled = true
        output = candidate
    }
}
