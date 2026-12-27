import AppKit
import CryptoKit
import Security

// Credentials never enter NSH storage, the JSON transport or the diagnostic log.
enum Service: String, CaseIterable {
    case baidu = "百度智能云"
    case tencent = "腾讯云"
    case deepL = "DeepL API"
    case google = "Google Cloud"
    var fields: [String] {
        switch self {
        case .baidu: ["API Key", "Secret Key"]
        case .tencent: ["SecretId", "SecretKey"]
        default: ["API Key"]
        }
    }
    var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "io.github.laughmaker.myshot.provider", kSecAttrAccount as String: rawValue,
        ]
    }
    func credentials() throws -> [String] {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let data = result as? Data,
            let keys = try? JSONDecoder().decode([String].self, from: data), keys.count == fields.count
        else { throw ShotError("请先在设置中配置 \(rawValue) 的密钥。") }
        return keys
    }
    func configure(remove: Bool) {
        if remove {
            guard alert("移除 \(rawValue) 密钥？", "仅移除 MyShot 保存的密钥。", approve: "移除") else { return }
            let result = SecItemDelete(query as CFDictionary)
            engine.tip(result == errSecSuccess || result == errSecItemNotFound ? "已移除密钥" : "无法移除密钥")
            return
        }
        activate()
        let prompt = NSAlert()
        prompt.messageText = "\(rawValue) 密钥"
        prompt.informativeText = "密钥保存在本机钥匙串，使用此服务前会确认发送内容。服务商可能按用量计费。"
        let form = NSStackView()
        form.orientation = .vertical
        form.alignment = .leading
        form.spacing = 6
        var entries = [NSSecureTextField]()
        for title in fields {
            let entry = NSSecureTextField()
            entry.setAccessibilityLabel(title)
            entry.placeholderString = title
            entry.widthAnchor.constraint(equalToConstant: 320).isActive = true
            form.addArrangedSubview(NSTextField(labelWithString: title))
            form.addArrangedSubview(entry)
            entries.append(entry)
        }
        form.setFrameSize(form.fittingSize)
        prompt.accessoryView = form
        prompt.addButton(withTitle: "保存")
        prompt.addButton(withTitle: "取消")
        prompt.window.initialFirstResponder = entries.first
        guard prompt.runModal() == .alertFirstButtonReturn else { return }
        let values = entries.map { $0.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard
            values.allSatisfy({
                !$0.isEmpty && $0.count <= 512
                    && $0.unicodeScalars.allSatisfy { (33...126).contains($0.value) }
            }), let data = try? JSONEncoder().encode(values)
        else {
            engine.tip("请填写完整的有效密钥")
            return
        }
        var record = query
        record[kSecValueData as String] = data
        record[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        var result = SecItemAdd(record as CFDictionary, nil)
        if result == errSecDuplicateItem {
            result = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        }
        engine.tip(result == errSecSuccess ? "已将密钥保存到本机钥匙串" : "无法写入钥匙串")
    }
    private static func post(_ url: URL, body: Data, headers: [String: String] = [:], form: Bool = false)
        -> URLRequest
    {
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)
        r.httpMethod = "POST"
        r.httpBody = body
        r.setValue(
            form ? "application/x-www-form-urlencoded" : "application/json",
            forHTTPHeaderField: "Content-Type")
        for (field, value) in headers { r.setValue(value, forHTTPHeaderField: field) }
        return r
    }
    private static func form(_ d: [String: String]) -> Data {
        Data(
            d.map {
                $0.key + "=" + ($0.value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")
            }.joined(separator: "&").utf8)
    }
    private static func call(_ request: URLRequest) async throws -> [String: Any] {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let response: (Data, URLResponse)
        do { response = try await session.data(for: request) } catch { throw ShotError("连接服务失败，请检查网络。") }
        guard let http = response.1 as? HTTPURLResponse, (200..<300).contains(http.statusCode),
            let result = try? JSONSerialization.jsonObject(with: response.0) as? [String: Any]
        else { throw ShotError("服务请求失败，请检查密钥、网络和可用额度。") }
        return result
    }
    static func tencentRequest(_ body: Data, id: String, secret: String, now: Date) -> URLRequest {
        func hash(_ data: Data) -> String {
            SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
        func mac(_ text: String, _ key: Data) -> Data {
            Data(HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: SymmetricKey(data: key)))
        }
        let date = String(now.ISO8601Format().prefix(10))
        let time = String(Int(now.timeIntervalSince1970))
        let scope = "\(date)/ocr/tc3_request"
        let canonical =
            "POST\n/\n\ncontent-type:application/json\nhost:ocr.tencentcloudapi.com\n\ncontent-type;host\n"
            + hash(body)
        let string = "TC3-HMAC-SHA256\n\(time)\n\(scope)\n" + hash(Data(canonical.utf8))
        let key = mac("tc3_request", mac("ocr", mac(date, Data(("TC3" + secret).utf8))))
        let signature = mac(string, key).map { String(format: "%02x", $0) }.joined()
        return post(
            URL(string: "https://ocr.tencentcloudapi.com/")!, body: body,
            headers: [
                "X-TC-Action": "GeneralBasicOCR", "X-TC-Version": "2018-11-19", "X-TC-Timestamp": time,
                "Authorization":
                    "TC3-HMAC-SHA256 Credential=\(id)/\(scope), SignedHeaders=content-type;host, Signature=\(signature)",
            ])
    }
    func read(_ image: CGImage, language: String?) async throws -> [TextLine] {
        guard self == .baidu || self == .tencent else { throw ShotError("不支持该识别服务。") }
        let keys = try credentials()
        guard alert("发送选区图片到\(rawValue)？", "仅发送本次选区，用于识别文字，可能产生费用。取消后使用本机识别。", approve: "发送图片") else {
            throw CancellationError()
        }
        let bytes = try image.encoded("PNG").base64EncodedString()
        let response: [String: Any]
        if self == .baidu {
            let lang =
                ["ja": "JAP", "ko": "KOR", "fr": "FRE", "de": "GER", "es": "SPA", "en": "ENG"][
                    String((language ?? "").prefix(2))] ?? "CHN_ENG"
            let body = Self.form(["image": bytes, "language_type": lang, "paragraph": "true"])
            guard body.count <= 8_000_000 else { throw ShotError("图片超出百度识别限制。") }
            let auth = Self.post(
                URL(string: "https://aip.baidubce.com/oauth/2.0/token")!,
                body: Self.form([
                    "grant_type": "client_credentials", "client_id": keys[0], "client_secret": keys[1],
                ]), form: true)
            guard let token = try await Self.call(auth)["access_token"] as? String else {
                throw ShotError("百度智能云授权失败。")
            }
            var url = URLComponents(string: "https://aip.baidubce.com/rest/2.0/ocr/v1/general_basic")!
            url.queryItems = [URLQueryItem(name: "access_token", value: token)]
            guard let address = url.url else { throw ShotError("百度智能云授权失败。") }
            response = try await Self.call(Self.post(address, body: body, form: true))
        } else {
            guard bytes.utf8.count <= 10_000_000 else { throw ShotError("图片超出腾讯云识别限制。") }
            let lang =
                ["ja": "jap", "ko": "kor", "fr": "fre", "de": "ger", "es": "spa", "zh": "zh"][
                    String((language ?? "").prefix(2))] ?? "auto"
            let body = try JSONSerialization.data(withJSONObject: [
                "ImageBase64": bytes, "LanguageType": lang,
            ])
            response = try await Self.call(
                Self.tencentRequest(body, id: keys[0], secret: keys[1], now: Date()))
        }
        return try decoded(response).map { TextLine(text: $0, rect: .zero) }
    }
    func decoded(_ data: [String: Any]) throws -> [String] {
        let list: Any?
        let field: String
        switch self {
        case .baidu:
            list = data["words_result"]
            field = "words"
        case .tencent:
            list = (data["Response"] as? [String: Any])?["TextDetections"]
            field = "DetectedText"
        case .deepL:
            list = data["translations"]
            field = "text"
        case .google:
            list = (data["data"] as? [String: Any])?["translations"]
            field = "translatedText"
        }
        guard let rows = list as? [[String: Any]], !rows.isEmpty else {
            throw ShotError("\(rawValue) 未返回结果，请检查密钥和额度。")
        }
        return try rows.map {
            guard let s = $0[field] as? String else { throw ShotError("无法读取\(rawValue)的结果。") }
            return s
        }
    }
    func translated(_ text: String, target: String, source: String?) async throws -> String {
        guard self == .deepL || self == .google else { throw ShotError("不支持该翻译服务。") }
        let key = try credentials()[0]
        guard text.utf8.count < 100_000 else { throw ShotError("文字太长，请分段翻译。") }
        guard alert("使用 \(rawValue)？", "将发送 \(text.count) 个字符用于翻译，可能产生费用。", approve: "发送文字") else {
            throw CancellationError()
        }
        let request: URLRequest
        if self == .deepL {
            let address =
                key.hasSuffix(":fx")
                ? "https://api-free.deepl.com/v2/translate" : "https://api.deepl.com/v2/translate"
            let lang = target.hasPrefix("zh") ? target.uppercased() : String(target.prefix(2)).uppercased()
            var payload: [String: Any] = ["text": [text], "target_lang": lang]
            if let source { payload["source_lang"] = String(source.prefix(2)).uppercased() }
            request = Self.post(
                URL(string: address)!, body: try JSONSerialization.data(withJSONObject: payload),
                headers: ["Authorization": ["DeepL", "Auth", "Key"].joined(separator: "-") + " " + key])
        } else {
            var payload = ["q": text, "format": "text", "target": Self.language(target)]
            if let source { payload["source"] = Self.language(source) }
            request = Self.post(
                URL(string: "https://translation.googleapis.com/language/translate/v2")!,
                body: try JSONSerialization.data(withJSONObject: payload), headers: ["X-Goog-Api-Key": key])
        }
        return try decoded(await Self.call(request)).joined(separator: "\n")
    }
    static func language(_ code: String) -> String {
        code == "zh-Hans" ? "zh-CN" : code == "zh-Hant" ? "zh-TW" : String(code.prefix(2))
    }
}
nonisolated private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) { completionHandler(nil) }
}
