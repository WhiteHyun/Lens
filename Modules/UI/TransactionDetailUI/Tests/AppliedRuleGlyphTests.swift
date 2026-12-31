import CustomDump
import DesignTokens
import ProxyEngine
import Testing

@MainActor
struct AppliedRuleGlyphTests {
  private let kinds: [AppliedRule.Kind] = [.mapLocal, .rewrite, .breakpoint]

  @Test
  func `each kind of rule has a symbol of its own, filled in a badge`() {
    expectNoDifference(kinds.map(\.outlineGlyph), ["doc", "pencil", "pause.circle"])
    expectNoDifference(kinds.map(\.glyph), ["doc.fill", "pencil", "pause.fill"])
  }
}
