import SwiftUI

public struct AppTypographyToken: Identifiable {
  public let name: String
  public let font: Font
  public let size: CGFloat
  public let lineHeight: String
  public let sample: String
  public let usage: String

  public var id: String {
    name
  }

  public var spec: String {
    "\(Int(size))pt / \(lineHeight)"
  }
}

public enum AppTypographyTokens {
  public static let semantic: [AppTypographyToken] = [
    .init(
      name: "Display/Large",
      font: .lensDisplayLarge,
      size: 30,
      lineHeight: "135%",
      sample: "Inspect traffic without breaking your environment",
      usage: "First-run hero and rare empty-state headlines",
    ),
    .init(
      name: "Display/Small",
      font: .lensDisplaySmall,
      size: 26,
      lineHeight: "135%",
      sample: "Capture HTTPS in five minutes",
      usage: "Welcome panels and major setup milestones",
    ),
    .init(
      name: "Title/Medium",
      font: .lensTitleMedium,
      size: 22,
      lineHeight: "135%",
      sample: "Trust the Lens root certificate",
      usage: "Sheets, setup steps, and permission moments",
    ),
    .init(
      name: "Title/xSmall",
      font: .lensTitleXSmall,
      size: 17,
      lineHeight: "135%",
      sample: "Proxy Configuration",
      usage: "Panel titles and compact section headers",
    ),
    .init(
      name: "Body/Medium",
      font: .lensBodyMedium,
      size: 17,
      lineHeight: "150%",
      sample: "Lens runs a local proxy on 127.0.0.1.",
      usage: "First-run guidance and modal body copy",
    ),
    .init(
      name: "Label/Small",
      font: .lensLabelSmall,
      size: 15,
      lineHeight: "125.2%",
      sample: "Start Capturing",
      usage: "Buttons, pills, and interactive labels",
    ),
    .init(
      name: "Subtext/Medium",
      font: .lensSubtextMedium,
      size: 13,
      lineHeight: "135%",
      sample: "Generated locally on this Mac",
      usage: "Metadata and secondary labels",
    ),
    .init(
      name: "App/Mono",
      font: .appMono,
      size: 12,
      lineHeight: "Native",
      sample: "GET https://api.example.com/v1/users",
      usage: "URLs, hosts, ports, headers, payload values",
    ),
  ]
}
