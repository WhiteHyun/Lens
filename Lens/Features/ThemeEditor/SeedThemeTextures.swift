import AppKit
import Metal

@MainActor
enum SeedThemeTextures {
  nonisolated static let weights: [Float] = [0.8, 0.15, 0.6, 0.4]
  nonisolated static func opacity(noise: Double, texture: Int, isActive: Bool) -> Float {
    let index = (texture % 4 + 4) % 4
    let originalWeights: [Double] = [0.8, 0.15, 0.6, 0.4]
    return Float(min(max(noise, 0), 1) * originalWeights[index]) * (isActive ? 1 : 0.25)
  }

  nonisolated static let periodPoints: CGFloat = 100
  nonisolated static let pixelSize = 200
  nonisolated static let knobPixelSize = 112
  nonisolated static let knobOpacity = 0.6
  nonisolated static let knobScale = 1.2

  private static let tiles = makeTiles()
  private static let images = tiles.map { makeImage($0) }
  private static let knobImages = makeKnobTiles().map { makeImage($0, side: knobPixelSize) }

  static func image(for index: Int) -> CGImage {
    images[(index % images.count + images.count) % images.count]
  }

  static func knobImage(for index: Int) -> CGImage {
    knobImages[(index % knobImages.count + knobImages.count) % knobImages.count]
  }

