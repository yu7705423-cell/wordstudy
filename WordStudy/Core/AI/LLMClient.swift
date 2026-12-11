import Foundation

/// 一次请求用到的接口参数（从预设里取出的值，可跨线程传）。
struct LLMConfig: Sendable {
    var baseURL: String
    var apiKey: String
    var model: String
    var temperature: Double
    var maxTokens: Int
}

struct ChatMessage: Codable, Sendable {
    let role: String
    let content: String

    static func system(_ s: String) -> ChatMessage { ChatMessage(role: "system", content: s) }
    static func user(_ s: String) -> ChatMessage { ChatMessage(role: "user", content: s) }
}

enum LLMError: LocalizedError {
    case notConfigured
    case badURL(String)
    case http(Int, String)
    case network(String)
    case badResponse(String)
    case parse(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "尚未配置可用的 AI 接口。请在「我的 - AI 接口」中填写地址、模型与密钥。"
        case .badURL(let u):
            return "接口地址无效：\(u)"
        case .http(let code, let body):
            let hint: String
            switch code {
            case 401, 403: hint = "密钥无效或没有权限"
            case 404: hint = "地址或模型名不正确"
            case 402: hint = "账户余额不足"
            case 429: hint = "请求过于频繁或额度已用完"
            case 400: hint = "请求被拒绝，可能是模型名或参数不被支持"
            case 500...599: hint = "接口服务出错"
            default: hint = "请求失败"
            }
            return "\(hint)（HTTP \(code)）\n\(body.prefix(500))" // 有意截断：报错里只放开头，完整响应没有意义
        case .network(let m):
            return "网络错误：\(m)"
        case .badResponse(let m):
            return "接口返回的内容无法识别：\(m.prefix(500))" // 有意截断：同上
        case .parse(let m):
            return "模型返回的内容不是约定的格式。\n\(m.prefix(800))" // 有意截断：同上
        }
    }
}

/// OpenAI 兼容的 /chat/completions。失败不重试，由用户决定是否再发。
enum LLMClient {
    /// 规范化接口地址：去掉末尾的斜杠与 /chat/completions；只填了域名时补 /v1。
    static func normalizedBase(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        for suffix in ["/chat/completions", "/models"] where s.lowercased().hasSuffix(suffix) {
            s.removeLast(suffix.count)
        }
        while s.hasSuffix("/") { s.removeLast() }
        if !s.contains("://") { s = "https://" + s }
        if let u = URL(string: s), u.path.isEmpty || u.path == "/" {
            s += "/v1"
        }
        return s
    }

    static func chat(_ messages: [ChatMessage], config: LLMConfig, timeout: TimeInterval = 180) async throws -> String {
        guard !config.baseURL.isEmpty, !config.model.isEmpty, !config.apiKey.isEmpty else { throw LLMError.notConfigured }
        let base = normalizedBase(config.baseURL)
        guard let url = URL(string: base + "/chat/completions") else { throw LLMError.badURL(base) }

        var body: [String: Any] = [
            "model": config.model,
            "messages": messages.map { ["role": $0.role, "content": $0.content] },
            "temperature": config.temperature,
            "stream": false,
        ]
        if config.maxTokens > 0 { body["max_tokens"] = config.maxTokens }

        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await send(req)
        let text = String(data: data, encoding: .utf8) ?? ""
        guard let http = resp as? HTTPURLResponse else { throw LLMError.badResponse(text) }
        guard (200..<300).contains(http.statusCode) else { throw LLMError.http(http.statusCode, text) }
        return try extractContent(data)
    }

    static func listModels(config: LLMConfig) async throws -> [String] {
        let base = normalizedBase(config.baseURL)
        guard let url = URL(string: base + "/models") else { throw LLMError.badURL(base) }
        var req = URLRequest(url: url, timeoutInterval: 30)
        req.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        let (data, resp) = try await send(req)
        let text = String(data: data, encoding: .utf8) ?? ""
        guard let http = resp as? HTTPURLResponse else { throw LLMError.badResponse(text) }
        guard (200..<300).contains(http.statusCode) else { throw LLMError.http(http.statusCode, text) }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = obj["data"] as? [[String: Any]] else { throw LLMError.badResponse(text) }
        return arr.compactMap { $0["id"] as? String }.sorted()
    }

    private static func send(_ req: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await URLSession.shared.data(for: req)
        } catch is CancellationError {
            throw CancellationError()
        } catch let e as URLError where e.code == .cancelled {
            throw CancellationError()
        } catch {
            throw LLMError.network(error.localizedDescription)
        }
    }

    /// 取 choices[0].message.content，去掉推理模型的 <think> 段。
    static func extractContent(_ data: Data) throws -> String {
        let text = String(data: data, encoding: .utf8) ?? ""
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]],
              let msg = choices.first?["message"] as? [String: Any] else {
            throw LLMError.badResponse(text)
        }
        var content: String
        if let s = msg["content"] as? String {
            content = s
        } else if let parts = msg["content"] as? [[String: Any]] {
            content = parts.compactMap { $0["text"] as? String }.joined()
        } else {
            throw LLMError.badResponse(text)
        }
        if let r = content.range(of: "</think>") {
            content = String(content[r.upperBound...])
        }
        return content.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
