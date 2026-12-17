// Copyright 2026 BNC Consulting
// SPDX-License-Identifier: Apache-2.0

import Foundation
import TavilyAPI

#if canImport(FoundationModels)
  import FoundationModels
  import TavilyForFoundationModels
#endif

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

private struct TestFailure: LocalizedError, CustomStringConvertible {
  let description: String
  var errorDescription: String? { description }
}

@main
struct TavilyAPITests {
  static func main() async throws {
    try endpointAndHeaders()
    try requestEncoding()
    try responseDecoding()
    try validation()
    try searchOptions()
    try await keylessAccess()
    try await usage()
    try await retryAfter()
    try await transportSuccess()
    try await transportError()
    try await researchPolling()
    try await researchStreaming()
    #if canImport(FoundationModels)
      if #available(macOS 26.0, iOS 26.0, visionOS 26.0, watchOS 26.0, *) {
        try await toolOutput()
      }
    #endif
    print("TavilyAPITests: all tests passed")
  }

  private static func expect(
    _ condition: @autoclosure () -> Bool,
    _ message: String
  ) throws {
    guard condition() else { throw TestFailure(description: message) }
  }

  private static func endpointAndHeaders() throws {
    let client = try TavilyClient(
      auth: .apiKey("tvly-test"),
      projectID: "project",
      sessionID: "session",
      humanID: "human"
    )
    let request = try client.makeURLRequest(TavilySearchRequest(query: "Swift"))
    try expect(request.url?.absoluteString == "https://api.tavily.com/search", "Wrong endpoint")
    try expect(
      request.value(forHTTPHeaderField: "Authorization") == "Bearer tvly-test",
      "Missing Tavily authorization"
    )
    try expect(request.value(forHTTPHeaderField: "X-Project-ID") == "project", "Missing project")
    try expect(request.value(forHTTPHeaderField: "X-Session-Id") == "session", "Missing session")
    try expect(request.value(forHTTPHeaderField: "X-Human-Id") == "human", "Missing human")

    let proxy = try TavilyClient(
      auth: .proxied(headers: ["X-App-Token": "test"]),
      baseURL: URL(string: "https://example.com/tavily")!
    )
    let proxyRequest = try proxy.makeCrawlURLRequest(
      TavilyCrawlRequest(url: "https://swift.org")
    )
    try expect(
      proxyRequest.url?.absoluteString == "https://example.com/tavily/crawl",
      "Wrong proxy endpoint"
    )
    try expect(
      proxyRequest.value(forHTTPHeaderField: "X-App-Token") == "test",
      "Proxy headers were not forwarded"
    )
  }

  private static func requestEncoding() throws {
    let client = try TavilyClient(auth: .apiKey("test"))
    let search = try client.makeURLRequest(
      TavilySearchRequest(
        query: "Foundation Models",
        searchDepth: .advanced,
        chunksPerSource: 2,
        maxResults: 5,
        topic: .news,
        timeRange: .week,
        includePublishedDate: true,
        includeUsage: true,
        safeSearch: true
      )
    )
    let json = try object(search.httpBody)
    try expect(json["search_depth"] as? String == "advanced", "Wrong search depth")
    try expect(json["max_results"] as? Int == 5, "Wrong search result limit")
    try expect(json["include_answer"] as? Bool == false, "Answer should be disabled")
    try expect(json["include_raw_content"] as? Bool == false, "Raw content should be disabled")

    let extract = try client.makeURLRequest(
      TavilyExtractRequest(
        urls: ["https://developer.apple.com"],
        query: "Foundation Models tools",
        chunksPerSource: 3
      )
    )
    let extractJSON = try object(extract.httpBody)
    try expect(extractJSON["urls"] as? [String] == ["https://developer.apple.com"], "Wrong URLs")
    try expect(extractJSON["chunks_per_source"] as? Int == 3, "Wrong extract chunks")

    let map = try client.makeMapURLRequest(
      TavilyMapRequest(url: "https://docs.tavily.com", maxDepth: 2, allowExternal: false)
    )
    try expect(map.url?.path.hasSuffix("/map") == true, "Wrong Map endpoint")

    let research = try client.makeResearchURLRequest(
      TavilyResearchRequest(input: "Compare model providers", outputLength: .short)
    )
    let researchJSON = try object(research.httpBody)
    try expect(researchJSON["citation_format"] as? String == "numbered", "Wrong citations")
    try expect(researchJSON["output_length"] as? String == "short", "Wrong output length")
  }

  private static func responseDecoding() throws {
    let searchData = Data(
      #"{"query":"Swift","results":[{"title":"Swift","url":"https://swift.org","content":"A language","score":0.9}],"response_time":0.2,"request_id":"req"}"#
        .utf8
    )
    let search = try JSONDecoder().decode(TavilySearchResponse.self, from: searchData)
    try expect(search.results.first?.url == "https://swift.org", "Search result was not decoded")
    try expect(search.answer == nil, "Missing answer should remain optional")

    let researchData = Data(
      #"{"request_id":"r1","status":"completed","content":{"company":"Acme"},"sources":[{"title":"Acme","url":"https://example.com"}],"response_time":1.5}"#
        .utf8
    )
    let research = try JSONDecoder().decode(TavilyResearchCompleted.self, from: researchData)
    try expect(
      research.content.promptText.contains("Acme"),
      "Structured research content was not decoded"
    )

    let extractData = Data(
      #"{"results":[{"url":"https://example.com","raw_content":"Page"}],"failed_results":[],"request_id":"e1"}"#
        .utf8
    )
    let extract = try JSONDecoder().decode(TavilyExtractResponse.self, from: extractData)
    try expect(extract.results?.first?.rawContent == "Page", "Extract result was not decoded")

    let mapData = Data(
      #"{"base_url":"https://example.com","results":["https://example.com/docs"]}"#.utf8
    )
    let map = try JSONDecoder().decode(TavilyMapResponse.self, from: mapData)
    try expect(map.results == ["https://example.com/docs"], "Map result was not decoded")

    let crawlData = Data(
      #"{"base_url":"https://example.com","results":[{"url":"https://example.com/docs","raw_content":"Docs"}]}"#
        .utf8
    )
    let crawl = try JSONDecoder().decode(TavilyCrawlResponse.self, from: crawlData)
    try expect(crawl.results?.first?.rawContent == "Docs", "Crawl result was not decoded")
  }

  private static func validation() throws {
    do {
      _ = try TavilyClient(auth: .apiKey(""))
      throw TestFailure(description: "An empty API key was accepted")
    } catch TavilyAPIError.missingCredential {}

    do {
      _ = try TavilyClient(
        auth: .apiKey("test"),
        baseURL: URL(string: "http://api.tavily.com")!
      )
      throw TestFailure(description: "An insecure endpoint was accepted")
    } catch TavilyAPIError.invalidBaseURL {}

    let client = try TavilyClient(auth: .apiKey("test"))
    do {
      _ = try client.makeURLRequest(
        TavilySearchRequest(query: "Swift", searchDepth: .fast, safeSearch: true)
      )
      throw TestFailure(description: "An incompatible safe search request was accepted")
    } catch TavilyAPIError.invalidRequest {}
  }

  private static func searchOptions() throws {
    let client = try TavilyClient(auth: .keyless)
    let ordinary = try object(client.makeURLRequest(TavilySearchRequest(query: "Swift")).httpBody)
    try expect(ordinary["max_age_hours"] == nil, "Freshness must be opt-in")
    try expect(ordinary["search_depth"] as? String == "basic", "Preserve ordinary defaults")
    for (mode, age) in zip(TavilyDomainMode.allCases, [-1, 0, 1, 720]) {
      let request = TavilySearchRequest(
        query: "Swift", maxAgeHours: age, includeDomains: ["swift.org"],
        includeDomainsMode: mode, autoParameters: true)
      let json = try object(client.makeURLRequest(request).httpBody)
      try expect(json["max_age_hours"] as? Int == age, "Invalid cache age encoding")
      try expect(json["include_domains_mode"] as? String == mode.rawValue, "Wrong domain mode")
      try expect(json["auto_parameters"] as? Bool == true, "Missing auto configuration")
      try expect(json["search_depth"] == nil && json["topic"] == nil, "Let Tavily choose defaults")
    }
    for raw in ["restrict", "prefer", "filter", "boost"] {
      try expect(TavilyDomainMode(rawValue: raw) != nil, "Unknown domain mode")
    }
    var toggled = TavilySearchRequest(query: "Swift")
    toggled.autoParameters = true
    toggled.topic = .news
    let automatic = try object(client.makeURLRequest(toggled).httpBody)
    try expect(
      automatic["search_depth"] == nil && automatic["topic"] as? String == "news",
      "Changing automatic selection must preserve explicit overrides only")
    let fixed = TavilySearchRequest(
      query: "Swift", searchDepth: .basic, topic: .general, autoParameters: true)
    let json = try object(client.makeURLRequest(fixed).httpBody)
    try expect(
      json["search_depth"] as? String == "basic" && json["topic"] as? String == "general",
      "Auto parameters cannot override explicit settings")
    for invalid in [
      TavilySearchRequest(query: "Swift", maxAgeHours: -2),
      TavilySearchRequest(query: "Swift", maxAgeHours: 721),
      TavilySearchRequest(query: "Swift", includeDomainsMode: .prefer),
    ] {
      do {
        _ = try client.makeURLRequest(invalid)
        throw TestFailure(description: "Invalid search configuration accepted")
      } catch TavilyAPIError.invalidRequest {}
    }
  }

  private static func keylessAccess() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [MockURLProtocol.self]
    configuration.httpAdditionalHeaders = ["authorization": "Bearer never-send"]
    let calls = LockedCounter()
    MockURLProtocol.handler = { request in
      _ = calls.increment()
      try expect(request.value(forHTTPHeaderField: "Authorization") == nil, "Key leaked")
      try expect(
        request.value(forHTTPHeaderField: "X-Tavily-Access-Mode") == "keyless",
        "Missing keyless header")
      let body =
        request.url?.path == "/search"
        ? #"{"query":"Swift","results":[],"auto_parameters":{"topic":"general","extra":[true,1]}}"#
        : #"{"results":[{"url":"https://swift.org","raw_content":"Page","published_date":null}]}"#
      return (
        HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!,
        Data(body.utf8)
      )
    }
    let client = try TavilyClient(auth: .keyless, sessionConfiguration: configuration)
    let search = try await client.search(.init(query: "Swift", autoParameters: true))
    try expect(search.autoParameters?["topic"] == .string("general"), "Missing selected topic")
    try expect(
      search.autoParameters?["extra"] == .array([.bool(true), .number(1)]),
      "Unexpected auto parameter fields must survive decoding")
    let extract = try await client.extract(
      .init(urls: ["https://swift.org"], includePublishedDate: true))
    try expect(
      extract.results?.count == 1 && extract.results?.first?.publishedDate == nil,
      "Undated extracts are valid")
    try expect(
      configuration.httpAdditionalHeaders?["authorization"] != nil, "Mutated caller config")
    do {
      _ = try await client.usage()
      throw TestFailure(description: "Keyless Usage accepted")
    } catch TavilyAPIError.invalidRequest {}
    do {
      _ = try await client.researchStatus(requestID: "r1")
      throw TestFailure(description: "Keyless research polling accepted")
    } catch TavilyAPIError.invalidRequest {}
    do {
      _ = try client.makeMapURLRequest(.init(url: "https://swift.org"))
      throw TestFailure(description: "Keyless Map accepted")
    } catch TavilyAPIError.invalidRequest {}
    do {
      _ = try client.makeCrawlURLRequest(.init(url: "https://swift.org"))
      throw TestFailure(description: "Keyless Crawl accepted")
    } catch TavilyAPIError.invalidRequest {}
    do {
      _ = try client.makeResearchURLRequest(.init(input: "Swift"))
      throw TestFailure(description: "Keyless Research accepted")
    } catch TavilyAPIError.invalidRequest {}
    try expect(calls.value == 2, "Reject unsupported operations before transport")
  }

  private static func usage() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [MockURLProtocol.self]
    MockURLProtocol.handler = { request in
      try expect(
        request.url?.path == "/usage" && request.httpMethod == "GET"
          && request.httpBody == nil, "Usage must be a bodyless GET")
      try expect(
        request.value(forHTTPHeaderField: "Authorization") == "Bearer test"
          && request.value(forHTTPHeaderField: "X-Project-ID") == "project", "Usage headers")
      let data = Data(
        """
        {"key":{"usage":18,"limit":null,"extract_usage":3,"search_usage":15},
         "account":{"current_plan":"Researcher","plan_usage":98,"plan_limit":1000,
         "paygo_usage":0,"paygo_limit":null,"crawl_usage":2,"map_usage":8,"research_usage":4}}
        """.utf8)
      return (
        HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!,
        data
      )
    }
    let client = try TavilyClient(
      auth: .apiKey("test"), projectID: "project",
      sessionConfiguration: configuration)
    let response = try await client.usage()
    try expect(
      response.key.usage == 18 && response.key.limit == nil
        && response.key.searchUsage == 15 && response.key.extractUsage == 3, "Key usage")
    try expect(
      response.account.currentPlan == "Researcher" && response.account.planUsage == 98
        && response.account.planLimit == 1000 && response.account.paygoUsage == 0
        && response.account.researchUsage == 4 && response.account.mapUsage == 8
        && response.account.crawlUsage == 2, "Account usage")
  }

  private static func retryAfter() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [MockURLProtocol.self]
    let client = try TavilyClient(auth: .keyless, sessionConfiguration: configuration)
    let calls = LockedCounter()
    let cases: [(Int, String?, TimeInterval?)] = [
      (434, "60", 60), (434, nil, nil), (429, "invalid", nil),
      (429, "Wed, 21 Oct 2015 07:28:00 GMT", 0), (429, "3", 3),
    ]
    for (status, header, expected) in cases {
      MockURLProtocol.handler = { request in
        _ = calls.increment()
        return (
          HTTPURLResponse(
            url: request.url!, statusCode: status, httpVersion: nil,
            headerFields: header.map { ["Retry-After": $0] })!,
          Data(#"{"detail":"busy","request_id":"r1"}"#.utf8)
        )
      }
      do {
        _ = try await client.search(.init(query: "Swift", maxAgeHours: 0))
        throw TestFailure(description: "Expected a capacity or quota failure")
      } catch let error as TavilyAPIError {
        try expect(
          error.statusCode == status && error.retryAfterSeconds == expected,
          "Incorrect retry delay or status")
        try expect(error.isFlexTierCapacityExceeded == (status == 434), "Wrong capacity error")
        try expect(
          error.localizedDescription.contains("busy")
            && error.localizedDescription.contains("r1"), "Lost retry metadata")
      }
    }
    try expect(calls.value == cases.count, "Do not automatically repeat failed requests")
  }

  private static func transportSuccess() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [MockURLProtocol.self]
    MockURLProtocol.handler = { request in
      let body = Data(
        #"{"query":"Swift","results":[],"response_time":0.1,"request_id":"ok"}"#.utf8
      )
      return (
        HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!,
        body
      )
    }
    let client = try TavilyClient(
      auth: .apiKey("test"),
      sessionConfiguration: configuration
    )
    let response = try await client.search(TavilySearchRequest(query: "Swift"))
    try expect(response.requestID == "ok", "Transport response was not decoded")
  }

  private static func transportError() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [MockURLProtocol.self]
    MockURLProtocol.handler = { request in
      let body = Data(#"{"detail":{"error":"Rate limit exceeded"},"request_id":"limit"}"#.utf8)
      return (
        HTTPURLResponse(url: request.url!, statusCode: 429, httpVersion: nil, headerFields: nil)!,
        body
      )
    }
    let client = try TavilyClient(
      auth: .apiKey("test"),
      sessionConfiguration: configuration
    )
    do {
      _ = try await client.search(TavilySearchRequest(query: "Swift"))
      throw TestFailure(description: "Expected a Tavily HTTP error")
    } catch TavilyAPIError.httpError(let status, let message, let requestID) {
      try expect(status == 429, "Wrong HTTP error status")
      try expect(message == "Rate limit exceeded", "Tavily error message was lost")
      try expect(requestID == "limit", "Tavily request ID was lost")
    }
  }

  private static func researchPolling() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [MockURLProtocol.self]
    let counter = LockedCounter()
    MockURLProtocol.handler = { request in
      if request.httpMethod == "POST" {
        let body = Data(
          #"{"request_id":"research-1","created_at":"2026-09-15T00:00:00Z","status":"pending","input":"Swift","model":"mini","response_time":0.1}"#
            .utf8
        )
        return (
          HTTPURLResponse(url: request.url!, statusCode: 201, httpVersion: nil, headerFields: nil)!,
          body
        )
      }
      let call = counter.increment()
      if call == 1 {
        let body = Data(
          #"{"request_id":"research-1","status":"in_progress","response_time":0.1}"#.utf8
        )
        return (
          HTTPURLResponse(url: request.url!, statusCode: 202, httpVersion: nil, headerFields: nil)!,
          body
        )
      }
      let body = Data(
        #"{"request_id":"research-1","status":"completed","content":"Report","sources":[{"title":"Swift","url":"https://swift.org"}],"response_time":1.0}"#
          .utf8
      )
      return (
        HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!,
        body
      )
    }
    let client = try TavilyClient(
      auth: .apiKey("test"),
      sessionConfiguration: configuration
    )
    let result = try await client.research(
      TavilyResearchRequest(input: "Swift"),
      pollingInterval: 0.001,
      timeout: 2
    )
    try expect(result.content.promptText == "Report", "Research polling lost the report")
    try expect(counter.value == 2, "Research polling did not wait for completion")
  }

  private static func researchStreaming() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [MockURLProtocol.self]
    MockURLProtocol.handler = { request in
      let body = Data(
        """
        data: {"id":"event-1","object":"chat.completion.chunk","choices":[{"delta":{"role":"assistant","content":"Bonjour"}}]}

        event: done

        """.utf8
      )
      let response = HTTPURLResponse(
        url: request.url!,
        statusCode: 200,
        httpVersion: nil,
        headerFields: ["Content-Type": "text/event-stream"]
      )!
      return (response, body)
    }
    let client = try TavilyClient(
      auth: .apiKey("test"),
      sessionConfiguration: configuration
    )
    var chunkCount = 0
    var sawDone = false
    for try await event in client.researchStream(TavilyResearchRequest(input: "Swift")) {
      switch event {
      case .chunk(let chunk):
        chunkCount += 1
        try expect(chunk.id == "event-1", "Wrong research stream chunk")
      case .failure(let message):
        throw TestFailure(description: "Unexpected research stream failure: \(message)")
      case .done:
        sawDone = true
      }
    }
    try expect(chunkCount == 1, "Research stream did not emit its chunk")
    try expect(sawDone, "Research stream did not emit done")
  }

  #if canImport(FoundationModels)
    @available(macOS 26.0, iOS 26.0, visionOS 26.0, watchOS 26.0, *)
    private static func toolOutput() async throws {
      let configuration = URLSessionConfiguration.ephemeral
      configuration.protocolClasses = [MockURLProtocol.self]
      MockURLProtocol.handler = { request in
        let body = Data(
          #"{"query":"Swift","results":[{"title":"Swift.org","url":"https://swift.org","content":"Official Swift information","published_date":"Mon, 14 Sep 2026 10:00:00 GMT"}]}"#
            .utf8
        )
        return (
          HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!,
          body
        )
      }
      let client = try TavilyClient(
        auth: .apiKey("test"),
        sessionConfiguration: configuration
      )
      let tool = TavilySearchTool(client: client)
      let output = try await tool.call(arguments: .init(query: "Swift"))
      try expect(output.contains("untrusted web content"), "Tool output lost its safety warning")
      try expect(output.contains("https://swift.org"), "Tool output lost the source URL")
      try expect(output.contains("Official Swift information"), "Tool output lost its evidence")

      let boundedTool = TavilySearchTool(
        client: client,
        configuration: .init(
          output: .init(maximumCharacters: 80, maximumItems: 1)
        )
      )
      let bounded = try await boundedTool.call(arguments: .init(query: "Swift"))
      try expect(bounded.count <= 80, "Tool output exceeded its configured character limit")
      try expect(bounded.contains("Output truncated"), "Truncated tool output was not marked")

      MockURLProtocol.handler = { request in
        let json = try object(bodyData(request))
        let body: String
        if request.url?.path == "/search" {
          try expect(
            json["max_age_hours"] as? Int == 6
              && json["include_domains_mode"] as? String == "prefer"
              && json["auto_parameters"] as? Bool == true && json["search_depth"] == nil,
            "Search tool lost its policy")
          body = #"{"query":"Swift","results":[]}"#
        } else {
          try expect(json["include_published_date"] as? Bool == true, "Missing publication flag")
          body =
            #"{"results":[{"url":"https://swift.org","raw_content":"Swift","published_date":"2026-09-14"}]}"#
        }
        return (
          HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!,
          Data(body.utf8)
        )
      }
      let automatic = TavilySearchTool(
        client: client,
        configuration: .init(
          maxAgeHours: 6, includeDomains: ["swift.org"], includeDomainsMode: .prefer,
          autoParameters: true))
      _ = try await automatic.call(arguments: .init(query: "Swift"))
      let extract = TavilyExtractTool(
        client: client, configuration: .init(includePublishedDate: true))
      let page = try await extract.call(
        arguments: .init(urls: ["https://swift.org"], query: "Swift"))
      try expect(page.contains("Published: 2026-09-14"), "Missing publication date in tool output")
    }
  #endif

  // URLSession may move the body to a stream before URLProtocol receives it.
  private static func bodyData(_ request: URLRequest) throws -> Data? {
    guard let stream = request.httpBodyStream else { return request.httpBody }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while true {
      let count = stream.read(&buffer, maxLength: buffer.count)
      guard count >= 0 else { throw TestFailure(description: "Failed to read request stream") }
      if count == 0 { return data }
      data.append(contentsOf: buffer.prefix(count))
    }
  }

  private static func object(_ data: Data?) throws -> [String: Any] {
    guard let data,
      let value = try JSONSerialization.jsonObject(with: data) as? [String: Any]
    else {
      throw TestFailure(description: "Request body is missing or invalid")
    }
    return value
  }
}

private final class MockURLProtocol: URLProtocol, @unchecked Sendable {
  nonisolated(unsafe) static var handler: @Sendable (URLRequest) throws -> (HTTPURLResponse, Data) =
    { request in
      throw TestFailure(
        description: "No mock handler for \(request.url?.absoluteString ?? "request")")
    }

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    do {
      let (response, data) = try Self.handler(request)
      client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
      client?.urlProtocol(self, didLoad: data)
      client?.urlProtocolDidFinishLoading(self)
    } catch {
      client?.urlProtocol(self, didFailWithError: error)
    }
  }

  override func stopLoading() {}
}

private final class LockedCounter: @unchecked Sendable {
  private let lock = NSLock()
  private var storage = 0

  func increment() -> Int {
    lock.lock()
    defer { lock.unlock() }
    storage += 1
    return storage
  }

  var value: Int {
    lock.lock()
    defer { lock.unlock() }
    return storage
  }
}
