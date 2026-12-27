import AppKit
import NaturalLanguage
import Translation
import Vision

struct ReadingRegion {
    let display: CGDirectDisplayID
    let bounds: CGRect
    let rect: CGRect
    init(_ screen: NSScreen, _ selection: CGRect) {
        display = screen.displayID
        bounds = screen.frame
        rect = selection
    }
    func matches(_ screen: NSScreen) -> Bool {
        display == screen.displayID && bounds.size == screen.frame.size
            && CGRect(origin: .zero, size: screen.frame.size).contains(rect) && !rect.isEmpty
    }
}

nonisolated enum Reading {
    static func paragraphs(_ lines: [TextLine]) -> String {
        var output = ""
        var previous: TextLine?
        for row in lines {
            let text = row.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty {
                if !output.isEmpty && !output.hasSuffix("\n") { output += "\n" }
                previous = nil
                continue
            }
            guard let last = previous, let a = last.text.last, let b = text.first else {
                output += text
                previous = row
                continue
            }
            let h = max(row.rect.height, last.rect.height)
            let gap = last.rect.minY - row.rect.maxY
            let indented = row.rect.minX - last.rect.minX > 1.6 * h
            let separate = h > 0 && (gap > h * 0.95 || gap < -h * 0.65 || indented)
            let newItem =
                "•●▪→‣".contains(b)
                || text.range(of: #"^\d{1,3}[\.、)]\s"#, options: .regularExpression) != nil
            if separate || newItem || "。！？!?；;：:".contains(a) || (a == "." && b.isUppercase) {
                output += "\n"
            } else if a == "-" && b.isLowercase && last.text.dropLast().last?.isLetter == true {
                output.removeLast()
            } else if a.isASCII && b.isASCII && !a.isWhitespace && !",.)]".contains(b) {
                output += " "
            }
            output += text
            previous = row
        }
        return output
    }
    static func scan(_ image: CGImage, language: String?, progress: (@Sendable (Int, Int) -> Void)? = nil)
        async throws -> [TextLine]
    {
        let work = Task.detached(priority: .userInitiated) {
            try local(image, language: language, progress: progress)
        }
        return try await withTaskCancellationHandler(
            operation: { try await work.value }, onCancel: { work.cancel() })
    }
    static func direction(_ text: String, source: String?, target: String?) -> (String, String) {
        let detected = source ?? NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue ?? "en"
        return (detected, target ?? (detected.hasPrefix("zh") ? "en-US" : "zh-Hans"))
    }
    static func codes(_ image: CGImage) throws -> [TextLine] {
        let code = VNDetectBarcodesRequest()
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([code])
        return (code.results ?? []).compactMap { obs in
            obs.payloadStringValue.map { TextLine(text: $0, rect: obs.boundingBox) }
        }
    }
    static func local(_ image: CGImage, language: String?, progress: (@Sendable (Int, Int) -> Void)? = nil)
        throws -> [TextLine]
    {
        let height = image.height
        let width = image.width
        if max(width, height) <= 4096 {
            return try VisionTool.lines(in: image, language: language, qr: false)
        }
        // Crop overlapped tiles, keeping only the lines whose centre belongs to this tile.
        var result = [TextLine]()
        let columns = (width + 3455) / 3456
        let total = columns * ((height + 3455) / 3456)
        for y in stride(from: 0, to: height, by: 3456) {
            for x in stride(from: 0, to: width, by: 3456) {
                try Task.checkCancellation()
                progress?((y / 3456) * columns + x / 3456 + 1, total)
                let rect = CGRect(x: x - 128, y: y - 128, width: 3712, height: 3712).intersection(
                    CGRect(x: 0, y: 0, width: width, height: height))
                guard let tile = image.cropping(to: rect) else { continue }
                let rows = try autoreleasepool {
                    try VisionTool.lines(in: tile, language: language, qr: false)
                }
                for row in rows {
                    let area = VNImageRectForNormalizedRect(row.rect, tile.width, tile.height).offsetBy(
                        dx: rect.minX, dy: CGFloat(height) - rect.maxY)
                    let top = CGFloat(height) - area.midY
                    if area.midX >= CGFloat(x) && area.midX < CGFloat(x + 3456) && top >= CGFloat(y)
                        && top < CGFloat(y + 3456)
                    {
                        result.append(
                            TextLine(text: row.text, rect: VNNormalizedRectForImageRect(area, width, height)))
                    }
                }
            }
        }
        return result.sorted {
            $0.rect.midY == $1.rect.midY ? $0.rect.minX < $1.rect.minX : $0.rect.midY > $1.rect.midY
        }
    }
}

struct LocalTranslator {
    static func translate(_ lines: [String], from source: String, to target: String) async throws -> [String]
    {
        guard #available(macOS 26.0, *) else { throw ShotError("本机翻译需要 macOS 26 或更高版本。") }
        let from = Locale.Language(identifier: source)
        let to = Locale.Language(identifier: target)
        guard from.languageCode != to.languageCode else { throw ShotError("原文和译文语言相同，请切换目标语言。") }
        let state = await LanguageAvailability().status(from: from, to: to)
        guard state == .installed else {
            throw ShotError(state == .supported ? "请在「语言与地区」下载相应语言包后重试。" : "Apple 翻译暂不支持此语言组合。")
        }
        let service = TranslationSession(installedSource: from, target: to)
        var output = [String]()
        for item in lines {
            try Task.checkCancellation()
            let result = try await service.translate(item)
            output.append(result.targetText)
        }
        return output
    }
}

extension Overlay {
    func toggleInline() {
        if inlineTask != nil {
            inlineTask?.cancel()
            inlineTask = nil
            engine.tip("已取消翻译")
            return
        }
        if inlineImage != nil {
            showInline.toggle()
            needsDisplay = true
            bars()
            return
        }
        guard let crop = image.section(selection, in: frameOfImage) else { return }
        let region = selection
        let code = languageCodes[prefs.text("language")]
        let target = languageCodes[prefs.text("target")]
        engine.tip("正在本机翻译，再次选择原位翻译可取消")
        inlineTask = Task { [weak self] in
            do {
                let rows = try await Reading.scan(crop, language: code)
                try Task.checkCancellation()
                guard !rows.isEmpty else { throw ShotError("选区里没有可翻译的文字。") }
                let texts = rows.map(\.text)
                let pair = Reading.direction(
                    texts.joined(separator: "\n"), source: languageCodes[prefs.text("sourceLanguage")],
                    target: target)
                let translations = try await LocalTranslator.translate(texts, from: pair.0, to: pair.1)
                try Task.checkCancellation()
                guard let self, self.selection == region else { return }
                guard let changed = replaceLines(in: crop, lines: rows, translations: translations) else {
                    throw ShotError("无法绘制译文，请缩小选区。")
                }
                self.inlineImage = changed
                self.showInline = true
                self.needsDisplay = true
                self.inlineTask = nil
                self.bars()
            } catch {
                if !Task.isCancelled {
                    self?.inlineTask = nil
                    engine.tip(error.localizedDescription)
                }
            }
        }
    }
    func clearInline() {
        inlineTask?.cancel()
        inlineTask = nil
        inlineImage = nil
        showInline = false
    }
}
