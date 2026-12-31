import AppKit
import Foundation

public nonisolated struct CodeColorTheme: Codable, Equatable, Sendable, Identifiable {
  public struct RGBA: Codable, Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
      self.red = red
      self.green = green
      self.blue = blue
      self.alpha = alpha
    }

    init?(xcode text: String) {
      let parsed = text.split(separator: " ").map { Double($0) }
      let parts = parsed.compactMap(\.self).filter(\.isFinite).map { min(max($0, 0), 1) }
      guard parts.count == parsed.count, parts.count == 3 || parts.count == 4 else { return nil }
      self.init(red: parts[0], green: parts[1], blue: parts[2], alpha: parts.count == 4 ? parts[3] : 1)
    }

    var luminance: Double {
      func linear(_ value: Double) -> Double {
        value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
      }
      return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    var nsColor: NSColor {
      NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }
  }

  public enum Appearance: String, Codable, Sendable, CaseIterable {
    case light
    case dark
  }

  public var id: String
  public var name: String
  public var appearance: Appearance?
  var colors: [String: RGBA]

  public init(id: String, name: String, appearance: Appearance?, colors: [SyntaxRole: RGBA]) {
    self.id = id
    self.name = name
    self.appearance = appearance
    self.colors = Dictionary(uniqueKeysWithValues: colors.map { ($0.key.rawValue, $0.value) })
  }

  public static let lens: CodeColorTheme = .init(id: "lens", name: "Lens", appearance: nil, colors: [:])

  public var isLens: Bool {
    id == Self.lens.id
  }

  public func fits(_ mode: Appearance) -> Bool {
    appearance == nil || appearance == mode
  }

  public func color(for role: SyntaxRole) -> RGBA? {
    colors[role.rawValue]
  }

  public var partnerName: String? {
    for (suffix, other) in [(" (Light)", " (Dark)"), (" (Dark)", " (Light)")] where name.hasSuffix(suffix) {
      return String(name.dropLast(suffix.count)) + other
    }
    return nil
  }
}

nonisolated enum LensCodeColors {
  static func color(for role: SyntaxRole, dark: Bool) -> NSColor {
    switch role {
    case .plain, .key:
      .labelColor
    case .null, .comment, .docComment:
      .secondaryLabelColor
    case .punctuation:
      .tertiaryLabelColor
    case .string:
      dark ? NSColor(red: 0.87, green: 0.62, blue: 0.33, alpha: 1) : NSColor(red: 0.76, green: 0.38, blue: 0.08, alpha: 1)
    case .number, .type, .systemType:
      dark ? NSColor(red: 0.40, green: 0.80, blue: 0.78, alpha: 1) : NSColor(red: 0.10, green: 0.52, blue: 0.50, alpha: 1)
    case .keyword, .annotation:
      dark ? NSColor(red: 0.82, green: 0.48, blue: 0.80, alpha: 1) : NSColor(red: 0.64, green: 0.20, blue: 0.60, alpha: 1)
    }
  }
}

public nonisolated enum XcodeColorThemes {
  static let keys: [SyntaxRole: [String]] = [
    .plain: ["xcode.syntax.plain"],
    .key: ["xcode.syntax.plain"],
    .string: ["xcode.syntax.string"],
    .number: ["xcode.syntax.number"],
    .keyword: ["xcode.syntax.keyword"],
    .null: ["xcode.syntax.keyword"],
    .type: ["xcode.syntax.identifier.type", "xcode.syntax.declaration.type"],
    .systemType: ["xcode.syntax.identifier.type.system", "xcode.syntax.identifier.type"],
    .annotation: ["xcode.syntax.attribute", "xcode.syntax.keyword"],
    .comment: ["xcode.syntax.comment"],
    .docComment: ["xcode.syntax.comment.doc", "xcode.syntax.comment"],
    .punctuation: ["xcode.syntax.plain"],
  ]

  public static var userDirectory: URL {
    FileManager.default.homeDirectoryForCurrentUser
      .appending(path: "Library/Developer/Xcode/UserData/FontAndColorThemes", directoryHint: .isDirectory)
  }

  public static func builtInDirectory(ofXcodeAt app: URL) -> URL {
    app.appending(
      path: "Contents/SharedFrameworks/DVTUserInterfaceKit.framework/Versions/A/Resources/FontAndColorThemes",
      directoryHint: .isDirectory,
    )
  }

  public static func themes(in directories: [URL]) -> [CodeColorTheme] {
    var byName = [String: CodeColorTheme]()
    for directory in directories {
      let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
      for file in files where file.pathExtension == "xccolortheme" {
        if let theme = read(file) {
          byName[theme.name] = theme
        }
      }
    }
    return byName.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }

  public static func read(_ file: URL) -> CodeColorTheme? {
    guard
      let data = try? Data(contentsOf: file),
      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    else { return nil }
    return theme(named: file.deletingPathExtension().lastPathComponent, plist: plist)
  }

  static func theme(named name: String, plist: [String: Any]) -> CodeColorTheme? {
    guard let syntax = plist["DVTSourceTextSyntaxColors"] as? [String: String] else { return nil }
    let given = syntax.compactMapValues(CodeColorTheme.RGBA.init(xcode:))
    guard let plain = given["xcode.syntax.plain"] else { return nil }
    var colors = [SyntaxRole: CodeColorTheme.RGBA]()
    for role in SyntaxRole.allCases {
      colors[role] = keys[role]?.lazy.compactMap { given[$0] }.first ?? plain
    }
    let background = (plist["DVTSourceTextBackground"] as? String).flatMap(CodeColorTheme.RGBA.init(xcode:))
    let isDark = background.map { $0.luminance < 0.4 } ?? (plain.luminance > 0.5)
    return CodeColorTheme(id: "xcode:\(name)", name: name, appearance: isDark ? .dark : .light, colors: colors)
  }
}
