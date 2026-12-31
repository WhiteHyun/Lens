import Foundation
import ProxyEngine

public nonisolated struct RequestAuthDraft: Equatable, Sendable {
  public enum Kind: String, CaseIterable, Hashable, Sendable {
    case inherit
    case none
    case bearer
    case basic
    case apiKey
    case oauth2
  }

  public var kind: Kind = .inherit
  public var token = ""
  public var username = ""
  public var password = ""
  public var keyName = ""
  public var keyValue = ""
  public var placement: RequestAuth.APIKeyPlacement = .header
  public var oauth2: RequestAuth.OAuth2 = .init()

  public init(_ auth: RequestAuth? = nil) {
    switch auth {
    case nil:
      break

    case RequestAuth.none?:
      kind = .none

    case let .bearer(token)?:
      kind = .bearer
      self.token = token

    case let .basic(username, password)?:
      kind = .basic
      self.username = username
      self.password = password

    case let .apiKey(name, value, placement)?:
      kind = .apiKey
      keyName = name
      keyValue = value
      self.placement = placement

    case let .oauth2(setting)?:
      kind = .oauth2
      oauth2 = setting
    }
  }

  public var auth: RequestAuth? {
    switch kind {
    case .inherit: nil
    case .none: RequestAuth.none
    case .bearer: .bearer(token: token)
    case .basic: .basic(username: username, password: password)
    case .apiKey: .apiKey(name: keyName, value: keyValue, placement: placement)
    case .oauth2: .oauth2(oauth2.stored)
    }
  }

  public var grant: RequestAuth.OAuth2.Grant {
    get { oauth2.grant }
    set {
      oauth2.grant = newValue
      if newValue == .authorizationCode, oauth2.redirectURL.isEmpty {
        oauth2.redirectURL = RequestAuth.OAuth2.defaultRedirectURL
      }
    }
  }

  public var isIncomplete: Bool {
    auth?.isComplete == false
  }

  public var sharesCredential: Bool {
    let credential: String? =
      switch kind {
      case .inherit, .none: nil
      case .bearer: token
      case .basic: password
      case .apiKey: keyValue
      case .oauth2: oauth2.clientSecret
      }
    guard let credential else { return false }
    return !credential.trimmingCharacters(in: .whitespaces).isEmpty && !credential.contains("{{")
  }

  public var reservedHeaderName: String? {
    guard kind == .apiKey, placement == .header, SharedHeaders.isReserved(keyName) else { return nil }
    return keyName.trimmingCharacters(in: .whitespaces)
  }

  public var invalidTokenVariable: String? {
    guard kind == .oauth2, !oauth2.hasValidTokenName else { return nil }
    return oauth2.tokenName
  }

  public var hasInvalidRedirectURL: Bool {
    kind == .oauth2 && !oauth2.hasValidRedirectURL
  }

  public var writable: RequestAuth?? {
    reservedHeaderName == nil && invalidTokenVariable == nil ? .some(auth) : nil
  }
}

public nonisolated struct EffectiveAuth: Equatable, Sendable {
  public var auth: RequestAuth
  public var collectionID: UUID?
  public var isReplacedByHeader: Bool

  public init(auth: RequestAuth, collectionID: UUID? = nil, isReplacedByHeader: Bool = false) {
    self.auth = auth
    self.collectionID = collectionID
    self.isReplacedByHeader = isReplacedByHeader
  }

  public init?(own: RequestAuth?, inherited: InheritedAuth?, ownHeaderNames: [String]) {
    if let own {
      self.init(auth: own)
    } else if let inherited {
      self.init(
        auth: inherited.auth,
        collectionID: inherited.collectionID,
        isReplacedByHeader: inherited.isReplacedByHeader,
      )
    } else {
      return nil
    }
    if let name = auth.headerName, SharedHeaders.isOverridden(name, by: ownHeaderNames) {
      isReplacedByHeader = true
    }
  }

  public var header: (name: String, value: String?)? {
    guard let name = auth.headerName, !SharedHeaders.isReserved(name) else { return nil }
    switch auth.sent {
    case let .bearer(token):
      return (name, "Bearer \(token.trimmingCharacters(in: .whitespaces))")
    case .basic:
      return (name, nil)
    case let .apiKey(_, value, _):
      return (name, value)
    case .none, .oauth2:
      return nil
    }
  }

  public var oauth2: RequestAuth.OAuth2? {
    guard !isReplacedByHeader, case let .oauth2(setting) = auth, setting.isComplete else { return nil }
    return setting
  }

  public func replaces(header name: String) -> Bool {
    guard !isReplacedByHeader, let made = auth.headerName else { return false }
    return SharedHeaders.key(made) == SharedHeaders.key(name)
  }

  public func queryName(addedTo urlString: String) -> String? {
    guard case let .query(name, _)? = auth.addition else { return nil }
    return RequestAuthQuery.names(in: urlString).contains(name) ? nil : name
  }
}
