import Foundation

struct WebSearchResult: Codable, Equatable, Sendable {
    var title: String
    var url: String
    var summary: String
    var site: String?
    var date: String?
}

struct WebSearchRequest {
    var endpoint: URL
    var key: String
    var query: String
    var parameters: [String: Any]
}

enum WebSearchError: PresentableDomainError, Equatable {
    case invalidEndpoint, invalidParameters, reservedParameters([String]), missingKey
    case unauthorized, insufficientBalance, unavailable, timeout, badResponse

    var code: String {
        switch self {
        case .invalidEndpoint, .invalidParameters, .reservedParameters, .missingKey: "search_not_configured"
        case .unauthorized: "search_unauthorized"
        case .insufficientBalance: "search_insufficient_balance"
        case .unavailable: "search_unavailable"
        case .timeout: "search_timeout"
        case .badResponse: "search_bad_response"
        }
    }

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint: "搜索地址必须是有效的 HTTPS 地址。"
        case .invalidParameters: "搜索参数必须是一个 JSON 对象。"
        case let .reservedParameters(keys): "搜索参数里不能包含 \(keys.joined(separator: "、"))。"
        case .missingKey: "还没有填写联网搜索的 API Key。"
        case .unauthorized: "搜索服务拒绝了这个 API Key，请到设置的「联网搜索」检查。"
        case .insufficientBalance: "搜索服务余额或额度不足。"
        case .unavailable: "搜索服务暂时不可用，请稍后再试。"
        case .timeout: "联网搜索超时，请稍后再试。"
        case .badResponse: "搜索服务没有返回可用的结果，请检查搜索地址和参数。"
        }
    }

    static func from(status: Int) -> WebSearchError {
        switch status {
        case 401, 403: .unauthorized
        // 432、433 是 Tavily 的额度用尽。
        case 402, 432, 433: .insufficientBalance
        case 408, 504: .timeout
        case 429, 500 ... 599: .unavailable
        default: .badResponse
        }
    }
}

/// ADR 0182：每家搜索服务一个适配器。
protocol WebSearchProvider: Sendable {
    func urlRequest(for request: WebSearchRequest) throws -> URLRequest
    func parse(_ data: Data) throws -> [WebSearchResult]
}

extension WebSearchProvider {
    func jsonPost(_ request: WebSearchRequest, body: [String: Any]) throws -> URLRequest {
        var body = body
        body["query"] = request.query
        var urlRequest = URLRequest(url: request.endpoint, timeoutInterval: WebSearchPolicy.timeout)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("Bearer \(request.key)", forHTTPHeaderField: "Authorization")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        return urlRequest
    }

    func rows(_ data: Data) throws -> [[String: Any]] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = object["results"] as? [Any] else { throw WebSearchError.badResponse }
        return rows.compactMap { $0 as? [String: Any] }
    }

    func result(_ row: [String: Any], text: [String], site: String? = nil, date: String) -> WebSearchResult? {
        func value(_ key: String?) -> String? {
            guard let key, let text = (row[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
            return text
        }
        guard let raw = value("url"), let url = URL(string: raw),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""), let host = url.host else { return nil }
        return WebSearchResult(
            title: value("title") ?? host, url: raw, summary: text.lazy.compactMap(value).first ?? "",
            site: value(site) ?? host, date: value(date)
        )
    }
}

struct DeepSeekSearchProvider: WebSearchProvider {
    func urlRequest(for request: WebSearchRequest) throws -> URLRequest {
        var body = request.parameters
        if let count = body["count"] as? Int {
            body["count"] = min(max(count, 1), 50)
        }
        return try jsonPost(request, body: body)
    }

    func parse(_ data: Data) throws -> [WebSearchResult] {
        try rows(data).compactMap { result($0, text: ["content", "summary", "snippet"], site: "site_name", date: "date") }
    }
}

