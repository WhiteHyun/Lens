import CoreImage.CIFilterBuiltins
import SwiftUI

public struct QRCodeView: View {
  let content: String
  let size: CGFloat

  public init(_ content: String, size: CGFloat = 160) {
    self.content = content
    self.size = size
  }

  public var body: some View {
    if let image = Self.generate(from: content) {
      Image(nsImage: image)
        .interpolation(.none)
        .resizable()
        .scaledToFit()
        .frame(width: size, height: size)
    } else {
      Image(systemName: "qrcode")
        .font(.system(size: size * 0.5))
        .foregroundStyle(.secondary)
        .frame(width: size, height: size)
    }
  }

  private static let context: CIContext = .init()

  static func generate(from string: String) -> NSImage? {
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(string.utf8)
    filter.correctionLevel = "M"

    guard let ciImage = filter.outputImage else { return nil }

    let scale = 10.0
    let scaled = ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))

    guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
    return NSImage(cgImage: cgImage, size: NSSize(width: scaled.extent.width, height: scaled.extent.height))
  }
}
