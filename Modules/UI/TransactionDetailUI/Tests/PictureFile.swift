import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

enum PictureFile {
  static func data(_ type: UTType, width: Int, height: Int, orientation: Int = 1) throws -> Data {
    let context = try #require(CGContext(
      data: nil,
      width: width,
      height: height,
      bitsPerComponent: 8,
      bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceGray(),
      bitmapInfo: CGImageAlphaInfo.none.rawValue,
    ))
    context.setFillColor(gray: 0.6, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height / 2))
    let picture = try #require(context.makeImage())
    let data = NSMutableData()
    let identifier = type.identifier as CFString
    let destination = try #require(CGImageDestinationCreateWithData(data as CFMutableData, identifier, 1, nil))
    CGImageDestinationAddImage(destination, picture, [kCGImagePropertyOrientation: orientation] as CFDictionary)
    try #require(CGImageDestinationFinalize(destination))
    return data as Data
  }
}
