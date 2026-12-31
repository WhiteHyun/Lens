import Foundation
import LensFoundation

public struct Command: Identifiable, Equatable, Sendable {
  public enum Kind: Sendable {
    case navigation
    case action
    case settings
    case space
    case rule
    case session
    case request
    case host
    case chat

    public var label: LocalizedStringResource {
      switch self {
      case .navigation: "Go to"
      case .action: "Command"
      case .settings: "Settings"
      case .space: "Space"
      case .rule: "Rule"
      case .session: "Session"
      case .request: "Request"
      case .host: "Host"
      case .chat: "Chat"
      }
    }
  }

  public let id: String
  public var title: String
  public var kind: Kind
  public var symbol: String
  public var shortcut: String?
  public var keywords: [String]
  public var isSuggested: Bool

  public init(
    id: String,
    title: LocalizedStringResource,
    kind: Kind,
    symbol: String,
    shortcut: String? = nil,
    keywords: [String] = [],
    isSuggested: Bool = false,
    locale: Locale = .current,
  ) {
    func text(in locale: Locale) -> String {
      var title = title
      title.locale = locale
      return catalogText(title)
    }
    let localized = text(in: locale)
    let englishTitle = text(in: Locale(identifier: "en"))
    self.init(
      id: id,
      verbatimTitle: localized,
      kind: kind,
      symbol: symbol,
      shortcut: shortcut,
      keywords: englishTitle == localized ? keywords : keywords + [englishTitle],
      isSuggested: isSuggested,
    )
  }

  public init(
    id: String,
    verbatimTitle title: String,
    kind: Kind,
    symbol: String,
    shortcut: String? = nil,
    keywords: [String] = [],
    isSuggested: Bool = false,
  ) {
    self.id = id
    self.title = title
    self.kind = kind
    self.symbol = symbol
    self.shortcut = shortcut
    self.keywords = keywords
    self.isSuggested = isSuggested
  }
}

public struct CommandSection: Equatable, Sendable {
  public var title: String?
  public var commands: [Command]

  public init(title: String?, commands: [Command]) {
    self.title = title
    self.commands = commands
  }
}
