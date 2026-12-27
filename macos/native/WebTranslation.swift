import Foundation

// Keep the link builder independent of opening the browser. Only the caller asks to send text.
enum WebTranslation: String, CaseIterable {
    case google = "Google 翻译网页"
    case baidu = "百度翻译网页"
    case deepL = "DeepL 网页"

    private func language(_ code: String, source: Bool) throws -> String {
        guard languageCodes.values.contains(code) else { throw ShotError("\(rawValue)暂不支持所选语言。") }
        switch self {
        case .google:
            return Service.language(code)
        case .baidu:
            let names = ["zh-Hans": "zh", "zh-Hant": "cht", "ja-JP": "jp", "ko-KR": "kor",
                         "en-US": "en", "fr-FR": "fra", "de-DE": "de", "es-ES": "spa"]
            guard let name = names[code] else { throw ShotError("百度翻译网页暂不支持所选语言。") }
            return name
        case .deepL:
            // DeepL recognizes Chinese sources as a single language, with two written target variants.
            if code.hasPrefix("zh-") { return source ? "zh" : code }
            return String(code.prefix(while: { $0 != "-" }))
        }
    }

    func url(text: String, source: String?, target: String) throws -> URL {
        let from = try source.map { try language($0, source: true) } ?? "auto"
        let to = try language(target, source: false)
        // Encode literal +, /, & and # so text cannot alter the language pair or query structure.
        guard !text.isEmpty, let value = text.addingPercentEncoding(withAllowedCharacters: .alphanumerics)
        else { throw ShotError("没有可翻译的文字。") }
        let address = switch self {
        case .google: "https://translate.google.com/?sl=\(from)&tl=\(to)&text=\(value)&op=translate"
        case .baidu: "https://fanyi.baidu.com/#\(from)/\(to)/\(value)"
        case .deepL: "https://www.deepl.com/translator#\(from)/\(to)/\(value)"
        }
        guard let url = URL(string: address) else { throw ShotError("无法生成翻译网址。") }
        return url
    }
}
