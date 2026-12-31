import DesignTokens
import SwiftUI
import TabStripUI

public struct SectionStrip<Segment: Hashable & Identifiable>: View {
  let title: String
  let identifier: String
  let segments: [Segment]
  @Binding var selection: Segment
  let label: (Segment) -> String
  let holding: (Segment) -> SectionContent

  public init(
    title: String,
    identifier: String,
    segments: [Segment],
    selection: Binding<Segment>,
    label: @escaping (Segment) -> String,
    holding: @escaping (Segment) -> SectionContent,
  ) {
    self.title = title
    self.identifier = identifier
    self.segments = segments
    _selection = selection
    self.label = label
    self.holding = holding
  }

  public var body: some View {
    HStack(spacing: AppLayout.Padding.md) {
      Text(title)
        .font(.appBadge)
        .textCase(.uppercase)
        .foregroundStyle(.secondary)
        .fixedSize()
      LensTabStrip(
        items: segments,
        selection: $selection,
        identifier: { "sideBySide\(identifier)Section-\($0.id)" },
        title: label,
        keepsCountRoom: true,
        badge: { holding($0).badge },
      )
      .accessibilityElement(children: .contain)
      .accessibilityLabel("\(title) section")
    }
    .padding(.horizontal, AppLayout.Padding.md)
    .background(Color.lensBackgroundLower)
  }
}

extension SectionContent {
  public nonisolated var badge: LensTabBadge? {
    switch self {
    case .items(0), .nothing: .empty
    case let .items(count): .count(count)
    case .something: nil
    }
  }
}
