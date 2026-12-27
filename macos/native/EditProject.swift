import AppKit
import UniformTypeIdentifiers

// The independent document format never decodes a class archive or follows an external file reference.
struct EditProject: Codable {
    static let type = UTType(exportedAs: "io.github.laughmaker.myshot.project", conformingTo: .data)
    static let invalid = ShotError("无法打开项目。请选择受支持的 MyShot 项目文件。")
    static let limit = 200 * 1024 * 1024
    let version: Int
    let image: Data
    let canvas: CGRect
    let crop: CGRect
    let layers: [Layer]
    let translated: Data?
    let showTranslation: Bool
    let stitched: Bool?
    // Optional additions keep old version-1 documents readable.
    let outputStyle: CanvasStyle?
    let wallpaper: Data?
    struct Arrangement: Codable {
        struct Item: Codable {
            let data: Data
            let frame: CGRect
        }
        let expand: Bool, snapping: Bool
        let items: [Item]
        init(_ model: ImageLayout) throws {
            expand = model.expand
            snapping = model.snapping
            items = try model.items.map { Item(data: try $0.image.encoded("PNG"), frame: $0.frame) }
        }
        func restore(base: CGImage, budget: inout Int) throws -> ImageLayout {
            guard items.count <= 64 else { throw invalid }
            let parts = try items.map {
                ImageLayout.Item(image: try bitmap($0.data, budget: &budget), frame: $0.frame)
            }
            let model = ImageLayout(base: base, items: parts, expand: expand, snapping: snapping)
            guard model.valid else { throw invalid }
            return model
        }
    }
    let arrangement: Arrangement?
    struct Layer: Codable {
        let tool: Int, points: [CGPoint], color: [CGFloat], width: CGFloat, opacity: CGFloat, text: String,
            solid: Bool, variant: String, family: String
        let styleColor: [CGFloat]?, watermark: Watermark?, subject: Data?, visible: Bool
        let caption: String?, stepScale: CGFloat?
        static func channels(_ color: NSColor) -> [CGFloat] {
            let c = color.usingColorSpace(.sRGB) ?? .black
            return [c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent].map {
                max(0, min(1, $0))
            }
        }
        static func ink(_ values: [CGFloat]) throws -> NSColor {
            guard values.count == 4, values.allSatisfy({ (0...1).contains($0) }) else { throw invalid }
            return NSColor(srgbRed: values[0], green: values[1], blue: values[2], alpha: values[3])
        }
        init(_ mark: Mark) throws {
            tool = mark.tool.rawValue
            points = mark.points
            color = Self.channels(mark.color)
            width = mark.width
            opacity = mark.opacity
            text = mark.text
            solid = mark.solid
            variant = mark.variant
            family = mark.family
            styleColor = mark.styleColor.map(Self.channels)
            watermark = mark.watermark
            subject = try mark.subject?.encoded("PNG")
            visible = mark.subjectVisible
            caption = mark.caption
            stepScale = mark.tool == .number && mark.stepScale != 1 ? mark.stepScale : nil
        }
        func decoded(_ budget: inout Int) throws -> Mark {
            guard let kind = Tool(rawValue: tool), !points.isEmpty, points.count <= 250000,
                points.allSatisfy({ abs($0.x) < 100000 && abs($0.y) < 100000 }),
                (0.01...256).contains(width), (0...1).contains(opacity), text.utf8.count <= 250000,
                variant.count <= 80, family.count <= 300,
                (kind == .cutout) == (subject != nil)
            else { throw invalid }
            if let watermark {
                guard kind == .text, Watermark.layouts.contains(watermark.layout),
                    (-90...90).contains(watermark.angle), (12...160).contains(watermark.spacing),
                    text.count <= 256
                else { throw invalid }
            }
            if kind == .number {
                guard let n = Int(text), (1...10000).contains(n), (0.00001...256).contains(stepScale ?? 1),
                    (caption?.utf8.count ?? 0) <= 250000, caption == nil || points.count == 2
                else { throw invalid }
            } else if caption != nil || stepScale != nil {
                throw invalid
            }
            let patch = try subject.map { try bitmap($0, budget: &budget) }
            return Mark(
                tool: kind, points: points, color: try Self.ink(color), width: width, opacity: opacity,
                text: text, solid: solid, variant: variant, family: family,
                styleColor: try styleColor.map(Self.ink), watermark: watermark, subject: patch,
                subjectVisible: visible, caption: caption, stepScale: stepScale ?? 1)
        }
    }
    static func bitmap(_ data: Data, budget: inout Int) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            CGImageSourceGetType(source) as String? == UTType.png.identifier,
            let meta = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let w = meta[kCGImagePropertyPixelWidth] as? Int,
            let h = meta[kCGImagePropertyPixelHeight] as? Int,
            (1...65535).contains(w), (1...65535).contains(h), w * h <= budget,
            let picture = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw invalid }
        budget -= w * h
        return picture
    }
    init(_ view: Overlay) throws {
        guard view.editing, view.hasSelection, view.retouchTask == nil, view.inlineTask == nil else {
            throw ShotError("请等待处理完成，再存储项目。")
        }
        let base = view.arrangement?.base ?? view.source
        let pixels =
            ([view.inlineImage, view.canvasOutput.photo].compactMap { $0 }
            + view.marks.compactMap { $0.subject }).reduce(
                view.arrangement?.pixelCount ?? (base.width * base.height)
            ) { $0 + $1.width * $1.height }
        guard pixels <= 160_000_000,
            view.marks.allSatisfy({
                $0.points.count <= 250000 && $0.text.utf8.count <= 250000
                    && ($0.caption?.utf8.count ?? 0) <= 250000
            })
        else { throw ShotError("项目过大，请导出为图片。") }
        version = 1
        canvas = view.frameOfImage
        crop = view.selection
        image = try base.encoded("PNG")
        arrangement = try view.arrangement.map(Arrangement.init)
        layers = try view.marks.map(Layer.init)
        translated = try view.inlineImage?.encoded("PNG")
        showTranslation = view.showInline
        stitched = view.stitched
        outputStyle = view.canvasOutput.style == CanvasStyle() ? nil : view.canvasOutput.style
        wallpaper = try view.canvasOutput.photo?.encoded("PNG")
    }
    func data() throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let bytes = try encoder.encode(self)
        guard bytes.count <= Self.limit, layers.count <= 4096 else { throw ShotError("项目过大，请导出为图片。") }
        return bytes
    }
    static func open(_ data: Data, on screen: NSScreen) throws -> Overlay {
        guard data.count <= limit else { throw invalid }
        let p = try PropertyListDecoder().decode(Self.self, from: data)
        guard p.version == 1, p.layers.count <= 4096, p.canvas.contains(p.crop), p.crop.width >= 2,
            p.crop.height >= 2,
            p.canvas.width <= 65535, p.canvas.height <= 65535, abs(p.canvas.origin.x) < 100000,
            abs(p.canvas.origin.y) < 100000
        else { throw invalid }
        var budget = 160_000_000
        let base = try bitmap(p.image, budget: &budget)
        let arrangement = try p.arrangement?.restore(base: base, budget: &budget)
        let source: CGImage
        if let arrangement {
            guard let result = arrangement.rendered() else { throw invalid }
            source = result
        } else {
            source = base
        }
        let view = Overlay(
            screen: screen, source: source, mode: p.stitched == true ? "stitched" : "edit", windows: [])
        view.arrangement = arrangement
        let layers = try p.layers.map { try $0.decoded(&budget) }
        view.install(layers, from: p.canvas, crop: p.crop)
        view.inlineImage = try p.translated.map { try bitmap($0, budget: &budget) }
        view.showInline = p.showTranslation && view.inlineImage != nil
        let outputStyle = p.outputStyle ?? CanvasStyle()
        guard outputStyle.isValid, (outputStyle.backdrop == .photo) == (p.wallpaper != nil) else {
            throw invalid
        }
        view.canvasOutput = CanvasOutput(
            style: outputStyle, photo: try p.wallpaper.map { try bitmap($0, budget: &budget) })
        return view
    }
}

