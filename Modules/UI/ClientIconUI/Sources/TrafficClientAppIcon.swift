import AppKit
import ProxyEngine
import SwiftUI

public struct TrafficClientAppIcon: View {
  public static let size: CGFloat = 14

  let app: TrafficClientApp
  let size: CGFloat

  public init(app: TrafficClientApp, size: CGFloat = TrafficClientAppIcon.size) {
    self.app = app
    self.size = size
  }

  public var body: some View {
    Group {
      if let icon = TrafficClientAppIconCache.icon(atPath: app.path) {
        Image(nsImage: icon)
          .resizable()
          .interpolation(.high)
      } else {
        Image(systemName: "app.dashed")
          .font(.system(size: size - 3))
          .foregroundStyle(.secondary)
      }
    }
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }
}

@MainActor
enum TrafficClientAppIconCache {
  private static let icons: NSCache<NSString, NSImage> = .init()
  private static var missingSince: [String: ContinuousClock.Instant] = [:]
  private static let missingInterval: Duration = .seconds(10)

  static func icon(atPath path: String) -> NSImage? {
    if let icon = icons.object(forKey: path as NSString) {
      return icon
    }
    let now = ContinuousClock.now
    if let since = missingSince[path], now - since < missingInterval {
      return nil
    }
    guard FileManager.default.fileExists(atPath: path) else {
      missingSince[path] = now
      return nil
    }
    missingSince[path] = nil
    let icon = NSWorkspace.shared.icon(forFile: path)
    icons.setObject(icon, forKey: path as NSString)
    return icon
  }
}
