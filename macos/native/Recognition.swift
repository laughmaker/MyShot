import AppKit
import NaturalLanguage
import Translation
import Vision

let languageCodes = [
    "简体中文": "zh-Hans", "繁體中文": "zh-Hant", "英语": "en-US", "日语": "ja-JP", "韩语": "ko-KR", "法语": "fr-FR",
    "德语": "de-DE",
    "西班牙语": "es-ES",
]
struct TextLine: Sendable { let text: String, rect: CGRect }
nonisolated enum VisionTool {
    static func lines(in image: CGImage, language: String?, qr: Bool) throws -> [TextLine] {
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        if qr {
            let code = VNDetectBarcodesRequest()
            try handler.perform([code])
            let lines = (code.results ?? []).compactMap { obs in
                obs.payloadStringValue.map { TextLine(text: $0, rect: obs.boundingBox) }
            }
            if !lines.isEmpty { return lines }
        }
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = true
        if let language {
            req.recognitionLanguages = language == "en-US" ? [language] : [language, "en-US"]
        } else {
            req.automaticallyDetectsLanguage = true
            req.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US", "ja-JP", "ko-KR"]
        }
        try handler.perform([req])
        return (req.results ?? []).compactMap { obs in
            obs.topCandidates(1).first.map { TextLine(text: $0.string, rect: obs.boundingBox) }
        }
    }
    static func subject(_ image: CGImage) throws -> CGImage {
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        let req = VNGenerateForegroundInstanceMaskRequest()
        try handler.perform([req])
        guard let result = req.results?.first, !result.allInstances.isEmpty else {
            throw ShotError("没有识别到独立主体。")
        }
        let buffer = try result.generateMaskedImage(
            ofInstances: result.allInstances, from: handler, croppedToInstancesExtent: false)
        let cut = CIImage(cvPixelBuffer: buffer)
        guard let output = CIContext().createCGImage(cut, from: cut.extent) else {
            throw ShotError("无法导出透明图像。")
        }
        return output
    }
}
func textBox(_ line: TextLine, in image: CGImage) -> CGRect {
    VNImageRectForNormalizedRect(line.rect, image.width, image.height).insetBy(dx: -2, dy: -2).integral
        .intersection(CGRect(origin: .zero, size: image.dimensions))
}
func replaceLines(in image: CGImage, lines: [TextLine], translations: [String]? = nil) -> CGImage? {
    let frame = CGRect(origin: .zero, size: image.dimensions)
    return raster(image.dimensions) {
        blit(image, frame)
        for (i, line) in lines.enumerated() {
            let rect = textBox(line, in: image)
            guard rect.width > 1, rect.height > 1 else { continue }
            let origin = CGPoint(x: max(0, rect.minX - 1), y: min(frame.maxY - 1, rect.midY))
            let color = image.pixel(at: origin, in: frame).usingColorSpace(.sRGB) ?? .white
            fill(rect, color, 1)
            if let translations, translations.indices.contains(i) {
                let message = translations[i] as NSString
                let ink: NSColor =
                    color.redComponent * 0.3 + color.greenComponent * 0.59 + color.blueComponent * 0.11 > 0.54
                    ? .black : .white
                var size = rect.height * 0.78
                let width = message.size(withAttributes: [.font: NSFont.systemFont(ofSize: size)]).width
                if width > rect.width { size *= rect.width / width }
                message.draw(
                    in: rect,
                    withAttributes: [.font: NSFont.systemFont(ofSize: max(3, size)), .foregroundColor: ink])
            }
        }
    }
}
extension Engine {
    // Even a single accepted scrolling frame can be smaller than Vision's tiling threshold.
    static func cloudRecognizer(_ provider: String, image: CGImage, stitched: Bool) -> Service? {
        guard !stitched, max(image.width, image.height) <= 4096,
              let service = Service(rawValue: provider), service == .baidu || service == .tencent
        else { return nil }
        return service
    }
    func recognize(_ image: CGImage, mode: String, stitched: Bool = false) {
        let code = languageCodes[prefs.text("language")]
        let qr = prefs.flag("qr", true)
        let direct = mode == "ocr" && prefs.flag("ocrDirect")
        if textPanel == nil { textPanel = TextPanel() }
        guard let panel = textPanel else { return }
        let session = panel.begin(direct: direct, translating: mode != "ocr")
        let service = Self.cloudRecognizer(prefs.text("recognizer"), image: image, stitched: stitched)
        panel.attempt = Task { [panel] in
            do {
                var lines = [TextLine]()
                var fallback = ""
                if qr && max(image.width, image.height) <= 4096 {
                    lines = (try? await Task.detached { try Reading.codes(image) }.value) ?? []
                }
                guard !Task.isCancelled, session == panel.request else { return }
                if let service, lines.isEmpty {
                    guard self.privateBoard == nil else { throw ShotError("自测禁止读取云服务密钥或发送图片。") }
                    panel.status.stringValue = "正在使用\(service.rawValue)识别…"
                    do { lines = try await service.read(image, language: code) } catch {
                        fallback =
                            error is CancellationError
                            ? "已取消发送，改用本机识别" : "\(error.localizedDescription) 已改用本机识别。"
                    }
                }
                guard !Task.isCancelled, session == panel.request else { return }
                if lines.isEmpty {
                    let tiled = max(image.width, image.height) > 4096
                    panel.scanProgress(tiled && !direct)
                    defer { if session == panel.request { panel.scanProgress(false) } }
                    lines = try await Reading.scan(image, language: code) { [weak panel] done, total in
                        Task { @MainActor in
                            guard let panel, panel.request == session, !panel.cancelScan.isHidden else {
                                return
                            }
                            panel.status.stringValue = "正在分段识别长图（\(done)/\(total)）"
                        }
                    }
                }
                guard session == panel.request, !Task.isCancelled else { return }
                guard !lines.isEmpty else { throw ShotError("没有识别到文字或二维码，请重新框选。") }
                let text = lines.map(\.text).joined(separator: "\n")
                panel.display(text, append: panel.continuous && mode == "ocr", recognized: lines)
                if direct || prefs.flag("ocrCopy") {
                    copyText(panel.editor.string)
                    panel.status.stringValue = "已拷贝 \(panel.editor.string.count) 个字符"
                    if direct { self.tip(panel.status.stringValue) }
                }
                if !fallback.isEmpty {
                    panel.status.stringValue = fallback
                    self.tip(fallback)
                }
                if mode != "ocr" { await panel.translate(panel.editor.string) }
            } catch {
                if session == panel.request && !Task.isCancelled {
                    panel.status.stringValue = error.localizedDescription
                    if direct { self.tip(error.localizedDescription) }
                }
            }
        }
    }
}
extension TextPanel {
    func translate(_ input: String) async {
        guard !input.isEmpty, !Task.isCancelled else { return }
        let session = request
        let provider = prefs.text("translation", "Apple 翻译")
        let text =
            prefs.flag("translationJoin", true) && !lines.isEmpty
                && !checks[1...3].contains(where: { $0.state == .on }) ? Reading.paragraphs(lines) : input
        let manual = languageCodes[prefs.text("sourceLanguage")]
        let (detected, target) = Reading.direction(
            text, source: manual, target: languageCodes[targetMenu.titleOfSelectedItem ?? "自动"])
        do {
            if provider.contains("网页") {
                guard let web = WebTranslation(rawValue: provider) else { throw ShotError("不支持的网页翻译服务。") }
                let url = try web.url(text: text, source: manual, target: target)
                guard engine.privateBoard == nil else { throw ShotError("自测不会打开网页。") }
                guard alert("使用\(provider)？", "浏览器将向翻译网站发送当前文本，共 \(text.count) 个字符。", approve: "继续")
                else { throw CancellationError() }
                guard self.request == session, !Task.isCancelled else { return }
                guard NSWorkspace.shared.open(url) else { throw ShotError("无法打开翻译网页。") }
                status.stringValue = "已在浏览器中打开\(provider)"
                return
            }
            status.stringValue = "正在使用 \(provider) 翻译…"
            let translated: String
            if let service = Service(rawValue: provider) {
                guard engine.privateBoard == nil else { throw ShotError("自测不会调用云翻译。") }
                translated = try await service.translated(text, target: target, source: manual)
            } else {
                translated = try await LocalTranslator.translate([text], from: detected, to: target).joined(
                    separator: "\n")
            }
            guard self.request == session, !Task.isCancelled else { return }
            original = input
            showTranslation(translated)
            panel.title = "截图翻译"
            status.stringValue = "\(detected) → \(target)    \(provider)"
            let action = prefs.text("translateAction")
            if action == "拷贝原文" || action == "拷贝译文" { copyText(action == "拷贝原文" ? input : translated) }
        } catch {
            if self.request == session && !Task.isCancelled {
                status.stringValue = error is CancellationError ? "已取消翻译" : error.localizedDescription
            }
        }
    }
}
