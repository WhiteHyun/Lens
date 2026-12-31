import Foundation
import ModelCodeKit

public enum APISpecReadError: Error, Equatable, Sendable, CustomStringConvertible {
  case notText
  case tooLarge
  case syntax(String)
  case notASpec
  case swagger2
  case unsupportedVersion(String)
  case noOperations

  public var description: String {
    switch self {
    case .notText: "The file isn't text."
    case .tooLarge: "The file is too large to read as an API spec."
    case let .syntax(message): "The file isn't valid YAML or JSON (\(message))."
    case .notASpec: "The file isn't an OpenAPI spec."
    case .swagger2: "Swagger 2.0 specs aren't supported. Convert the spec to OpenAPI 3."
    case let .unsupportedVersion(version): "OpenAPI \(version) isn't supported. Lens reads OpenAPI 3.0 and 3.1."
    case .noOperations: "The spec has no operations with responses."
    }
  }
}

public struct APISpec: Equatable, Sendable {
  public var title: String
  public var version: String?
  public var servers: [Server]
  public var operations: [Operation]
  public var unresolvedReferences: [String]

  public var scenarioCount: Int {
    operations.reduce(0) { $0 + $1.scenarios.count }
  }

  public struct Server: Equatable, Sendable, Identifiable {
    public var url: String
    public var note: String?
    public var host: String?
    public var hostName: String?
    public var basePath: String

    public var id: String {
      url
    }

    public init(url: String, note: String? = nil) {
      self.url = url
      self.note = note
      let first = url.prefix { $0 != "/" }
      let namesHost = !url.contains("://") && !url.hasPrefix("/") && (first.contains(".") || first.contains(":"))
      let components = URLComponents(string: namesHost ? "https://" + url : url)
      if let name = components?.host?.lowercased(), !name.isEmpty {
        hostName = name
        let standard = components?.scheme?.lowercased() == "http" ? 80 : 443
        host = (components?.port).flatMap { $0 == standard ? nil : "\(name):\($0)" } ?? name
      } else {
        hostName = nil
        host = nil
      }
      var path = components?.path ?? (url.hasPrefix("/") ? url : "")
      if !path.isEmpty, !path.hasPrefix("/") {
        path = "/" + path
      }
      while path.hasSuffix("/") {
        path.removeLast()
      }
      basePath = path
    }
  }

  public struct Operation: Equatable, Sendable, Identifiable {
    public var method: String
    public var path: String
    public var summary: String?
    public var scenarios: [Scenario]

    public var id: String {
      title
    }

    public var title: String {
      "\(method) \(path)"
    }

    public init(method: String, path: String, summary: String? = nil, scenarios: [Scenario]) {
      self.method = method
      self.path = path
      self.summary = summary
      self.scenarios = scenarios
    }
  }

  public struct Scenario: Equatable, Sendable {
    public enum Source: Equatable, Sendable {
      case namedExample
      case example
      case schema
      case none
    }

    public var status: String
    public var statusCode: Int
    public var isStatusAssumed: Bool
    public var exampleKey: String?
    public var summary: String?
    public var contentType: String?
    public var body: String?
    public var source: Source
    public var schema: ModelSchema?

    public init(
      status: String,
      statusCode: Int,
      isStatusAssumed: Bool = false,
      exampleKey: String? = nil,
      summary: String? = nil,
      contentType: String? = nil,
      body: String? = nil,
      source: Source = .none,
      schema: ModelSchema? = nil,
    ) {
      self.status = status
      self.statusCode = statusCode
      self.isStatusAssumed = isStatusAssumed
      self.exampleKey = exampleKey
      self.summary = summary
      self.contentType = contentType
      self.body = body
      self.source = source
      self.schema = schema
    }

    public var label: String {
      exampleKey.map { "\(status) \($0)" } ?? status
    }
  }
}
