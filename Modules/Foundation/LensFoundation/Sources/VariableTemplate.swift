import Foundation

public nonisolated struct VariableToken: Equatable, Sendable {
  public let name: String
  public let range: NSRange

  public init(name: String, range: NSRange) {
    self.name = name
    self.range = range
  }
}

public nonisolated struct TemplateVariables: Equatable, Sendable {
  public enum Layer: Equatable, Sendable {
    case environment(String)
    case shared
  }

  public var environmentName: String?
  public var layers: [String: Layer]
  public var pending: Set<String>

  public init(environmentName: String? = nil, layers: [String: Layer] = [:], pending: Set<String> = []) {
    self.environmentName = environmentName
    self.layers = layers
    self.pending = pending
  }

  public func layer(of name: String) -> Layer? {
    layers[name]
  }

  public var candidates: [VariableCandidate] {
    layers.map { VariableCandidate(name: $0.key, layer: $0.value) }
      + pending.subtracting(layers.keys).map { VariableCandidate(name: $0, layer: nil) }
  }
}

public nonisolated struct VariableCandidate: Equatable, Sendable, Identifiable {
  public let name: String
  public let layer: TemplateVariables.Layer?

  public init(name: String, layer: TemplateVariables.Layer?) {
    self.name = name
    self.layer = layer
  }

  public var id: String {
    name
  }
}

public nonisolated enum VariableCompletion {
  public struct Context: Equatable, Sendable {
    public let openLocation: Int
    public let typed: String
    public let cursor: Int

    public init(openLocation: Int, typed: String, cursor: Int) {
      self.openLocation = openLocation
      self.typed = typed
      self.cursor = cursor
    }
  }

  public struct Insertion: Equatable, Sendable {
    public let range: NSRange
    public let text: String
    public let cursor: Int
  }

  public static func context(in text: String, cursor: Int) -> Context? {
    context(in: text as NSString, cursor: cursor)
  }

  public static func context(in text: NSString, cursor: Int) -> Context? {
    guard cursor >= 2, cursor <= text.length else { return nil }
    var start = cursor
    while start > 0 {
      let character = text.rangeOfComposedCharacterSequence(at: start - 1)
      guard character.upperBound <= cursor, isName(text.substring(with: character)) else { break }
      start = character.location
    }
    guard start >= 2, text.character(at: start - 1) == brace, text.character(at: start - 2) == brace else {
      return nil
    }
    if cursor < text.length, isName(text.substring(with: text.rangeOfComposedCharacterSequence(at: cursor))) {
      return nil
    }
    return Context(
      openLocation: start - 2,
      typed: text.substring(with: NSRange(location: start, length: cursor - start)),
      cursor: cursor,
    )
  }

  public static func matches(for typed: String, among candidates: [VariableCandidate]) -> [VariableCandidate] {
    let sorted = candidates.sorted {
      let order = $0.name.caseInsensitiveCompare($1.name)
      return order == .orderedSame ? $0.name < $1.name : order == .orderedAscending
    }
    guard !typed.isEmpty else { return sorted }
    let needle = typed.lowercased()
    let leading = sorted.filter { $0.name.lowercased().hasPrefix(needle) }
    let inner = sorted.filter {
      let name = $0.name.lowercased()
      return !name.hasPrefix(needle) && name.contains(needle)
    }
    return leading + inner
  }

  public static func insertion(of name: String, for context: Context, in text: String) -> Insertion {
    insertion(of: name, for: context, in: text as NSString)
  }

  public static func insertion(of name: String, for context: Context, in text: NSString) -> Insertion {
    let closes = context.cursor + 2 <= text.length
      && text.substring(with: NSRange(location: context.cursor, length: 2)) == "}}"
    return Insertion(
      range: NSRange(location: context.openLocation, length: context.cursor - context.openLocation),
      text: closes ? "{{\(name)" : "{{\(name)}}",
      cursor: context.openLocation + (name as NSString).length + 4,
    )
  }

  private static let brace: unichar = 0x7B

  private static func isName(_ piece: String) -> Bool {
    piece.count == 1 && piece.allSatisfy(RequestVariables.isNameCharacter)
  }
}
