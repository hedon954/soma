import Foundation
@testable import Soma
import XCTest

@MainActor
final class WebSearchTests: XCTestCase {
    private final class Transport {
        var bodies: [[String: Any]] = []
        var keys: [String] = []
        var status = 200
        var error: URLError?
        var response = #"{"results":[{"title":"虚构标题","url":"https://example.com/a","summary":"虚构摘要","content":"","site_name":"示例站","date":null}]}"#

        func load(_ request: URLRequest) throws -> (Data, URLResponse) {
            bodies.append((try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any] ?? [:])
            keys.append(request.value(forHTTPHeaderField: "Authorization") ?? "")
            if let error {
                throw error
            }
            let url = try XCTUnwrap(request.url)
            return try (Data(response.utf8), XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)))
        }
    }

    private let suite = "WebSearchTests.\(UUID())"
    private let transport = Transport()
    private var defaults: UserDefaults!

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    private func makeService(enabled: Bool = false) throws -> WebSearchService {
        let transport = transport
        let service = WebSearchService(defaults: defaults, keys: .memory()) { try transport.load($0) }
        var configuration = service.configuration()
        configuration.key = "fixture-search"
        try service.save(configuration, enabling: enabled)
        return service
    }

    private func exposesSearch(_ shortcut: String? = nil) throws -> Bool {
        try AgentPromptConfiguration.capture(defaults: defaults, selectedSkillID: nil, selectedShortcutID: shortcut).tools.contains { $0.name == .webSearch }
    }

    func testConsentControlsExposureAndOutboundRequests() async throws {
        let service = try makeService()
        let shortcut = try XCTUnwrap(AgentInputShortcutStore.shortcuts(defaults: defaults).first { !$0.toolNames.isEmpty }?.id)
        XCTAssertTrue(try exposesSearch())
        XCTAssertTrue(try exposesSearch(shortcut))
        let prompt = try await service.execute(query: "虚构器械", turnID: UUID())
        XCTAssertEqual(AgentUserQuestionRequest.from(prompt)?.isWebSearchConsent, true)
        XCTAssertTrue(transport.bodies.isEmpty)

        service.decide(WebSearchConsentPrompt.allow)
        XCTAssertTrue(try exposesSearch(shortcut))
        let found = try await service.execute(query: "虚构器械", turnID: UUID())
        XCTAssertEqual(WebSearchPayload.from(found)?.results.first?.summary, "虚构摘要")
        XCTAssertEqual(Set(transport.bodies[0].keys), ["query", "count", "need_content"])

        service.disable()
        XCTAssertFalse(try exposesSearch())
        XCTAssertFalse(try exposesSearch(shortcut))
        let refused = try await service.execute(query: "虚构器械", turnID: UUID())
        XCTAssertEqual(refused.code, "search_disabled")
        XCTAssertEqual(transport.bodies.count, 1)

        defaults.removeObject(forKey: WebSearchService.consentKey)
        let configuration = try AgentPromptConfiguration.capture(defaults: defaults, selectedSkillID: nil, selectedShortcutID: nil)
        XCTAssertFalse(configuration.forRemoteExecution.tools.contains { $0.name == .webSearch })
    }

    func testConsentAnswerContinuesOriginalRequest() async throws {
        let search = ConversationHarness.tool("web_search", ["query": "虚构器械"])
        let harness = try ConversationHarness([search, search, .text(["好"])])
        let transport = transport
        harness.processing.ai.webSearch = WebSearchService(defaults: harness.processing.ai.defaults, keys: .memory()) { try transport.load($0) }
        harness.processing.ai.webSearch.modelKey = { "fixture-model" }

        let first = try await harness.send("虚构器械怎么用")
        XCTAssertEqual(first.state, .succeeded)
        XCTAssertTrue(transport.bodies.isEmpty)
        let second = try await harness.answer(WebSearchConsentPrompt.allow, question: WebSearchConsentPrompt.questionID)
        XCTAssertEqual(second.continuation?.rootTurnID, first.turnID)
        XCTAssertEqual(harness.processing.ai.webSearch.consent, .enabled)
        XCTAssertEqual(transport.keys, ["Bearer fixture-model"])
    }

    func testUnansweredConsentIsNotAskedAgainInSameChain() async throws {
        let search = ConversationHarness.tool("web_search", ["query": "虚构器械"])
        let harness = try ConversationHarness([search, search, .text(["好"])])
        try await harness.send("虚构器械怎么用")
        let second = try await harness.send("可以")
        XCTAssertEqual(second.state, .succeeded)
        XCTAssertNil(AgentTurnContinuationBuilder.pendingQuestion(sessionID: harness.session.id, in: harness.context))
        XCTAssertEqual(harness.processing.ai.webSearch.consent, .undetermined)
    }

    func testModelKeyOnlyGoesToOfficialEndpoint() throws {
        let service = WebSearchService(defaults: defaults, keys: .memory())
        service.modelKey = { "fixture-model" }
        var configuration = service.configuration()
        XCTAssertTrue(service.reusesModelKey(configuration))
        configuration.endpoint = "https://proxy.example.com/search"
        XCTAssertThrowsError(try service.save(configuration, enabling: true)) { XCTAssertEqual($0 as? WebSearchError, .missingKey) }
        XCTAssertEqual(service.consent, .undetermined)
    }

    func testTurnLimitAndReuse() async throws {
        let service = try makeService(enabled: true)
        let turn = UUID()
        for query in ["a", "A", "b", "c"] {
            let result = try await service.execute(query: query, turnID: turn)
            XCTAssertTrue(result.ok)
        }
        let limited = try await service.execute(query: "d", turnID: turn)
        XCTAssertEqual(limited.code, "search_limit")
        let long = try await service.execute(query: String(repeating: "长", count: 101), turnID: UUID())
        XCTAssertEqual(long.code, "invalid_argument")
        XCTAssertEqual(transport.bodies.count, 3)
    }

    func testRejectsReservedParametersAndInsecureEndpoint() {
        for key in ["query", "ori_question", "localization", "type", "api_key", "accessToken"] {
            XCTAssertThrowsError(try WebSearchPolicy.parameters(#"{"\#(key)":"x"}"#, for: .deepSeek)) {
                XCTAssertEqual($0 as? WebSearchError, .reservedParameters([key]))
            }
        }
        XCTAssertThrowsError(try WebSearchPolicy.parameters(#"{"auth_info":{"secret":"x"}}"#, for: .tavily)) {
            XCTAssertEqual($0 as? WebSearchError, .reservedParameters(["secret"]))
        }
        XCTAssertThrowsError(try WebSearchPolicy.parameters("[1]", for: .tavily)) { XCTAssertEqual($0 as? WebSearchError, .invalidParameters) }
        XCTAssertThrowsError(try WebSearchPolicy.endpoint("http://example.com/search")) { XCTAssertEqual($0 as? WebSearchError, .invalidEndpoint) }
    }

    func testConfiguredParametersAreSent() async throws {
        let service = try makeService(enabled: true)
        var configuration = service.configuration()
        configuration.parameters = #"{"count":80,"need_content":true}"#
        try service.save(configuration)
        _ = try await service.execute(query: "a", turnID: UUID())
        XCTAssertEqual(transport.bodies[0]["count"] as? Int, 50)
        XCTAssertEqual(transport.bodies[0]["need_content"] as? Bool, true)
    }

    func testParsing() throws {
        let deepSeekJSON = #"{"results":[{"title":"T","url":"https://a.example/1","snippet":"s","summary":"m","content":"c","site_name":null,"date":"2026-06-01"}]}"#
        let deepSeek = try DeepSeekSearchProvider().parse(Data(deepSeekJSON.utf8))
        XCTAssertEqual(deepSeek, [WebSearchResult(title: "T", url: "https://a.example/1", summary: "c", site: "a.example", date: "2026-06-01")])
        let tavilyJSON = #"{"results":[{"url":"https://b.example/2"},{"title":"无链接"},{"url":"javascript:alert(1)"},"# + #"{"url":"https://c.example","title":"C","content":"正文","raw_content":null}]}"#
        let tavily = try TavilyCompatibleSearchProvider().parse(Data(tavilyJSON.utf8))
        XCTAssertEqual(tavily, [
            WebSearchResult(title: "b.example", url: "https://b.example/2", summary: "", site: "b.example"),
            WebSearchResult(title: "C", url: "https://c.example", summary: "正文", site: "c.example")
        ])
        XCTAssertThrowsError(try TavilyCompatibleSearchProvider().parse(Data("{}".utf8))) { XCTAssertEqual($0 as? WebSearchError, .badResponse) }

        let items = [300, 100].map { WebSearchResult(title: "t", url: "https://a.example", summary: String(repeating: "字", count: $0)) }
        XCTAssertFalse(WebSearchPolicy.fitted(items, budget: 400).truncated)
        let fitted = WebSearchPolicy.fitted(items, budget: 200)
        XCTAssertTrue(fitted.truncated)
        XCTAssertEqual(fitted.results.map(\.summary.count), [151, 51])
    }

    func testFailuresBecomeToolResults() async throws {
        let service = try makeService(enabled: true)
        for (status, code) in [(401, "search_unauthorized"), (403, "search_unauthorized"), (402, "search_insufficient_balance"),
                               (429, "search_unavailable"), (503, "search_unavailable")]
        {
            transport.status = status
            let result = try await service.execute(query: "a", turnID: UUID())
            XCTAssertEqual(result.code, code)
            XCTAssertEqual(result.retryable, false)
        }
        transport.error = URLError(.timedOut)
        let timeout = try await service.execute(query: "a", turnID: UUID())
        XCTAssertEqual(timeout.code, "search_timeout")
        transport.error = nil
        transport.status = 200
        transport.response = #"{"results":[]}"#
        let empty = try await service.execute(query: "a", turnID: UUID())
        XCTAssertTrue(empty.ok)
        XCTAssertEqual(empty.code, "web_search_empty")
    }
}
