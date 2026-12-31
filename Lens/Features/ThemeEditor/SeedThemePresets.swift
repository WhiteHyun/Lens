import AppKit
import SwiftUI

struct SeedThemePreset: Sendable {
  fileprivate enum Space: Sendable { case sRGB, sRGBLinear, displayP3 }
  fileprivate let space: Space
  fileprivate let red: Double
  fileprivate let green: Double
  fileprivate let blue: Double

  fileprivate init(_ space: Space, _ red: Double, _ green: Double, _ blue: Double) {
    self.space = space
    self.red = red
    self.green = green
    self.blue = blue
  }

  var color: Color {
    let rgbSpace: Color.RGBColorSpace =
      switch space {
      case .sRGB: .sRGB
      case .sRGBLinear: .sRGBLinear
      case .displayP3: .displayP3
      }
    return Color(rgbSpace, red: red, green: green, blue: blue)
  }

  @MainActor
  var hsl: (hue: Double, saturation: Double, lightness: Double) {
    let name: CFString =
      switch space {
      case .sRGB: CGColorSpace.sRGB
      case .sRGBLinear: CGColorSpace.extendedLinearSRGB
      case .displayP3: CGColorSpace.displayP3
      }
    let components: [CGFloat] = [red, green, blue, 1]
    let cg = CGColor(colorSpace: CGColorSpace(name: name)!, components: components)!
    let p3 = NSColor(cgColor: cg)!.usingColorSpace(.displayP3)!
    let r = Double(p3.redComponent)
    let g = Double(p3.greenComponent)
    let b = Double(p3.blueComponent)
    let high = max(r, g, b)
    let low = min(r, g, b)
    let delta = high - low
    let lightness = (high + low) / 2
    guard delta > 0 else { return (0, 0, lightness) }
    var hue = high == r ? (g - b) / delta : high == g ? (b - r) / delta + 2 : (r - g) / delta + 4
    hue = (hue / 6 + 1).truncatingRemainder(dividingBy: 1)
    return (hue, delta / (1 - abs(2 * lightness - 1)), lightness)
  }
}

enum SeedThemePresets {
  static func colors(page: Int) -> [SeedThemePreset] {
    switch page {
    case 2: pastel
    case 3: drab
    case 4: greyscale
    default: brand
    }
  }

  private static let brand: [SeedThemePreset] = [
    .init(.sRGB, 0.949999988079071, 0.9179999828338623, 0.8939999938011169),
    .init(.sRGB, 0.949999988079071, 0.6079999804496765, 0.7329999804496765),
    .init(.sRGB, 0.6510000228881836, 0.44699999690055847, 0.6159999966621399),
    .init(.sRGB, 0.9490000009536743, 0.36899998784065247, 0.41999998688697815),
    .init(.sRGBLinear, 1, 0.23499999940395355, 0.09700000286102295),
    .init(.displayP3, 0.949999988079071, 0.8399999737739563, 0.42800000309944153),
    .init(.displayP3, 0.45100000500679016, 0.8970000147819519, 0.6119999885559082),
    .init(.displayP3, 0.4959999918937683, 0.7210000157356262, 0.8379999995231628),
    .init(.displayP3, 0.4009999930858612, 0.40400001406669617, 0.5270000100135803),
  ]

  private static let pastel: [SeedThemePreset] = [
    .init(.displayP3, 0.9940000176429749, 0.984000027179718, 0.9810000061988831),
    .init(.displayP3, 0.9850000143051147, 0.9169999957084656, 0.9509999752044678),
    .init(.displayP3, 0.9240000247955322, 0.824999988079071, 0.9179999828338623),
    .init(.displayP3, 0.9679999947547913, 0.8040000200271606, 0.8220000267028809),
    .init(.displayP3, 0.9800000190734863, 0.8820000290870667, 0.8339999914169312),
    .init(.displayP3, 0.9959999918937683, 0.9769999980926514, 0.906000018119812),
    .init(.displayP3, 0.8939999938011169, 0.9879999756813049, 0.9259999990463257),
    .init(.displayP3, 0.8799999952316284, 0.949999988079071, 0.984000027179718),
    .init(.displayP3, 0.7739999890327454, 0.7760000228881836, 0.8880000114440918),
  ]

  private static let drab: [SeedThemePreset] = [
    .init(.displayP3, 0.2939999997615814, 0.23100000619888306, 0.3449999988079071),
    .init(.displayP3, 0.3840000033378601, 0.2199999988079071, 0.3370000123977661),
    .init(.displayP3, 0.5220000147819519, 0.2669999897480011, 0.2669999897480011),
    .init(.displayP3, 0.6549999713897705, 0.4390000104904175, 0.28200000524520874),
    .init(.displayP3, 0.8199999928474426, 0.7059999704360962, 0.41600000858306885),
    .init(.displayP3, 0.8040000200271606, 0.800000011920929, 0.6589999794960022),
    .init(.displayP3, 0.5180000066757202, 0.6589999794960022, 0.5220000147819519),
    .init(.displayP3, 0.20399999618530273, 0.37599998712539673, 0.2939999997615814),
    .init(.displayP3, 0.17599999904632568, 0.2669999897480011, 0.40799999237060547),
  ]

  private static let greyscale: [SeedThemePreset] = [
    .init(.displayP3, 1, 1, 1),
    .init(.displayP3, 0.8999999761581421, 0.8999999761581421, 0.8999999761581421),
    .init(.displayP3, 0.800000011920929, 0.800000011920929, 0.800000011920929),
    .init(.displayP3, 0.699999988079071, 0.699999988079071, 0.699999988079071),
    .init(.displayP3, 0.5, 0.5, 0.5),
    .init(.displayP3, 0.4000000059604645, 0.4000000059604645, 0.4000000059604645),
    .init(.displayP3, 0.20000000298023224, 0.20000000298023224, 0.20000000298023224),
    .init(.displayP3, 0.10000000149011612, 0.10000000149011612, 0.10000000149011612),
    .init(.displayP3, 0, 0, 0),
  ]
}
