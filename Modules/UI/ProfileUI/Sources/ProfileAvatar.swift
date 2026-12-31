import DesignTokens
import SwiftUI

public struct ProfileAvatar: View {
  private let name: String?
  private let emoji: String?
  private let size: CGFloat
  @Environment(\.colorScheme) private var scheme

  public init(name: String?, emoji: String?, size: CGFloat = 24) {
    self.name = name
    self.emoji = emoji
    self.size = size
  }

  public var body: some View {
    Circle()
      .fill(LensInk.color(0.08, scheme: scheme))
      .frame(width: size, height: size)
      .overlay {
        if let emoji = emoji?.first {
          Text(verbatim: String(emoji)).font(.system(size: size * 0.54))
        } else if let letter = name?.first {
          Text(verbatim: String(letter).uppercased())
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(.secondary)
        } else {
          Image(systemName: "person.fill")
            .font(.system(size: size * 0.46))
            .foregroundStyle(.secondary)
        }
      }
      .clipShape(Circle())
      .accessibilityHidden(true)
  }
}
