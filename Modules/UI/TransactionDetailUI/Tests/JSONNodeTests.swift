import Foundation
import Testing
@testable import TransactionDetailUI

struct JSONNodeParsingTests {
  @Test
  func `parse string value`() {
    let data = Data("\"hello\"".utf8)
    let node = JSONNode.parse(data)

    guard case let .string(_, value) = node else {
      Issue.record("Expected .string, got \(String(describing: node))")
      return
    }
    #expect(value == "hello")
  }

  @Test
  func `parse number integer`() {
    let data = Data("42".utf8)
    let node = JSONNode.parse(data)

    guard case let .number(_, value) = node else {
      Issue.record("Expected .number, got \(String(describing: node))")
      return
    }
    #expect(value.intValue == 42)
  }

  @Test
  func `parse number decimal`() {
    let data = Data("3.14".utf8)
    let node = JSONNode.parse(data)

    guard case let .number(_, value) = node else {
      Issue.record("Expected .number, got \(String(describing: node))")
      return
    }
    #expect(abs(value.doubleValue - 3.14) < 1e-10)
  }

  @Test
  func `parse bool true`() {
    let data = Data("true".utf8)
    let node = JSONNode.parse(data)

    guard case let .bool(_, value) = node else {
      Issue.record("Expected .bool, got \(String(describing: node))")
      return
    }
    #expect(value == true)
  }

  @Test
  func `parse bool false`() {
    let data = Data("false".utf8)
    let node = JSONNode.parse(data)

    guard case let .bool(_, value) = node else {
      Issue.record("Expected .bool, got \(String(describing: node))")
      return
    }
    #expect(value == false)
  }

  @Test
  func `parse null`() {
    let data = Data("null".utf8)
    let node = JSONNode.parse(data)

    guard case .null = node else {
      Issue.record("Expected .null, got \(String(describing: node))")
      return
    }
  }

  @Test
  func `parse empty object`() {
    let data = Data("{}".utf8)
    let node = JSONNode.parse(data)

    guard case let .object(_, children) = node else {
      Issue.record("Expected .object, got \(String(describing: node))")
      return
    }
    #expect(children.isEmpty)
  }

  @Test
  func `parse simple object`() {
    let json = """
      {"name": "Alice", "age": 30}
      """
    let data = Data(json.utf8)
    let node = JSONNode.parse(data)

    guard case let .object(_, children) = node else {
      Issue.record("Expected .object, got \(String(describing: node))")
      return
    }
    #expect(children.count == 2)

    let keys = children.map(\.key)
    #expect(keys.contains("name"))
    #expect(keys.contains("age"))
  }

  @Test
  func `parse empty array`() {
    let data = Data("[]".utf8)
    let node = JSONNode.parse(data)

    guard case let .array(_, elements) = node else {
      Issue.record("Expected .array, got \(String(describing: node))")
      return
    }
    #expect(elements.isEmpty)
  }

  @Test
  func `parse simple array`() {
    let data = Data("[1, 2, 3]".utf8)
    let node = JSONNode.parse(data)

    guard case let .array(_, elements) = node else {
      Issue.record("Expected .array, got \(String(describing: node))")
      return
    }
    #expect(elements.count == 3)
  }

  @Test
  func `parse nested object`() {
    let json = """
      {"user": {"name": "Alice", "address": {"city": "Seoul"}}}
      """
    let data = Data(json.utf8)
    let node = JSONNode.parse(data)

    guard case let .object(_, children) = node else {
      Issue.record("Expected .object, got \(String(describing: node))")
      return
    }
    #expect(children.count == 1)

    guard case let .object(_, userChildren) = children[0].value else {
      Issue.record("Expected nested .object")
      return
    }
    #expect(userChildren.count == 2)
  }

