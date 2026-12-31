import AppKit
import Foundation
import Testing
@testable import SyntaxHighlightUI

@MainActor
struct CodeColorThemeTests {
  private typealias RGBA = CodeColorTheme.RGBA

  private func plist(background: String? = "1 1 1 1", syntax: [String: String]) -> [String: Any] {
    var plist: [String: Any] = [
      "DVTSourceTextSyntaxColors": syntax,
      "DVTSourceTextSyntaxFonts": ["xcode.syntax.plain": "SFMono-Regular - 12.0"],
    ]
    plist["DVTSourceTextBackground"] = background
    return plist
  }

  private func theme(_ name: String, _ appearance: CodeColorTheme.Appearance) -> CodeColorTheme {
    CodeColorTheme(id: "xcode:\(name)", name: name, appearance: appearance, colors: [.keyword: RGBA(red: 1, green: 0, blue: 0)])
  }

  private func folder(_ themes: [String: [String: Any]], extra: [String: String] = [:]) throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(path: "code-colors-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for (name, plist) in themes {
      let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
      try data.write(to: folder.appending(path: "\(name).xccolortheme"))
    }
    for (name, text) in extra {
      try Data(text.utf8).write(to: folder.appending(path: name))
    }
    return folder
  }

  private func settings(
    defaults: UserDefaults,
    directories: [URL] = [],
    redraws: (() -> Void)? = nil,
  ) -> CodeColorSettings {
    CodeColorSettings(
      palette: CodeColorPalette(defaults: defaults),
      defaults: defaults,
      directories: { directories },
      redraw: { redraws?() },
    )
  }

  private func freshDefaults() throws -> UserDefaults {
    try #require(UserDefaults(suiteName: "lens.code-colors.tests.\(UUID().uuidString)"))
  }

  @Test
  func `each role takes the Xcode color it maps to, and a missing one falls back`() throws {
    let theme = try #require(XcodeColorThemes.theme(named: "Mine", plist: plist(syntax: [
      "xcode.syntax.plain": "0 0 0 0.85",
      "xcode.syntax.keyword": "0.6 0.1 0.5 1",
      "xcode.syntax.string": "0.8 0.1 0.1 1",
      "xcode.syntax.number": "0.1 0 0.8 1",
      "xcode.syntax.comment": "0.4 0.4 0.4 1",
      "xcode.syntax.identifier.type": "0.2 0.4 0.4 1",
      "xcode.syntax.identifier.type.system": "0.2 0 0.6 1",
    ])))
    #expect(theme.id == "xcode:Mine")
    #expect(theme.appearance == .light)
    #expect(theme.color(for: .plain) == RGBA(red: 0, green: 0, blue: 0, alpha: 0.85))
    #expect(theme.color(for: .key) == theme.color(for: .plain))
    #expect(theme.color(for: .punctuation) == theme.color(for: .plain))
    #expect(theme.color(for: .null) == RGBA(red: 0.6, green: 0.1, blue: 0.5))
    #expect(theme.color(for: .type) == RGBA(red: 0.2, green: 0.4, blue: 0.4))
    #expect(theme.color(for: .systemType) == RGBA(red: 0.2, green: 0, blue: 0.6))
    #expect(theme.color(for: .annotation) == theme.color(for: .keyword))
    #expect(theme.color(for: .docComment) == theme.color(for: .comment))
  }

  @Test
  func `the background says which mode a theme is for, and without one the text does`() {
    let darkBackground = plist(background: "0.12 0.12 0.14 1", syntax: ["xcode.syntax.plain": "1 1 1 0.85"])
    #expect(XcodeColorThemes.theme(named: "A", plist: darkBackground)?.appearance == .dark)
    let lightBackground = plist(background: "0.98 0.98 0.95", syntax: ["xcode.syntax.plain": "0 0 0 1"])
    #expect(XcodeColorThemes.theme(named: "B", plist: lightBackground)?.appearance == .light)
    let lightText = plist(background: nil, syntax: ["xcode.syntax.plain": "0.9 0.9 0.9 1"])
    #expect(XcodeColorThemes.theme(named: "C", plist: lightText)?.appearance == .dark)
  }

  @Test
  func `what isn't a theme is left out`() {
    #expect(XcodeColorThemes.theme(named: "Empty", plist: [:]) == nil)
    #expect(XcodeColorThemes.theme(named: "No plain", plist: plist(syntax: ["xcode.syntax.keyword": "1 0 0 1"])) == nil)
    #expect(XcodeColorThemes.theme(named: "Bad color", plist: plist(syntax: ["xcode.syntax.plain": "black"])) == nil)
    #expect(RGBA(xcode: "0.5 0.25 1") == RGBA(red: 0.5, green: 0.25, blue: 1))
    #expect(RGBA(xcode: "0.5 0.25") == nil)
    #expect(RGBA(xcode: "0.5 x 0.3 1") == nil)
    #expect(RGBA(xcode: "nan 0 0 1") == nil)
    #expect(RGBA(xcode: "1.2 -0.1 0.5") == RGBA(red: 1, green: 0, blue: 0.5))
  }

  @Test
  func `a theme of the person's own replaces Xcode's of the same name`() throws {
    let xcode = try folder([
      "Default (Light)": plist(syntax: ["xcode.syntax.plain": "0 0 0 1"]),
      "Dusk": plist(background: "0.16 0.17 0.2 1", syntax: ["xcode.syntax.plain": "1 1 1 1"]),
    ], extra: ["Notes.txt": "not a theme", "Broken.xccolortheme": "not a plist"])
    let own = try folder(["Default (Light)": plist(syntax: ["xcode.syntax.plain": "0.2 0 0 1"])])
    let themes = XcodeColorThemes.themes(in: [xcode, own, xcode.appending(path: "missing")])
    #expect(themes.map(\.name) == ["Default (Light)", "Dusk"])
    #expect(themes.first?.color(for: .plain) == RGBA(red: 0.2, green: 0, blue: 0))
  }

  private nonisolated static let builtInDirectories = XcodeColorThemes.directoriesOnThisMac().dropLast()
    .filter { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }

  @Test(.enabled(if: !builtInDirectories.isEmpty))
  func `every theme Xcode comes with reads, made for the mode its name says`() {
    let themes = XcodeColorThemes.themes(in: Self.builtInDirectories)
    #expect(themes.count >= 10)
    for theme in themes {
      if theme.name.hasSuffix("(Dark)") {
        #expect(theme.appearance == .dark, "\(theme.name)")
      } else if theme.name.hasSuffix("(Light)") {
        #expect(theme.appearance == .light, "\(theme.name)")
      }
    }
  }

  @Test
  func `Xcode's light and dark halves name each other`() {
    #expect(theme("Default (Light)", .light).partnerName == "Default (Dark)")
    #expect(theme("Presentation Large (Dark)", .dark).partnerName == "Presentation Large (Light)")
    #expect(theme("Dusk", .dark).partnerName == nil)
    #expect(CodeColorTheme.lens.fits(.light) && CodeColorTheme.lens.fits(.dark))
    #expect(!theme("Dusk", .dark).fits(.light))
  }

  @Test
  func `picking one half of a pair picks the other, unless the other mode has its own`() async throws {
    let defaults = try freshDefaults()
    let directory = try folder([
      "Default (Light)": plist(syntax: ["xcode.syntax.plain": "0 0 0 1"]),
      "Default (Dark)": plist(background: "0.1 0.1 0.1 1", syntax: ["xcode.syntax.plain": "1 1 1 1"]),
      "Presentation (Light)": plist(syntax: ["xcode.syntax.plain": "0 0 0 1"]),
      "Presentation (Dark)": plist(background: "0.1 0.1 0.1 1", syntax: ["xcode.syntax.plain": "1 1 1 1"]),
      "Dusk": plist(background: "0.16 0.17 0.2 1", syntax: ["xcode.syntax.plain": "1 1 1 1"]),
    ])
    var redraws = 0
    let settings = settings(defaults: defaults, directories: [directory]) { redraws += 1 }
    await settings.loadXcodeThemes()
    let named: (String) throws -> CodeColorTheme = { name in
      try #require(settings.xcodeThemes.first { $0.name == name })
    }

    try settings.choose(named("Default (Light)"), for: .light)
    #expect(settings.theme(for: .dark).name == "Default (Dark)")
    try settings.choose(named("Presentation (Light)"), for: .light)
    #expect(settings.theme(for: .dark).name == "Presentation (Dark)")
    try settings.choose(named("Dusk"), for: .dark)
    try settings.choose(named("Default (Light)"), for: .light)
    #expect(settings.theme(for: .dark).name == "Dusk")
    try settings.choose(named("Default (Dark)"), for: .dark)
    settings.choose(.lens, for: .light)
    #expect(settings.theme(for: .light).isLens)
    #expect(settings.theme(for: .dark).isLens)

    #expect(settings.revision == 6)
    #expect(redraws == 6)
  }

  @Test
  func `the themes picked are kept on this Mac, and Lens's own is nothing kept`() throws {
    let defaults = try freshDefaults()
    let dusk = theme("Dusk", .dark)
    let first = settings(defaults: defaults)
    first.choose(dusk, for: .dark)
    #expect(defaults.data(forKey: "codeColors.dark") != nil)

    let relaunched = settings(defaults: defaults)
    #expect(relaunched.theme(for: .dark) == dusk)
    #expect(relaunched.theme(for: .light).isLens)
    #expect(relaunched.themes(for: .dark).map(\.id) == ["lens", "xcode:Dusk"])
    #expect(relaunched.themes(for: .light).map(\.id) == ["lens"])
    #expect(relaunched[themeID: .dark] == "xcode:Dusk")

    relaunched[themeID: .dark] = "lens"
    #expect(defaults.data(forKey: "codeColors.dark") == nil)
    relaunched[themeID: .dark] = "xcode:Gone"
    #expect(relaunched.theme(for: .dark).isLens)
  }

  @Test
  func `the first read is there at once, and isn't made twice`() throws {
    let directory = try folder(["Dusk": plist(background: "0.16 0.17 0.2 1", syntax: ["xcode.syntax.plain": "1 1 1 1"])])
    let settings = try settings(defaults: freshDefaults(), directories: [directory])
    settings.loadXcodeThemesOnce()
    #expect(settings.themes(for: .dark).map(\.name) == ["Lens", "Dusk"])

    try FileManager.default.removeItem(at: directory)
    settings.loadXcodeThemesOnce()
    #expect(settings.themes(for: .dark).map(\.name) == ["Lens", "Dusk"])
  }

  @Test
  func `a theme picked takes its file's colors again when Xcode's themes are read`() async throws {
    let defaults = try freshDefaults()
    let directory = try folder(["Mine": plist(background: "0.1 0.1 0.1 1", syntax: ["xcode.syntax.plain": "1 1 1 1"])])
    var redraws = 0
    let settings = settings(defaults: defaults, directories: [directory]) { redraws += 1 }
    await settings.loadXcodeThemes()
    try settings.choose(#require(settings.xcodeThemes.first), for: .dark)
    #expect(redraws == 1)

    let changed = plist(background: "0.1 0.1 0.1 1", syntax: ["xcode.syntax.plain": "0.9 0.8 0.1 1"])
    try PropertyListSerialization.data(fromPropertyList: changed, format: .xml, options: 0)
      .write(to: directory.appending(path: "Mine.xccolortheme"))
    await settings.loadXcodeThemes()
    #expect(settings.theme(for: .dark).color(for: .plain) == RGBA(red: 0.9, green: 0.8, blue: 0.1))
    #expect(redraws == 2)
    let relaunched = self.settings(defaults: defaults)
    #expect(relaunched.theme(for: .dark).color(for: .plain) == RGBA(red: 0.9, green: 0.8, blue: 0.1))

    await settings.loadXcodeThemes()
    try FileManager.default.removeItem(at: directory.appending(path: "Mine.xccolortheme"))
    await settings.loadXcodeThemes()
    #expect(redraws == 2)
    #expect(settings.theme(for: .dark).name == "Mine")
  }

  @Test
  func `a role's color follows the theme picked for the mode it is drawn in`() throws {
    let defaults = try freshDefaults()
    let palette = CodeColorPalette(defaults: defaults)
    let red = RGBA(red: 1, green: 0, blue: 0)
    palette.set(CodeColorTheme(id: "xcode:Red", name: "Red", appearance: .dark, colors: [.keyword: red]), for: .dark)

    func components(_ color: NSColor, _ appearance: NSAppearance.Name) -> [CGFloat] {
      var resolved = [CGFloat]()
      NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
        let srgb = color.usingColorSpace(.sRGB) ?? color
        resolved = [srgb.redComponent, srgb.greenComponent, srgb.blueComponent].map { ($0 * 100).rounded() / 100 }
      }
      return resolved
    }
    let keyword = palette.color(for: .keyword)
    #expect(components(keyword, .darkAqua) == [1, 0, 0])
    #expect(components(keyword, .aqua) == components(LensCodeColors.color(for: .keyword, dark: false), .aqua))

    palette.set(.lens, for: .dark)
    #expect(components(keyword, .darkAqua) == components(LensCodeColors.color(for: .keyword, dark: true), .darkAqua))
    #expect(palette.color(for: .keyword) !== keyword)
  }

  @Test
  func `text drawn before a theme changes is in the new theme when drawn again`() throws {
    let palette = try CodeColorPalette(defaults: freshDefaults())
    let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 80, height: 40))
    textView.appearance = NSAppearance(named: .darkAqua)
    textView.drawsBackground = false
    textView.textStorage?.setAttributedString(NSAttributedString(
      string: "████████",
      attributes: [.foregroundColor: palette.color(for: .keyword), .font: NSFont.systemFont(ofSize: 24)],
    ))

    func drawnColor() throws -> [CGFloat] {
      let bitmap = try #require(textView.bitmapImageRepForCachingDisplay(in: textView.bounds))
      textView.cacheDisplay(in: textView.bounds, to: bitmap)
      let pixel = try #require(bitmap.colorAt(x: 12, y: 12)?.usingColorSpace(.sRGB))
      return [pixel.redComponent, pixel.greenComponent, pixel.blueComponent].map { ($0 * 10).rounded() / 10 }
    }

    #expect(try drawnColor() != [0, 1, 0])
    palette.set(
      CodeColorTheme(id: "xcode:Green", name: "Green", appearance: .dark, colors: [.keyword: RGBA(red: 0, green: 1, blue: 0)]),
      for: .dark,
    )
    #expect(try drawnColor() == [0, 1, 0])
  }
}
