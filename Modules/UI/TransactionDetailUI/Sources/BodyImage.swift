import ButtonsUI
import CoreGraphics
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

// swiftlint:disable:next no_unchecked_sendable -- A CGImage never changes.
nonisolated struct BodyImage: @unchecked Sendable {
  static let mostPixels = 64_000_000
  static let longestSide = 4096

  let width: Int
  let height: Int
  let picture: CGImage

  var size: Int {
    picture.bytesPerRow * picture.height
  }

  init?(_ data: Data) {
    guard
      let source = BodyImageSource(data),
      let picture = source.picture(longestSide: Self.longestSide)
    else { return nil }
    width = source.width
    height = source.height
    self.picture = picture
  }

  @concurrent
  static func read(_ data: Data) async -> BodyImage? {
    BodyImage(data)
  }

  static func copy(of data: Data) -> CopyContent? {
    guard let source = BodyImageSource(data) else { return nil }
    let longestSide = max(source.width, source.height)
    guard let picture = source.picture(longestSide: longestSide) else { return nil }
    var types = [CopyContent.TypedData(type: source.type, data: data)]
    if source.type != UTType.png.identifier, let png = png(of: picture) {
      types.append(CopyContent.TypedData(type: UTType.png.identifier, data: png))
    }
    return .picture(types)
  }

  private static func png(of picture: CGImage) -> Data? {
    let data = NSMutableData()
    let type = UTType.png.identifier as CFString
    guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, type, 1, nil) else { return nil }
    CGImageDestinationAddImage(destination, picture, nil)
    return CGImageDestinationFinalize(destination) ? data as Data : nil
  }
}

nonisolated extension BodyImage {
  static func isWhole(_ data: Data, type: String) -> Bool {
    switch type {
    case UTType.png.identifier:
      data.range(of: Data("IEND".utf8), options: .backwards) != nil

    case UTType.jpeg.identifier:
      isWholeJPEG(data)

    case UTType.gif.identifier:
      data.last(where: { $0 != 0 }) == 0x3B

    case UTType.webP.identifier:
      data.count >= 8 + number(data.dropFirst(4).prefix(4).reversed())

    default:
      hasWholeBoxes(data)
    }
  }

  private static func isWholeJPEG(_ data: Data) -> Bool {
    var rest = data.dropFirst(2)
    while rest.count >= 4, rest.first == 0xFF {
      let kind = rest[rest.startIndex + 1]
      guard kind != 0xDA else { break }
      rest = rest.dropFirst(kind == 0xFF ? 1 : 2 + number(rest.dropFirst(2).prefix(2)))
    }
    return rest.range(of: Data([0xFF, 0xD9])) != nil
  }

  private static func hasWholeBoxes(_ data: Data) -> Bool {
    guard data.dropFirst(4).starts(with: "ftyp".utf8) else { return true }
    var rest = data
    while rest.count >= 8 {
      var length = number(rest.prefix(4))
      if length == 0 {
        return true
      }
      if length == 1 {
        length = number(rest.dropFirst(8).prefix(8))
      }
      guard length >= 8, length <= rest.count else { return false }
      rest = rest.dropFirst(length)
    }
    return rest.isEmpty
  }

  private static func number(_ bytes: some Sequence<UInt8>) -> Int {
    bytes.reduce(0) { $0 << 8 | Int($1) }
  }
}

private nonisolated struct BodyImageSource {
  let type: String
  let width: Int
  let height: Int
  private let source: CGImageSource
  private let index: Int

  init?(_ data: Data) {
    let options = [kCGImageSourceShouldCache: false] as CFDictionary
    guard
      let source = CGImageSourceCreateWithData(data as CFData, options),
      let type = CGImageSourceGetType(source) as String?,
      BodyImage.isWhole(data, type: type)
    else { return nil }
    let index = CGImageSourceGetPrimaryImageIndex(source)
    let properties = CGImageSourceCopyPropertiesAtIndex(source, index, options) as? [CFString: Any]
    guard
      let width = properties?[kCGImagePropertyPixelWidth] as? Int, width > 0,
      let height = properties?[kCGImagePropertyPixelHeight] as? Int, height > 0,
      width <= BodyImage.mostPixels / height
    else { return nil }
    let isOnItsSide = (properties?[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
    self.type = type
    self.width = isOnItsSide ? height : width
    self.height = isOnItsSide ? width : height
    self.source = source
    self.index = index
  }

  func picture(longestSide: Int) -> CGImage? {
    let options = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceShouldCacheImmediately: true,
      kCGImageSourceThumbnailMaxPixelSize: longestSide,
    ] as [CFString: Any]
    return CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
  }
}

struct BodyImageView: View {
  let image: BodyImage

  var body: some View {
    Image(image.picture, scale: 1, label: Text("Image"))
      .resizable()
      .aspectRatio(contentMode: .fit)
      .frame(maxWidth: CGFloat(image.width), maxHeight: CGFloat(image.height), alignment: .topLeading)
  }
}
