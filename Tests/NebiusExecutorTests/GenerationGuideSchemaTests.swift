// Copyright 2026 BNC Consulting
// SPDX-License-Identifier: Apache-2.0
#if compiler(>=6.4)
  import Foundation
  import FoundationModels
  import NebiusAPI
  @testable import NebiusForFoundationModels
  import Testing

  @Suite struct GenerationGuideSchemaTests {
    @Test func allGuideFamiliesSurviveWireEncoding() throws {
      guard #available(macOS 27.0, iOS 27.0, *) else { return }
      let root = DynamicGenerationSchema(
        name: "Guides",
        properties: [
          .init(name: "word", schema: .init(type: String.self, guides: [.pattern(/[a-z]{7,8}/)])),
          .init(name: "fixed", schema: .init(type: String.self, guides: [.constant("yes")])),
          .init(
            name: "choice", schema: .init(type: String.self, guides: [.anyOf(["red", "blue"])])),
          .init(name: "integer", schema: .init(type: Int.self, guides: [.range(-2...4)])),
          .init(
            name: "single",
            schema: .init(type: Float.self, guides: [.minimum(-1.5), .maximum(2.5)])),
          .init(name: "double", schema: .init(type: Double.self, guides: [.range(-0.25...0.75)])),
          .init(name: "decimal", schema: .init(type: Decimal.self, guides: [.range(-0.5...1.5)])),
          .init(
            name: "values",
            schema: .init(
              type: [Int].self,
              guides: [.count(1...3), .element(.minimum(0)), .element(.maximum(10))])),
          .init(name: "minimum", schema: .init(type: String.self, guides: [.pattern(/a+/)])),
          .init(
            name: "preciseInt",
            schema: .init(
              type: Int.self,
              guides: [.minimum(9_007_199_254_740_993)])),
          .init(
            name: "preciseDecimal",
            schema: .init(
              type: Decimal.self,
              guides: [.minimum(Decimal(string: "0.1234567890123456789012345678")!)])),
        ])
      let schema = try GenerationSchema(root: root, dependencies: [])
      let model = NebiusLanguageModel(
        name: .custom(id: "fixture", capabilities: [.structuredOutput]),
        auth: .proxied(headers: [:]))
      let executor = try NebiusExecutor(configuration: model.executorConfiguration)
      let encoded = try executor.schemaJSON(schema)
      // Encode the actual response_format payload, not only the intermediate Foundation Models schema.
      let body = try JSONEncoder().encode(ResponseFormat(name: "Guides", generatedSchema: encoded))
      let object = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
      let format = try #require(object["json_schema"] as? [String: Any])
      let wire = try #require(format["schema"] as? [String: Any])
      let properties = try #require(wire["properties"] as? [String: [String: Any]])
      #expect(properties["word"]?["pattern"] as? String == "[a-z]{7,8}")
      #expect(properties["minimum"]?["pattern"] as? String == "a+")
      #expect(
        properties["fixed"]?["const"] as? String == "yes"
          || properties["fixed"]?["enum"] as? [String] == ["yes"])
      #expect(Set(properties["choice"]?["enum"] as? [String] ?? []) == Set(["red", "blue"]))
      for (key, minimum, maximum) in [
        ("integer", -2.0, 4.0), ("single", -1.5, 2.5),
        ("double", -0.25, 0.75), ("decimal", -0.5, 1.5),
      ] {
        #expect((properties[key]?["minimum"] as? NSNumber)?.doubleValue == minimum)
        #expect((properties[key]?["maximum"] as? NSNumber)?.doubleValue == maximum)
      }
      #expect(properties["values"]?["minItems"] as? Int == 1)
      #expect(properties["values"]?["maxItems"] as? Int == 3)
      let items = try #require(properties["values"]?["items"] as? [String: Any])
      #expect(items["minimum"] as? Int == 0)
      #expect(items["maximum"] as? Int == 10)
      #expect(wire["additionalProperties"] as? Bool == false)
      #expect(wire["x-order"] == nil)
      let tool = ChatTool(name: "Guides", description: "Test", generatedParameters: encoded)
      // Reading the Double-based public views must leave precise encoding intact.
      let formatView = ResponseFormat(name: "Guides", generatedSchema: encoded)
      #expect(tool.function.parameters == formatView.jsonSchema.schema)
      let toolBody = try JSONEncoder().encode(tool)
      let toolObject = try #require(JSONSerialization.jsonObject(with: toolBody) as? [String: Any])
      let function = try #require(toolObject["function"] as? [String: Any])
      let parameters = try #require(function["parameters"] as? NSDictionary)
      #expect(parameters.isEqual(to: wire))
      let integer = try #require(properties["preciseInt"]?["minimum"] as? NSNumber)
      #expect(integer.stringValue == "9007199254740993")
      let decimal = try #require(properties["preciseDecimal"]?["minimum"] as? NSNumber)
      // Foundation Models currently represents Decimal schema bounds as Double internally.
      // Compare with the bound received from Foundation Models.
      let foundation = try #require(
        JSONSerialization.jsonObject(with: JSONEncoder().encode(schema)) as? [String: Any])
      let foundationProperties = try #require(foundation["properties"] as? [String: [String: Any]])
      let foundationDecimal = try #require(
        foundationProperties["preciseDecimal"]?["minimum"] as? NSNumber)
      #expect(decimal == foundationDecimal)
    }

    @Test func preciseNumbersRoundTripWithoutChangingOrdinaryNumbers() throws {
      for literal in [
        "9007199254740993", "-9223372036854775808", "9223372036854775807",
        "0.1234567890123456789012345678",
      ] {
        let original = Data(literal.utf8)
        let value = try JSONDecoder().decode(SchemaValue.self, from: original)
        let encoded = try JSONEncoder().encode(value)
        #expect(
          try JSONDecoder().decode(Decimal.self, from: encoded)
            == JSONDecoder().decode(Decimal.self, from: original))
      }
      for number in [0.0, -1, 0.1, 1e100, -1e-100, 1e250, 1e-250] {
        let schema = try JSONDecoder().decode(SchemaValue.self, from: JSONEncoder().encode(number))
        let roundTrip = try JSONDecoder().decode(Double.self, from: JSONEncoder().encode(schema))
        #expect(roundTrip == number)
        let value = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(number))
        #expect(value == .number(number))
      }
    }

    private static let guidedModels = NebiusModelCatalog.generative.filter {
      $0.capabilities.contains(.structuredOutput)
    }

    @available(macOS 27.0, iOS 27.0, *)
    private func sampleRequest(for entry: NebiusCatalogModel) throws -> ChatCompletionRequest {
      let schema = try GenerationSchema(
        root: DynamicGenerationSchema(
          name: "Sample",
          properties: [
            .init(name: "code", schema: .init(type: String.self, guides: [.pattern(/[A-Z]{3}/)])),
            .init(name: "score", schema: .init(type: Int.self, guides: [.range(2...5)])),
            .init(
              name: "values",
              schema: .init(
                type: [Int].self,
                guides: [
                  .count(2...2), .element(.minimum(1)), .element(.maximum(9)),
                ])),
          ]), dependencies: [])
      let name = try #require(entry.languageModel)
      let model = NebiusLanguageModel(name: name, auth: .proxied(headers: [:]))
      let executor = try NebiusExecutor(configuration: model.executorConfiguration)
      let format = ResponseFormat(name: "Sample", generatedSchema: try executor.schemaJSON(schema))
      return ChatCompletionRequest(
        model: name.id,
        messages: [
          .init(
            role: .user,
            content: .text(
              "Return one JSON object matching the supplied schema. Use short sample values. No explanation."
            ))
        ],
        maxCompletionTokens: 512, responseFormat: format)
    }

    @Test func catalogRequestsCarryConstraints() throws {
      guard #available(macOS 27.0, iOS 27.0, *) else { return }
      let client = try NebiusClient(headers: [:])
      #expect(!Self.guidedModels.isEmpty)
      for entry in Self.guidedModels {
        let request = try client.makeURLRequest(sampleRequest(for: entry))
        let payload = try #require(request.httpBody)
        let body = try #require(JSONSerialization.jsonObject(with: payload) as? [String: Any])
        #expect(body["model"] as? String == entry.id)
        let format = try #require(body["response_format"] as? [String: Any])
        let json = try #require(format["json_schema"] as? [String: Any])
        #expect(json["strict"] as? Bool == true)
        let schema = try #require(json["schema"] as? [String: Any])
        let fields = try #require(schema["properties"] as? [String: [String: Any]])
        #expect(fields["code"]?["pattern"] as? String == "[A-Z]{3}")
        #expect(fields["score"]?["minimum"] as? Int == 2)
        #expect(fields["score"]?["maximum"] as? Int == 5)
        let items = try #require(fields["values"]?["items"] as? [String: Any])
        #expect(items["minimum"] as? Int == 1)
        #expect(items["maximum"] as? Int == 9)
      }
    }

    /// Explicit opt-in only. Uses one paid request per catalog model advertising JSON mode.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEBIUS_LIVE_SCHEMA_TEST"] == "1"))
    func liveStructuredOutput() async throws {
      guard #available(macOS 27.0, iOS 27.0, *) else { return }
      guard let key = ProcessInfo.processInfo.environment["NEBIUS_API_KEY"], !key.isEmpty else {
        Issue.record("Set NEBIUS_API_KEY for the live schema test")
        return
      }
      struct Sample: Decodable {
        let code: String
        let score: Int
        let values: [Int]
      }
      let client = try NebiusClient(headers: ["Authorization": "Bearer \(key)"])
      for entry in Self.guidedModels {
        do {
          var answer = ""
          for try await chunk in client.stream(try sampleRequest(for: entry)) {
            answer += chunk.choices.first?.delta.content ?? ""
          }
          let data = Data(answer.utf8)
          let result = try JSONDecoder().decode(Sample.self, from: data)
          let fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
          guard fields.count == 3, result.code.wholeMatch(of: /[A-Z]{3}/) != nil,
            (2...5).contains(result.score), result.values.count == 2,
            result.values.allSatisfy({ (1...9).contains($0) })
          else {
            Issue.record("Invalid structured response from \(entry.id)")
            continue
          }
          print("Validated structured response from \(entry.id)")
        } catch NebiusTransportError.httpError(let status, _) {
          Issue.record("HTTP \(status) from \(entry.id)")
        } catch {
          Issue.record("Failed to validate \(entry.id) (\(type(of: error)))")
        }
      }
    }
  }
#endif