extension Overlay {
    func install(_ layers: [Mark], from canvas: CGRect, crop: CGRect) {
        let target = frameOfImage
        let ratio = target.width / canvas.width
        func convert(_ pt: CGPoint) -> CGPoint { target.origin + (pt - canvas.origin).scaled(ratio) }
        selection =
            crop == canvas
            ? target
            : CGRect(
                origin: convert(crop.origin),
                size: CGSize(width: crop.width * ratio, height: crop.height * ratio)
            ).intersection(target)
        marks = layers.map { original in
            var mark = original
            mark.points = original.points.map(convert)
            if mark.tool == .number {
                mark.stepScale = min(256, max(0.00001, mark.stepScale * ratio))
            } else if mark.tool == .text {
                mark.width = max(0.5, (6 + mark.width) * ratio - 6)
            } else {
                mark.width = max(0.1, min(256, mark.width * ratio))
            }
            return mark
        }
        nextNumber = min(
            9999, (marks.filter { $0.tool == .number }.compactMap { Int($0.text) }.last ?? 0) + 1)
    }
    func openEditor() {
        if deferUntilWindowReady({ $0.openEditor() }) { return }
        guard retouchTask == nil, inlineTask == nil else {
            engine.tip("请等待处理完成再打开编辑器")
            return
        }
        guard !editing, hasSelection, let base = image.section(selection, in: frameOfImage) else { return }
        // The deep editor receives only the selected pixels. Never serialize the surrounding screen.
        let view = Overlay(screen: screen, source: base, mode: "edit", windows: [])
        view.install(
            marks.filter {
                $0.watermark != nil || $0.occupiedBounds.insetBy(dx: -2, dy: -2).intersects(selection)
            },
            from: selection, crop: selection)
        view.inlineImage = inlineImage
        view.showInline = showInline
        engine.closeOverlays()
        engine.overlays = [view]
        view.present(active: true)
    }
    func saveProject() {
        guard editing, retouchTask == nil, inlineTask == nil else { return }
        completeText()
        let save = NSSavePanel()
        save.nameFieldStringValue = "标注.myshot"
        save.allowedContentTypes = [EditProject.type]
        save.message = "项目保留底图、排版中的完整图片、裁剪范围、可编辑标注和壁纸。只分享处理结果时请导出图片。"
        panel?.orderOut(nil)
        defer {
            if engine.overlays.contains(where: { $0 === self }) {
                panel?.makeKeyAndOrderFront(nil)
                panel?.makeFirstResponder(self)
            }
        }
        guard save.runModal() == .OK, let url = save.url else { return }
        do {
            try EditProject(self).data().write(to: url, options: .atomic)
            engine.tip("已存储项目")
        } catch { fail(error.localizedDescription) }
    }
}

extension Engine {
    func loadProject(_ url: URL) {
        guard let screen = screenAtCursor() else { return }
        do {
            let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard info.isRegularFile == true, let size = info.fileSize, size <= EditProject.limit else {
                throw EditProject.invalid
            }
            let view = try EditProject.open(Data(contentsOf: url, options: .mappedIfSafe), on: screen)
            closeOverlays()
            overlays = [view]
            view.present(active: true)
        } catch { fail("项目损坏、超过大小限制，或版本不受支持。请打开 .myshot 项目。") }
    }
}
