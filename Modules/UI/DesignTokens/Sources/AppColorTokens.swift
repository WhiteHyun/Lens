import SwiftUI

public struct AppColorToken: Identifiable {
  public let name: String
  public let lightHex: String
  public let darkHex: String
  public let usage: String

  public var id: String {
    name
  }

  public var color: Color {
    .appDynamic(light: lightHex, dark: darkHex)
  }

  public var valueDescription: String {
    "\(lightHex) / \(darkHex)"
  }
}

public struct AppColorRamp: Identifiable {
  public let name: String
  public let tokens: [AppColorToken]

  public var id: String {
    name
  }
}

public enum AppColorTokens {
  public static let semantic: [AppColorToken] = [
    .init(
      name: "Background/Default",
      lightHex: "#ffffff",
      darkHex: "#17171c",
      usage: "Primary window and full-page surfaces",
    ),
    .init(
      name: "Background/Lower",
      lightHex: "#f2f4f6",
      darkHex: "#101013",
      usage: "Grouped content regions and recessed panels",
    ),
    .init(
      name: "Background/Floated",
      lightHex: "#ffffff",
      darkHex: "#202027",
      usage: "Sheets, popovers, elevated inspectors",
    ),
    .init(
      name: "Border/Default",
      lightHex: "#001b371a",
      darkHex: "#dedeff30",
      usage: "Separators and quiet component outlines",
    ),
    .init(
      name: "Text/Strong",
      lightHex: "#191f28",
      darkHex: "#ffffff",
      usage: "Primary titles and critical labels",
    ),
    .init(
      name: "Text/Primary",
      lightHex: "#000c1ecc",
      darkHex: "#e4e4e5",
      usage: "Default body and tool chrome text",
    ),
    .init(
      name: "Text/Secondary",
      lightHex: "#031228b2",
      darkHex: "#fdfdffbf",
      usage: "Supporting copy and metadata",
    ),
    .init(
      name: "Fill/Brand",
      lightHex: "#3d5bf2",
      darkHex: "#5b73ff",
      usage: "Lens primary actions and selected state",
    ),
    .init(
      name: "Fill/Neutral Weak",
      lightHex: "#07194c0d",
      darkHex: "#d9d9ff1c",
      usage: "Subtle buttons, pills, and pressed backgrounds",
    ),
    .init(
      name: "Fill/Danger",
      lightHex: "#f04452",
      darkHex: "#f04251",
      usage: "Destructive or failed proxy states",
    ),
    .init(
      name: "Fill/Success",
      lightHex: "#03b26c",
      darkHex: "#16bb76",
      usage: "Trusted, connected, and running states",
    ),
    .init(
      name: "Fill/Warning",
      lightHex: "#ffc342",
      darkHex: "#ffb134",
      usage: "VPN conflicts and certificate risk",
    ),
  ]

  public static let baseRamps: [AppColorRamp] = [
    .init(name: "Grey", tokens: grey),
    .init(name: "Blue", tokens: blue),
    .init(name: "Green", tokens: green),
    .init(name: "Red", tokens: red),
    .init(name: "Yellow", tokens: yellow),
    .init(name: "Teal", tokens: teal),
    .init(name: "Purple", tokens: purple),
    .init(name: "Orange", tokens: orange),
  ]

  private static let grey = ramp("Grey", [
    ("50", "#f9fafb", "#202027"),
    ("100", "#f2f4f6", "#2c2c35"),
    ("200", "#e5e8eb", "#3c3c47"),
    ("300", "#d1d6db", "#4d4d59"),
    ("400", "#b0b8c1", "#62626d"),
    ("500", "#8b95a1", "#7e7e87"),
    ("600", "#6b7684", "#9e9ea4"),
    ("700", "#4e5968", "#c3c3c6"),
    ("800", "#333d4b", "#e4e4e5"),
    ("900", "#191f28", "#ffffff"),
  ])