  static func makeMetalTextures(device: any MTLDevice, backingScale: CGFloat = 2) throws -> [any MTLTexture] {
    let side = max(1, Int(periodPoints * max(backingScale, 0.01)))
    return try tiles.enumerated().map { index, tile in
      let descriptor = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: .rgba8Unorm,
        width: side,
        height: side,
        mipmapped: false,
      )
      descriptor.usage = .shaderRead
      descriptor.storageMode = .shared
      guard let texture = device.makeTexture(descriptor: descriptor) else {
        throw TextureError.allocationFailed
      }
      texture.label = "Independent theme texture \(index)"
      let pixels: [UInt8]
      if side == pixelSize {
        pixels = tile
      } else {
        var resized = [UInt8](repeating: 0, count: side * side * 4)
        for y in 0 ..< side {
          let sourceY = min(pixelSize - 1, Int((Double(y) + 0.5) / Double(side) * Double(pixelSize)))
          for x in 0 ..< side {
            let sourceX = min(pixelSize - 1, Int((Double(x) + 0.5) / Double(side) * Double(pixelSize)))
            let source = (sourceY * pixelSize + sourceX) * 4
            let target = (y * side + x) * 4
            for channel in 0 ..< 4 {
              resized[target + channel] = tile[source + channel]
            }
          }
        }
        pixels = resized
      }
      pixels.withUnsafeBytes { bytes in
        texture.replace(
          region: MTLRegionMake2D(0, 0, side, side),
          mipmapLevel: 0,
          withBytes: bytes.baseAddress!,
          bytesPerRow: side * 4,
        )
      }
      return texture
    }
  }

  private enum TextureError: Error { case allocationFailed }

  private static func makeImage(_ pixels: [UInt8], side: Int = pixelSize) -> CGImage {
    let provider = CGDataProvider(data: Data(pixels) as CFData)!
    return CGImage(
      width: side,
      height: side,
      bitsPerComponent: 8,
      bitsPerPixel: 32,
      bytesPerRow: side * 4,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
      provider: provider,
      decode: nil,
      shouldInterpolate: true,
      intent: .defaultIntent,
    )!
  }

  private static func makeTiles() -> [[UInt8]] {
    var random = Random(seed: 0x739D_4218_F0BC_A651)
    var output = [[UInt8]]()

    let grainQuantiles: [[Double]] = [
      [3, 7, 13, 21, 27, 39, 51, 60, 65, 66, 66, 66, 66],
      [1, 7, 13, 22, 28, 39, 51, 60, 65, 65, 66, 66, 66],
      [3, 7, 14, 22, 28, 39, 52, 60, 65, 65, 66, 66, 66],
    ]
    let grainKernel = [-0.035, 0.245, 1.0, 0.245, -0.035]
    let grain = grainQuantiles.map { quantiles in
      quantileMap(filtered(random.field(), x: grainKernel, y: grainKernel), values: quantiles)
    }
    output.append(rgba(channels: grain, alpha: 66))

    let sandKernel = [-0.018, 0.39, 1.0, 0.39, -0.018]
    let sand = quantileMap(
      filtered(random.field(), x: sandKernel, y: sandKernel),
      values: [13, 31, 51, 77, 94, 127, 170, 213, 237, 244, 251, 253, 255],
    )
    output.append(rgba(channels: [sand, sand, sand], alpha: 255))

    let denimNoise = normalized(filtered(random.field(), x: [0.085, 1, 0.085], y: [0.32, 1, 0.32]))
    var denim = [Double](repeating: 0, count: pixelSize * pixelSize)
    for y in 0 ..< pixelSize {
      for x in 0 ..< pixelSize {
        let angle = 2 * Double.pi * (0.20 * Double(x) - 0.22 * Double(y)) + 1.137
        let horizontal = 2 * Double.pi * Double(x)
        denim[y * pixelSize + x] = sqrt(1.496) * cos(angle) - sqrt(0.039) * cos(2 * angle)
          + sqrt(0.0254) * cos(horizontal * 0.405 + 0.743)
          + sqrt(0.0206) * cos(horizontal * 0.30 + 2.185)
          + sqrt(0.2095) * denimNoise[y * pixelSize + x]
      }
    }
    denim = normalized(denim).map { (0.8413252941174333 + 0.049330170695329446 * $0) * 255 }
    output.append(rgba(channels: [denim, denim, denim], alpha: 255))

    let fibers = normalized(filtered(
      random.field(),
      x: [0.02, 0.208, 1, 0.208, 0.02],
      y: [0.04, 0.214, 1, 0.214, 0.04],
    ))
    let broad = normalized(filtered(
      random.field(),
      x: gaussianKernel(sigma: 3.5),
      y: gaussianKernel(sigma: 4.5),
    ))
    var tweed = [Double](repeating: 0, count: pixelSize * pixelSize)
    for y in 0 ..< pixelSize {
      for x in 0 ..< pixelSize {
        let across = 2 * Double.pi * 0.1875 * Double(x)
        let along = 2 * Double.pi * 0.125 * Double(y)
        tweed[y * pixelSize + x] = sqrt(0.78) * fibers[y * pixelSize + x]
          + sqrt(0.08) * broad[y * pixelSize + x]
          + sqrt(0.12) * cos(across + along + 0.917)
          + sqrt(0.12) * cos(across - along + 2.731)
          + sqrt(0.04) * cos(2 * across + 1.249)
      }
    }
    tweed = quantileMap(tweed, values: [133, 144, 152, 160, 165, 172, 180, 188, 195, 199, 205, 212, 218])
    output.append(rgba(channels: [tweed, tweed, tweed], alpha: 255))
    return output
  }

  private static func makeKnobTiles() -> [[UInt8]] {
    let side = knobPixelSize
    var random = Random(seed: 0xC83A_941E_2176_BD05)
    var result = [[UInt8]]()
    let grainNoise = normalized(filtered(
      random.field(side: side),
      x: [0.12, 1, 0.12],
      y: [0.1, 1, 0.1],
      side: side,
    ))
    var grain = [Double](repeating: 0, count: side * side)
    for y in 0 ..< side {
      for x in 0 ..< side {
        let position = (Double(y) + 0.5) / Double(side)
        let t = min(1, max(0, (position - 0.1) / 0.76))
        let gradient = 0.238 - 0.102 * t * t * (3 - 2 * t)
        grain[y * side + x] = min(0.314, max(0.02, gradient + 0.044 * grainNoise[y * side + x])) * 255
      }
    }
    var grainBytes = rgba(
      channels: [grain.map { $0 * 0.9865 }, grain, grain.map { $0 * 1.0135 }],
      alpha: 128,
      side: side,
    )
    for index in 0 ..< (side * 4) {
      grainBytes[index] = 0
    }
    result.append(grainBytes)

    let sandKernel = [-0.015, 0.27, 1.0, 0.27, -0.015]
    let sand = quantileMap(
      filtered(random.field(side: side), x: sandKernel, y: sandKernel, side: side),
      values: [65, 89, 115, 145, 161, 186, 205, 219, 227, 230, 233, 235, 236],
    )
    result.append(rgba(channels: [sand, sand, sand], alpha: 255, side: side))

    let denimNoise = normalized(filtered(
      random.field(side: side),
      x: [0.06, 1, 0.06],
      y: [0.20, 1, 0.20],
      side: side,
    ))
    var denim = [Double](repeating: 0, count: side * side)
    for y in 0 ..< side {
      for x in 0 ..< side {
        let angle = 2 * Double.pi * (0.125 * Double(x) - 0.1375 * Double(y)) + 0.731
        denim[y * side + x] = sqrt(1.20) * cos(angle) - sqrt(0.13) * cos(2 * angle)
          + sqrt(0.053) * (x.isMultiple(of: 2) ? 1 : -1)
          + sqrt(0.087) * cos(2 * Double.pi * 0.42857142857 * Double(x) + 1.423)
          + sqrt(0.2385) * denimNoise[y * side + x]
      }
    }
    denim = quantileMap(denim, values: [156, 166, 174, 185, 190, 202, 218, 229, 238, 242, 250, 255, 255])
    result.append(rgba(channels: [denim, denim, denim], alpha: 255, side: side))

    let fine = normalized(filtered(
      random.field(side: side),
      x: [0.015, 0.19, 1, 0.19, 0.015],
      y: [0.04, 0.236, 1, 0.236, 0.04],
      side: side,
    ))
    let broad = normalized(filtered(
      random.field(side: side),
      x: gaussianKernel(sigma: 2),
      y: gaussianKernel(sigma: 4),
      side: side,
    ))
    var tweed = [Double](repeating: 0, count: side * side)
    for y in 0 ..< side {
      for x in 0 ..< side {
        let a = 2 * Double.pi * 0.1125 * Double(x)
        let b = 2 * Double.pi * 0.075 * Double(y)
        tweed[y * side + x] = sqrt(0.90) * fine[y * side + x] + sqrt(0.06) * broad[y * side + x]
          + sqrt(0.03) * cos(a + b + 1.237) + sqrt(0.03) * cos(a - b + 2.331)
          + sqrt(0.02) * cos(2 * a + 0.417)
      }
    }
    tweed = quantileMap(tweed, values: [125, 133, 144, 153, 158, 168, 180, 191, 200, 205, 213, 220, 222])
    result.append(rgba(channels: [tweed, tweed, tweed], alpha: 255, side: side))
    return result
  }

  private static func rgba(channels: [[Double]], alpha: UInt8, side: Int = pixelSize) -> [UInt8] {
    var bytes = [UInt8](repeating: alpha, count: side * side * 4)
    for index in 0 ..< (side * side) {
      for channel in 0 ..< 3 {
        bytes[index * 4 + channel] = UInt8(min(Double(alpha), max(0, channels[channel][index].rounded())))
      }
    }
    return bytes
  }

  private static func quantileMap(_ field: [Double], values: [Double]) -> [Double] {
    let probabilities = [0.0, 0.001, 0.01, 0.05, 0.1, 0.25, 0.5, 0.75, 0.9, 0.95, 0.99, 0.999, 1.0]
    let ranks = field.indices.sorted { field[$0] < field[$1] }
    var result = field
    var interval = 0
    for (rank, position) in ranks.enumerated() {
      let probability = (Double(rank) + 0.5) / Double(field.count)
      while interval < probabilities.count - 2, probability > probabilities[interval + 1] {
        interval += 1
      }
      let fraction = (probability - probabilities[interval]) / (probabilities[interval + 1] - probabilities[interval])
      result[position] = values[interval] + fraction * (values[interval + 1] - values[interval])
    }
    return result
  }

  private static func normalized(_ field: [Double]) -> [Double] {
    let mean = field.reduce(0, +) / Double(field.count)
    let variance = field.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(field.count)
    let scale = 1 / sqrt(max(variance, 1e-20))
    return field.map { ($0 - mean) * scale }
  }

  private static func gaussianKernel(sigma: Double) -> [Double] {
    let radius = Int(ceil(3 * sigma))
    return (-radius ... radius).map { exp(-Double($0 * $0) / (2 * sigma * sigma)) }
  }

  private static func filtered(
    _ field: [Double],
    x horizontal: [Double],
    y vertical: [Double],
    side: Int = pixelSize,
  ) -> [Double] {
    var intermediate = field
    var result = field
    let rx = horizontal.count / 2
    let ry = vertical.count / 2
    for y in 0 ..< side {
      for x in 0 ..< side {
        var value = 0.0
        for tap in horizontal.indices {
          value += field[y * side + (x + tap - rx + side) % side] * horizontal[tap]
        }
        intermediate[y * side + x] = value
      }
    }
    for y in 0 ..< side {
      for x in 0 ..< side {
        var value = 0.0
        for tap in vertical.indices {
          value += intermediate[((y + tap - ry + side) % side) * side + x] * vertical[tap]
        }
        result[y * side + x] = value
      }
    }
    return result
  }

  private struct Random {
    var state: UInt64
    init(seed: UInt64) {
      state = seed
    }

    mutating func uniform() -> Double {
      state &+= 0x9E37_79B9_7F4A_7C15
      var value = state
      value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
      value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
      value ^= value >> 31
      return (Double(value >> 11) + 0.5) / 9_007_199_254_740_992
    }

    mutating func field(side: Int = SeedThemeTextures.pixelSize) -> [Double] {
      var result = [Double](repeating: 0, count: side * side)
      for index in stride(from: 0, to: result.count, by: 2) {
        let radius = sqrt(-2 * log(uniform()))
        let angle = 2 * Double.pi * uniform()
        result[index] = radius * cos(angle)
        result[index + 1] = radius * sin(angle)
      }
      return result
    }
  }
}
