import Foundation

public struct FeedbackMessage: Encodable, Equatable, Sendable {
  public enum Kind: String, Encodable, CaseIterable, Sendable {
    case bug
    case idea
    case question
  }

  public static let maxLength = 4000

  public var kind: Kind
  public var text: String
  public var email: String?
  public var appVersion: String
  public var osVersion: String
  public var arch: String

  public init(kind: Kind, text: String, email: String?, context: AnalyticsContext = .current) {
    self.kind = kind
    self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let email = email?.trimmingCharacters(in: .whitespacesAndNewlines)
    self.email = email?.isEmpty == false ? email : nil
    appVersion = context.appVersion
    osVersion = context.osVersion
    arch = context.architecture
  }

  public var isSendable: Bool {
    !text.isEmpty && text.utf16.count <= Self.maxLength && (email.map(Self.looksLikeEmail) ?? true)
  }

  public static func looksLikeEmail(_ text: String) -> Bool {
    text.wholeMatch(of: #/[^\s@<>]+@[^\s@<>]+\.[A-Za-z]{2,}/#) != nil
  }
}

public struct FeedbackRelay: Sendable {
  public enum Failure: Error, Equatable, Sendable {
    case rejected
    case tooMany
    case unavailable
  }

  public static let endpoint: URL = .init(string: "https://lens.whitehyun.com/api/feedback")!

  public var post: @Sendable (URLRequest) async throws -> Int

  public init(post: @escaping @Sendable (URLRequest) async throws -> Int) {
    self.post = post
  }

  public static let live: FeedbackRelay = .init(post: AnalyticsOutbox.urlSessionTransport)

  public func send(_ message: FeedbackMessage) async throws(Failure) {
    var request = URLRequest(url: Self.endpoint)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try? JSONEncoder().encode(message)
    let status: Int
    do {
      status = try await post(request)
    } catch {
      throw .unavailable
    }
    switch status {
    case 200 ..< 300: return
    case 400, 413: throw .rejected
    case 429: throw .tooMany
    default: throw .unavailable
    }
  }
}
