import DesignTokens
import SwiftUI
import Testing
import ThemeUI
@testable import Lens

@MainActor
struct ThemeContrastTests {
  @Test
  func `light accents get black text`() throws {
    for hex in ["#ffffff", "#ffd60a", "#a3e635", "#f2f4f6"] {
      let accent = Color(appHex: hex)
      #expect(accent != nil, "fixture \(hex) should parse")
      #expect(
        try ThemeManager.accessibleForeground(on: #require(accent)) == .black,
        "\(hex) is light → expected black text",
      )
    }
  }

  @Test
  func `dark accents get white text`() throws {
    for hex in ["#000000", "#3d5bf2", "#1a1a2e", "#7c3aed"] {
      let accent = Color(appHex: hex)
      #expect(accent != nil, "fixture \(hex) should parse")
      #expect(
        try ThemeManager.accessibleForeground(on: #require(accent)) == .white,
        "\(hex) is dark → expected white text",
      )
    }
  }

  @Test
  func `relative luminance is ordered black less than mid less than white`() throws {
    let black = ThemeManager.relativeLuminance(of: .black)
    let grey = try ThemeManager.relativeLuminance(of: #require(Color(appHex: "#808080")))
    let white = ThemeManager.relativeLuminance(of: .white)
    #expect(black < grey)
    #expect(grey < white)
    #expect(abs(white - 1.0) < 0.01)
  }
}
