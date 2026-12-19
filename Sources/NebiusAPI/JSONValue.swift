// Copyright 2026 BNC Consulting
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// A Sendable representation of arbitrary JSON used by tool and output schemas.
public enum JSONValue: Codable, Equatable, Sendable {
  case null
  case bool(Bool)
  case number(Double)
  case string(String)
  case array([JSONValue])
  case object([String: JSONValue])

  public init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    if container.decodeNil() {
      self = .null
    } else if let value = try? container.decode(Bool.self) {
      self = .bool(value)
    } else if let value = try? container.decode(Double.self) {
      self = .number(value)
    } else if let value = try? container.decode(String.self) {
      self = .string(value)
    } else if let value = try? container.decode([JSONValue].self) {
      self = .array(value)
    } else if let value = try? container.decode([String: JSONValue].self) {
      self = .object(value)
    } else {
      throw DecodingError.dataCorruptedError(
        in: container,
        debugDescription: "Value is not valid JSON"
      )
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case .null:
      try container.encodeNil()
    case .bool(let value):
      try container.encode(value)
    case .number(let value):
      try container.encode(value)
    case .string(let value):
      try container.encode(value)
    case .array(let value):
      try container.encode(value)
    case .object(let value):
      try container.encode(value)
    }
  }

  public static func encode<T: Encodable>(_ value: T) throws -> JSONValue {
    let data = try JSONEncoder().encode(value)
    return try JSONDecoder().decode(JSONValue.self, from: data)
  }
}

/// Internal transport for generated schemas. A public JSONValue keeps its original
/// six cases, while schema bounds can pass through without rounding to Double.
package enum SchemaValue: Codable, Equatable, Sendable {
  case object([String: SchemaValue])
  case array([SchemaValue])
  case number(Decimal)
  case value(JSONValue)

  package init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let object = try? container.decode([String: SchemaValue].self) {
      self = .object(object)
    } else if let array = try? container.decode([SchemaValue].self) {
      self = .array(array)
    } else if let number = try? container.decode(Decimal.self) {
      self = .number(number)
    } else {
      // Includes floating point values outside Decimal's exponent range.
      self = .value(try container.decode(JSONValue.self))
    }
  }

  package func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case .object(let object): try container.encode(object)
    case .array(let array): try container.encode(array)
    case .number(let number): try container.encode(number)
    case .value(let value): try container.encode(value)
    }
  }

  /// Legacy views of tool and response schemas use Double. Encoding bypasses
  /// this view so reading a property never changes the outgoing schema.
  var jsonValue: JSONValue {
    switch self {
    case .object(let object): .object(object.mapValues(\.jsonValue))
    case .array(let array): .array(array.map(\.jsonValue))
    case .number(let number): .number(NSDecimalNumber(decimal: number).doubleValue)
    case .value(let value): value
    }
  }
}
