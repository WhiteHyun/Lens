import Foundation

public struct LensProfile: Codable, Equatable, Sendable {
  public static let nameLimit = 40

  public var name: String?
  public var emoji: String?

  public init(name: String? = nil, emoji: String? = nil) {
    self.name = name
    self.emoji = emoji
  }

  public var typedName: String {
    get { name ?? "" }
    set { name = newValue }
  }

  public var cleaned: LensProfile {
    var line = String.UnicodeScalarView()
    for scalar in typedName.unicodeScalars {
      switch scalar {
      case "\u{202A}" ... "\u{202E}", "\u{2066}" ... "\u{2069}":
        continue
      default:
        switch scalar.properties.generalCategory {
        case .control, .lineSeparator, .paragraphSeparator: line.append(" ")
        default: line.append(scalar)
        }
      }
    }
    var kept = ""
    for character in String(line).trimmingCharacters(in: .whitespaces) {
      guard kept.unicodeScalars.count + character.unicodeScalars.count <= Self.nameLimit else { break }
      kept.append(character)
    }
    kept = kept.trimmingCharacters(in: .whitespaces)
    return kept.isEmpty ? LensProfile() : LensProfile(name: kept, emoji: emoji)
  }
}
