import AlertUI
import ButtonsUI
import DesignTokens
import SwiftUI
import ThemeUI

struct ShellSpaceCreationView: View {
  @Bindable var draft: ShellSpaceCreationDraft
  let existingNames: [String]
  let onCreate: () -> Void
  let onCancel: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.lensAppColorScheme) private var appColorScheme
  @Environment(\.colorScheme) private var colorScheme
  @FocusState private var nameFocused: Bool
  @State private var themeEditor: SeedThemeEditorSession = .init()

  private var animating: Bool {
    draft.phase != .editing && !reduceMotion
  }

  private var validation: String? {
    draft.validationMessage(existingNames: existingNames)
  }

  var body: some View {
    GeometryReader { geometry in
      VStack(spacing: 0) {
        emblem
          .frame(width: 64, height: 46)
          .scaleEffect(animating ? 2 : 1)
          .offset(y: animating ? geometry.size.height * 0.5 - (32 + 46 * 0.5) : 0)
          .animation(
            .spring(
              response: ShellSpaceCreationMotion.headerResponse,
              dampingFraction: ShellSpaceCreationMotion.headerDamping,
            )
            .delay(ShellSpaceCreationMotion.headerDelay),
            value: animating,
          )
          .opacity(draft.phase == .completing ? 0 : 1)
          .animation(.easeInOut(duration: ShellSpaceCreationMotion.completionFade), value: draft.phase)
          .padding(.top, 32)
          .padding(.bottom, 15)

        Text("Create a Space")
          .font(.system(size: 17, weight: .semibold))
          .frame(height: 26)
          .modifier(ShellCreationRowExit(active: animating, delay: 0.15))
          .padding(.bottom, 8)
        Text("Keep rules, collections, and\nsaved sessions together.")
          .font(.appBody)
          .multilineTextAlignment(.center)
          .foregroundStyle(.secondary)
          .modifier(ShellCreationRowExit(active: animating, delay: 0.12))
          .padding(.bottom, 30)

        VStack(alignment: .leading, spacing: 10) {
          TextField("Space name", text: $draft.name)
            .textFieldStyle(.roundedBorder)
            .focused($nameFocused)
            .onSubmit {
              if validation == nil {
                onCreate()
              }
            }
            .accessibilityIdentifier("newSpace-nameField")
            .modifier(ShellCreationRowExit(active: animating, delay: 0.09))

          Button(action: themeButtonTapped) {
            HStack {
              Image(systemName: "paintpalette")
              Text(draft.theme.dots.isEmpty ? "Choose a Theme" : "Edit Theme Color")
              Spacer(minLength: 0)
              Image(systemName: "chevron.right").font(.appCaption)
            }
            .font(.appBody)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .hoverHighlight()
          .accessibilityIdentifier("newSpace-themeButton")
          .modifier(ShellCreationRowExit(active: animating, delay: 0.03))

          if let message = draft.failureMessage ?? (draft.name.isEmpty ? nil : validation) {
            Text(message)
              .font(.appCaption)
              .foregroundStyle(.red)
              .accessibilityIdentifier("newSpace-validationMessage")
          }
        }
        .padding(.horizontal, 14)
        Spacer(minLength: 24)
        VStack(spacing: 8) {
          Button("Create Space", action: onCreate)
            .buttonStyle(.lensPrimary)
            .disabled(validation != nil)
            .accessibilityIdentifier("newSpace-createButton")
          Button("Cancel", action: onCancel)
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("newSpace-cancelButton")
        }
        .opacity(animating ? 0 : 1)
        .animation(.easeInOut(duration: 0.2), value: animating)
        .padding(.bottom, 24)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .disabled(draft.phase != .editing)
    }
    .background {
      SeedThemePopoverAnchor(
        state: themeEditor.state,
        isPresented: themeEditor.isOpen && draft.phase == .editing,
        onClose: themeEditor.close,
      )
      .allowsHitTesting(false)
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("shell-space-creation")
    .onAppear { nameFocused = true }
    .onDisappear { themeEditor.close() }
    .onChange(of: draft.phase) { _, phase in
      if phase != .editing {
        themeEditor.close()
      }
    }
    .onChange(of: systemIsDark) { _, isDark in
      themeEditor.state.systemIsDark = isDark
    }
    .onExitCommand {
      if themeEditor.isOpen {
        themeEditor.close()
      } else if draft.phase == .editing {
        onCancel()
      }
    }
  }

  private var systemIsDark: Bool {
    (appColorScheme ?? colorScheme) == .dark
  }

  private func themeButtonTapped() {
    guard !themeEditor.isOpen else { return }
    themeEditor.open(creationDraft: draft, systemIsDark: systemIsDark)
  }

  private var emblem: some View {
    ShellCreationEmblem(rotation: animating ? 180 : 0, mergeProgress: animating ? 1 : 0)
      .accessibilityHidden(true)
  }
}

private struct ShellCreationEmblem: View, Animatable {
  nonisolated var rotation: Double
  nonisolated var mergeProgress: Double

  nonisolated var animatableData: AnimatablePair<Double, Double> {
    get { AnimatablePair(rotation, mergeProgress) }
    set { rotation = newValue.first; mergeProgress = newValue.second }
  }

  var body: some View {
    ZStack {
      if rotation < 90 {
        ForEach(Array(["terminal", "network", "doc.text"].enumerated()), id: \.offset) { index, symbol in
          card(symbol: symbol, opacity: 0.12 + Double(index) * 0.08)
            .rotationEffect(.degrees(Double(index - 1) * 18 * (1 - mergeProgress)))
            .offset(
              x: Double(index - 1) * 20 * (1 - mergeProgress),
              y: index == 1 ? -4 * (1 - mergeProgress) : 0,
            )
        }
      } else {
        card(symbol: "checkmark", opacity: 0.28)
          .rotation3DEffect(.degrees(180), axis: (x: 1, y: 0, z: 0))
      }
    }
    .rotation3DEffect(.degrees(rotation), axis: (x: 1, y: 0, z: 0))
  }

  private func card(symbol: String, opacity: Double) -> some View {
    RoundedRectangle(cornerRadius: 6)
      .fill(Color.accentColor.opacity(opacity))
      .overlay { Image(systemName: symbol).font(.system(size: 16)).foregroundStyle(.primary) }
      .frame(width: 32, height: 42)
  }
}

private struct ShellCreationRowExit: ViewModifier {
  let active: Bool
  let delay: Double
  func body(content: Content) -> some View {
    content
      .offset(y: active ? ShellSpaceCreationMotion.rowDistance : 0)
      .animation(.spring(
        response: ShellSpaceCreationMotion.rowResponse,
        dampingFraction: ShellSpaceCreationMotion.rowDamping,
      ).delay(delay), value: active)
      .opacity(active ? 0 : 1)
      .animation(.easeInOut(duration: ShellSpaceCreationMotion.rowFadeDuration).delay(delay), value: active)
  }
}