struct TavilyCompatibleSearchProvider: WebSearchProvider {
    func urlRequest(for request: WebSearchRequest) throws -> URLRequest {
        try jsonPost(request, body: request.parameters)
    }

    func parse(_ data: Data) throws -> [WebSearchResult] {
        try rows(data).compactMap { result($0, text: ["raw_content", "content", "snippet"], date: "published_date") }
    }
}

enum WebSearchProviderKind: String, CaseIterable, Identifiable, Sendable {
    case deepSeek, tavily

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .deepSeek: "DeepSeek"
        case .tavily: "Tavily 兼容"
        }
    }

    var logoAsset: String? {
        self == .deepSeek ? "DeepSeekLogo" : nil
    }

    var systemImage: String {
        switch self {
        case .deepSeek: "sparkle.magnifyingglass"
        case .tavily: "network"
        }
    }

    var defaultEndpoint: String {
        switch self {
        case .deepSeek: "https://\(WebSearchPolicy.deepSeekHost)/v1/tools/search"
        case .tavily: "https://api.tavily.com/search"
        }
    }

    var defaultParameters: String {
        switch self {
        case .deepSeek: AIExtraConfig.prettyPrinted(["count": 5, "need_content": false])
        case .tavily: AIExtraConfig.prettyPrinted(["max_results": 5, "search_depth": "basic"])
        }
    }

    var adapter: any WebSearchProvider {
        switch self {
        case .deepSeek: DeepSeekSearchProvider()
        case .tavily: TavilyCompatibleSearchProvider()
        }
    }
}

enum WebSearchPolicy {
    static let deepSeekHost = "api.deepseek.com"
    static let queryLimit = 100
    static let callsPerTurn = 3
    static let timeout: TimeInterval = 15
    static let contentBudget = 30000
    static let reservedKeys: Set<String> = ["query", "ori_question", "localization", "type", "image", "authorization"]
    private static let secretMarkers = ["apikey", "token", "secret", "password", "credential"]

    static func endpoint(_ raw: String) throws -> URL {
        guard let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https", url.host?.isEmpty == false, url.user == nil, url.password == nil
        else { throw WebSearchError.invalidEndpoint }
        return url
    }

    static func isOfficialDeepSeek(_ raw: String) -> Bool {
        (try? endpoint(raw))?.host?.lowercased() == deepSeekHost
    }

    /// 留空时恢复默认参数。
    static func parameters(_ raw: String, for kind: WebSearchProviderKind) throws -> [String: Any] {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            text = kind.defaultParameters
        }
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { throw WebSearchError.invalidParameters }
        let reserved = object.keys.filter { reservedKeys.contains($0.lowercased()) || isSecret($0) } + nestedSecrets(in: Array(object.values))
        guard reserved.isEmpty else { throw WebSearchError.reservedParameters(Set(reserved).sorted()) }
        return object
    }

    private static func isSecret(_ key: String) -> Bool {
        let name = key.lowercased().filter(\.isLetter)
        return name == "key" || name == "auth" || secretMarkers.contains(where: name.contains)
    }

    private static func nestedSecrets(in values: [Any]) -> [String] {
        values.flatMap { value -> [String] in
            if let object = value as? [String: Any] {
                return object.keys.filter(isSecret) + nestedSecrets(in: Array(object.values))
            }
            return (value as? [Any]).map(nestedSecrets) ?? []
        }
    }

    /// 超出总量时各条按比例截短。
    static func fitted(_ results: [WebSearchResult], budget: Int = contentBudget) -> (results: [WebSearchResult], truncated: Bool) {
        let total = results.reduce(0) { $0 + $1.summary.count }
        guard total > budget else { return (results, false) }
        let ratio = Double(budget) / Double(total)
        return (results.map {
            var item = $0
            item.summary = String($0.summary.prefix(Int(Double($0.summary.count) * ratio))) + "…"
            return item
        }, true)
    }
}