  @Test
  func `parse mixed array`() {
    let json = """
      [1, "two", true, null, {"key": "value"}]
      """
    let data = Data(json.utf8)
    let node = JSONNode.parse(data)

    guard case let .array(_, elements) = node else {
      Issue.record("Expected .array, got \(String(describing: node))")
      return
    }
    #expect(elements.count == 5)

    guard case .number = elements[0] else {
      Issue.record("Expected .number at index 0")
      return
    }
    guard case .string = elements[1] else {
      Issue.record("Expected .string at index 1")
      return
    }
    guard case .bool = elements[2] else {
      Issue.record("Expected .bool at index 2")
      return
    }
    guard case .null = elements[3] else {
      Issue.record("Expected .null at index 3")
      return
    }
    guard case .object = elements[4] else {
      Issue.record("Expected .object at index 4")
      return
    }
  }

  @Test
  func `parse invalid JSON`() {
    let data = Data("not json".utf8)
    let node = JSONNode.parse(data)
    #expect(node == nil)
  }

  @Test
  func `parse empty data`() {
    let data = Data()
    let node = JSONNode.parse(data)
    #expect(node == nil)
  }

  @Test
  func `parse unicode string`() {
    let json = """
      {"greeting": "\u{D55C}\u{AD6D}\u{C5B4} \u{1F30D}"}
      """
    let data = Data(json.utf8)
    let node = JSONNode.parse(data)

    guard case let .object(_, children) = node else {
      Issue.record("Expected .object")
      return
    }
    guard case let .string(_, value) = children[0].value else {
      Issue.record("Expected .string value")
      return
    }
    #expect(value == "\u{D55C}\u{AD6D}\u{C5B4} \u{1F30D}")
  }

  @Test
  func `parse large JSON`() throws {
    var dict = [String: Int]()
    for i in 0 ..< 1000 {
      dict["key_\(i)"] = i
    }
    let data = try JSONSerialization.data(withJSONObject: dict)
    let node = JSONNode.parse(data)

    guard case let .object(_, children) = node else {
      Issue.record("Expected .object")
      return
    }
    #expect(children.count == 1000)
  }

  @Test
  func `parse deeply nested JSON`() {
    var json = "\"leaf\""
    for _ in 0 ..< 50 {
      json = "{\"a\": \(json)}"
    }
    let data = Data(json.utf8)
    let node = JSONNode.parse(data)

    #expect(node != nil)

    var current = node
    var depth = 0
    while case let .object(_, children) = current {
      depth += 1
      current = children.first?.value
    }
    #expect(depth == 50)
  }

  @Test
  func `distinguish bool true from number1`() {
    let json = """
      {"isActive": true, "count": 1}
      """
    let data = Data(json.utf8)
    let node = JSONNode.parse(data)

    guard case let .object(_, children) = node else {
      Issue.record("Expected .object")
      return
    }

    let childMap = Dictionary(uniqueKeysWithValues: children.map { ($0.key, $0.value) })

    guard case let .bool(_, boolValue) = childMap["isActive"] else {
      Issue.record("Expected .bool for isActive, got \(String(describing: childMap["isActive"]))")
      return
    }
    #expect(boolValue == true)

    guard case .number = childMap["count"] else {
      Issue.record("Expected .number for count, got \(String(describing: childMap["count"]))")
      return
    }
  }

  @Test
  func `distinguish bool false from number0`() {
    let json = """
      {"flag": false, "value": 0}
      """
    let data = Data(json.utf8)
    let node = JSONNode.parse(data)

    guard case let .object(_, children) = node else {
      Issue.record("Expected .object")
      return
    }

    let childMap = Dictionary(uniqueKeysWithValues: children.map { ($0.key, $0.value) })

    guard case let .bool(_, boolValue) = childMap["flag"] else {
      Issue.record("Expected .bool for flag, got \(String(describing: childMap["flag"]))")
      return
    }
    #expect(boolValue == false)

    guard case .number = childMap["value"] else {
      Issue.record("Expected .number for value, got \(String(describing: childMap["value"]))")
      return
    }
  }

  @Test
  func `each node has unique id`() throws {
    let json = """
      {"a": 1, "b": "two"}
      """
    let data = Data(json.utf8)

    let node = try #require(JSONNode.parse(data), "Parse returned nil")

    guard case let .object(rootId, children) = node else {
      Issue.record("Expected .object")
      return
    }

    let childIds = children.map(\.value.id)
    let allIds = [rootId] + childIds
    let uniqueIds = Set(allIds)

    #expect(uniqueIds.count == allIds.count)
  }
}
