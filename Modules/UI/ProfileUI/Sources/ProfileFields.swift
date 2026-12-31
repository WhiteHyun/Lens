import ButtonsUI
import DesignTokens
import SwiftUI
import TooltipUI

public struct ProfileFields: View {
  @Binding private var name: String
  @Binding private var emoji: String?
  private let submitted: () -> Void
  @State private var showsChoices = false

  public init(name: Binding<String>, emoji: Binding<String?>, submitted: @escaping () -> Void = {
  }) {
    _name = name
    _emoji = emoji
    self.submitted = submitted
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      HStack(spacing: AppLayout.Padding.sm) {
        Button { showsChoices.toggle() } label: {
          ProfileAvatar(name: name.isEmpty ? nil : name, emoji: emoji, size: 28)
        }
        .buttonStyle(.plain)
        .lensTooltip("Choose a Picture")
        .accessibilityLabel("Choose a Picture")
        .accessibilityIdentifier("profile-picture")
        TextField("Name", text: $name)
          .labelsHidden()
          .textFieldStyle(.roundedBorder)
          .onSubmit(submitted)
          .accessibilityIdentifier("profile-name")
      }
      if showsChoices {
        choices
      }
    }
  }

  private var choices: some View {
    LazyVGrid(columns: [GridItem(.adaptive(minimum: 30), spacing: 2)], spacing: 2) {
      choice(nil)
      ForEach(Self.emojis, id: \.self) { choice($0) }
    }
  }

  private func choice(_ choice: String?) -> some View {
    Button { choose(choice) } label: {
      ProfileAvatar(name: name.isEmpty ? nil : name, emoji: choice, size: 26)
        .frame(width: 30, height: 30)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .hoverHighlight(isActive: emoji != choice)
    .background(
      emoji == choice ? Color.lensFillHover : .clear,
      in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.md, style: .continuous),
    )
    .accessibilityLabel(choice.map { Text(verbatim: $0) } ?? Text("First Letter"))
    .accessibilityAddTraits(emoji == choice ? .isSelected : [])
  }

  private func choose(_ choice: String?) {
    emoji = choice
    showsChoices = false
  }

  static let emojis = "🦊🐻🐼🐨🐯🦁🐸🐵🐧🐤🦉🦄🐝🐙🐳🦖🌵🌻🍀🍄🌙🔥🌈🍋🍑🥑🍕🍩🎧🎨🚀🎲".map(String.init)
}
