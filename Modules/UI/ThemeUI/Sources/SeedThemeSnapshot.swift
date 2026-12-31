import Foundation

public nonisolated struct SeedThemeSnapshot: Codable, Equatable, Sendable {
  public var schemaVersion: Int
  public var hue: Double
  public var lightness: Double
  public var saturation: Double
  public var primaryColorSaturation: Double?
  public var count: Int
  public var wheel: UInt8
  public var intensity: Double
  public var noise: Double
  public var texture: Int
  public var appearance: String
  public var lower: Double
  public var upper: Double
  public var lightnessRangeIsForced: Bool

  public init(
    hue: Double = 0,
    lightness: Double = 0.75,
    saturation: Double = 1,
    primaryColorSaturation: Double? = nil,
    count: Int = 0,
    wheel: UInt8 = 0,
    intensity: Double = 0.8,
    noise: Double = 0,
    texture: Int = 0,
    appearance: String = "automatic",
    lower: Double = 0.01,
    upper: Double = 0.97,
    lightnessRangeIsForced: Bool = false,
    schemaVersion: Int = 1,
  ) {
    self.schemaVersion = schemaVersion
    self.hue = hue
    self.lightness = lightness
    self.saturation = saturation
    self.primaryColorSaturation = primaryColorSaturation
    self.count = count
    self.wheel = wheel
    self.intensity = intensity
    self.noise = noise
    self.texture = texture
    self.appearance = appearance
    self.lower = lower
    self.upper = upper
    self.lightnessRangeIsForced = lightnessRangeIsForced
  }

  public enum ValidationError: Error, Equatable { case invalidInputs }

  private enum CodingKeys: String, CodingKey {
    case schemaVersion
    case hue
    case lightness
    case saturation
    case primaryColorSaturation
    case count
    case wheel
    case intensity
    case noise
    case texture
    case appearance
    case lower
    case upper
    case lightnessRangeIsForced
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
    hue = try container.decode(Double.self, forKey: .hue)
    lightness = try container.decode(Double.self, forKey: .lightness)
    saturation = try container.decode(Double.self, forKey: .saturation)
    primaryColorSaturation = try container.decodeIfPresent(Double.self, forKey: .primaryColorSaturation)
    count = try container.decode(Int.self, forKey: .count)
    wheel = try container.decode(UInt8.self, forKey: .wheel)
    intensity = try container.decode(Double.self, forKey: .intensity)
    noise = try container.decode(Double.self, forKey: .noise)
    texture = try container.decode(Int.self, forKey: .texture)
    appearance = try container.decode(String.self, forKey: .appearance)
    lower = try container.decode(Double.self, forKey: .lower)
    upper = try container.decode(Double.self, forKey: .upper)
    lightnessRangeIsForced = try container.decode(Bool.self, forKey: .lightnessRangeIsForced)
    try validate()
  }

  public func validate() throws {
    let scalars = [hue, lightness, saturation, intensity, noise, lower, upper]
      + (primaryColorSaturation.map { [$0] } ?? [])
    guard
      schemaVersion == 1, scalars.allSatisfy({ $0.isFinite && (0 ... 1).contains($0) }),
      lower <= upper, (0 ... 3).contains(count), wheel <= 1,
      (0 ... 3).contains(texture), ["automatic", "light", "dark"].contains(appearance)
    else {
      throw ValidationError.invalidInputs
    }
  }
}