  private static let blue = ramp("Blue", [
    ("50", "#e8f3ff", "#202c4d"),
    ("100", "#c9e2ff", "#23386a"),
    ("200", "#90c2ff", "#25478c"),
    ("300", "#64a8ff", "#265ab3"),
    ("400", "#4593fc", "#2970d9"),
    ("500", "#3182f6", "#3485fa"),
    ("600", "#2272eb", "#449bff"),
    ("700", "#1b64da", "#61b0ff"),
    ("800", "#1957c2", "#8fcdff"),
    ("900", "#194aa6", "#c8e7ff"),
  ])

  private static let green = ramp("Green", [
    ("50", "#f0faf6", "#153729"),
    ("100", "#aeefd5", "#135338"),
    ("200", "#76e4b8", "#136d47"),
    ("300", "#3fd599", "#138a59"),
    ("400", "#15c47e", "#13a065"),
    ("500", "#03b26c", "#16bb76"),
    ("600", "#02a262", "#26cf88"),
    ("700", "#029359", "#4ee4a6"),
    ("800", "#028450", "#82f6c5"),
    ("900", "#027648", "#ccffea"),
  ])

  private static let red = ramp("Red", [
    ("50", "#ffeeee", "#3c2020"),
    ("100", "#ffd4d6", "#562025"),
    ("200", "#feafb4", "#7a242d"),
    ("300", "#fb8890", "#9e2733"),
    ("400", "#f66570", "#ca2f3d"),
    ("500", "#f04452", "#f04251"),
    ("600", "#e42939", "#fa616d"),
    ("700", "#d22030", "#fe818b"),
    ("800", "#bc1b2a", "#ffa8ad"),
    ("900", "#a51926", "#ffd1d3"),
  ])

  private static let yellow = ramp("Yellow", [
    ("50", "#fff9e7", "#3d2d1a"),
    ("100", "#ffefbf", "#724c1e"),
    ("200", "#ffe69b", "#b56f1d"),
    ("300", "#ffdd78", "#eb8b1e"),
    ("400", "#ffd158", "#ffa126"),
    ("500", "#ffc342", "#ffb134"),
    ("600", "#ffb331", "#ffc259"),
    ("700", "#faa131", "#ffd68a"),
    ("800", "#ee8f11", "#ffe5b2"),
    ("900", "#dd7d02", "#fff1d4"),
  ])

  private static let teal = ramp("Teal", [
    ("50", "#edf8f8", "#203537"),
    ("100", "#bce9e9", "#224e51"),
    ("200", "#89d8d8", "#226368"),
    ("300", "#58c7c7", "#247e85"),
    ("400", "#30b6b6", "#26939a"),
    ("500", "#18a5a5", "#2eaab2"),
    ("600", "#109595", "#43bec7"),
    ("700", "#0c8585", "#65d4dc"),
    ("800", "#097575", "#9be8ee"),
    ("900", "#076565", "#d6fcff"),
  ])

  private static let purple = ramp("Purple", [
    ("50", "#f9f0fc", "#3f2447"),
    ("100", "#edccf8", "#522361"),
    ("200", "#da9bef", "#66247b"),
    ("300", "#c770e4", "#7b2595"),
    ("400", "#b44bd7", "#962fb5"),
    ("500", "#a234c7", "#ae3dd1"),
    ("600", "#9128b4", "#c353e5"),
    ("700", "#8222a2", "#d77cf2"),
    ("800", "#73228e", "#eaacfc"),
    ("900", "#65237b", "#f6d9ff"),
  ])

  private static let orange = ramp("Orange", [
    ("50", "#fff3e0", "#3d2500"),
    ("100", "#ffe0b0", "#563200"),
    ("200", "#ffcd80", "#804600"),
    ("300", "#ffbd51", "#a85f00"),
    ("400", "#ffa927", "#cf7200"),
    ("500", "#fe9800", "#f18600"),
    ("600", "#fb8800", "#fd9528"),
    ("700", "#f57800", "#ffa861"),
    ("800", "#ed6700", "#ffc39e"),
    ("900", "#e45600", "#ffe4d6"),
  ])

  private static func ramp(
    _ name: String,
    _ values: [(step: String, light: String, dark: String)],
  ) -> [AppColorToken] {
    values.map { value in
      AppColorToken(
        name: "\(name) \(value.step)",
        lightHex: value.light,
        darkHex: value.dark,
        usage: "Base/\(name)/\(name) \(value.step)",
      )
    }
  }
}
