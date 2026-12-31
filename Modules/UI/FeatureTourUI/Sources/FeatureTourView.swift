import DesignTokens
import OnboardingIntroUI
import SwiftUI
import WorkspaceChromeUI

public struct FeatureTourView: View {
  var primaryTitle: String = .init(localized: "Continue")
  var primaryShortcut: KeyboardShortcut?
  var onBack: (() -> Void)?
  let onContinue: () -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var colorScheme
  @State private var playback: FeatureTourPlayback = .init()
  @State private var hostingWindow: NSWindow?
  @State private var isVisibleAndActive = false

  private var motionReduced: Bool {
    #if DEBUG
    reduceMotion || ProcessInfo.processInfo.environment["LENS_TOUR_REDUCE_MOTION"] == "1"
    #else
    reduceMotion
    #endif
  }

  private var isPlaying: Bool {
    !playback.isPaused && !motionReduced && isVisibleAndActive
  }

  private var chapterAnimation: Animation? {
    motionReduced ? nil : .spring(response: 0.5, dampingFraction: 0.86)
  }

  public var body: some View {
    ZStack {
      Color.lensBackgroundDefault
      CobaltBackground(animated: isPlaying)
        .opacity(0.18)
        .accessibilityHidden(true)

      HStack(alignment: .center, spacing: 36) {
        introduction
          .frame(width: 330)

        demonstration
          .frame(maxWidth: .infinity)
      }
      .padding(.horizontal, 46)
      .padding(.top, 64)
      .padding(.bottom, 86)
    }
    .overlay(alignment: .bottom) { footer }
    .frame(width: 1040, height: 660)
    .background {
      WindowAccessor { window in
        Task { @MainActor in
          hostingWindow = window
          updatePlaybackVisibility()
        }
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) { _ in
      updatePlaybackVisibility()
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      updatePlaybackVisibility()
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
      updatePlaybackVisibility()
    }
    .task(id: isPlaying) {
      guard isPlaying else { return }
      var previous = ProcessInfo.processInfo.systemUptime
      while !Task.isCancelled {
        do {
          try await Task.sleep(for: .milliseconds(16))
        } catch {
          return
        }
        guard !Task.isCancelled else { return }
        let now = ProcessInfo.processInfo.systemUptime
        playback.advance(by: now - previous, reduceMotion: motionReduced)
        previous = now
      }
    }
  }

  private func updatePlaybackVisibility() {
    isVisibleAndActive = NSApp.isActive && hostingWindow?.occlusionState.contains(.visible) == true
  }

  private var introduction: some View {
    VStack(alignment: .leading, spacing: 22) {
      VStack(alignment: .leading, spacing: 14) {
        LensMark()
          .foregroundStyle(Color.lensFillBrand)
          .frame(width: 40, height: 40)
          .accessibilityHidden(true)
        Text("Meet Lens.\nMake traffic make sense.")
          .accessibilityIdentifier("tour-heading")
          .font(.system(size: 29, weight: .bold))
          .tracking(-0.8)
          .foregroundStyle(Color.lensTextStrong)
          .fixedSize(horizontal: false, vertical: true)
      }

      VStack(spacing: 8) {
        ForEach(FeatureTourChapter.allCases) { chapter in
          chapterCard(chapter)
        }
      }
      .animation(chapterAnimation, value: playback.chapter)
    }
  }

  private func chapterCard(_ chapter: FeatureTourChapter) -> some View {
    let selected = chapter == playback.chapter
    return Button {
      playback.select(chapter)
    } label: {
      HStack(alignment: .top, spacing: 12) {
        Group {
          if selected {
            Image(systemName: chapter.symbol)
              .foregroundStyle(Color.lensFillBrand)
          } else {
            Text("\(chapter.rawValue + 1)")
              .foregroundStyle(Color.lensTextTertiary)
          }
        }
        .font(.system(size: 14, weight: .medium))
        .frame(width: 18, height: 19)

        VStack(alignment: .leading, spacing: 9) {
          Text(chapter.title)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Color.lensTextStrong)
            .fixedSize(horizontal: false, vertical: true)
          if selected {
            Text(chapter.detail)
              .font(.system(size: 12))
              .lineSpacing(3)
              .foregroundStyle(Color.lensTextSecondary)
              .fixedSize(horizontal: false, vertical: true)
              .transition(.opacity)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(17)
      .frame(maxWidth: .infinity, minHeight: selected ? 139 : 53, alignment: .leading)
      .background(Color.lensBackgroundFloated.opacity(selected ? 1 : 0.62))
      .overlay(alignment: .bottomLeading) {
        if selected, !motionReduced {
          GeometryReader { geometry in
            Color.lensFillBrand
              .frame(width: geometry.size.width * playback.progress, height: 3)
          }
          .frame(height: 3)
          .accessibilityHidden(true)
        }
      }
      .clipShape(RoundedRectangle(cornerRadius: 11))
      .overlay {
        RoundedRectangle(cornerRadius: 11)
          .strokeBorder(Color.lensBorderDefault, lineWidth: 1)
      }
      .contentShape(RoundedRectangle(cornerRadius: 11))
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("tour-chapter-\(chapter.rawValue)")
    .accessibilityLabel(chapter.title)
    .accessibilityValue(selected ? "Selected" : "")
    .accessibilityHint(chapter.detail)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private var demonstration: some View {
    VStack(spacing: 15) {
      FeatureTourPreview(
        chapter: playback.chapter,
        elapsed: motionReduced ? FeatureTourPlayback.chapterDuration : playback.elapsed,
        reduceMotion: motionReduced,
      )
      .frame(height: 426)
      .shadow(color: .black.opacity(0.13), radius: 22, y: 12)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("Sample demonstration: \(playback.chapter.title)")

      HStack(spacing: 6) {
        Image(systemName: "play.rectangle")
        Text("Preview · Sample traffic")
      }
      .font(.system(size: 11))
      .foregroundStyle(Color.lensTextSecondary)
      .accessibilityIdentifier("tour-preview-caption")
    }
  }

  private var footer: some View {
    HStack(spacing: 16) {
      if let onBack {
        Button(action: onBack) { Label("Back", systemImage: "chevron.left") }
          .buttonStyle(.plain)
      }
      if motionReduced {
        Text("Motion reduced · Select a feature to explore")
          .foregroundStyle(Color.lensTextSecondary)
      } else {
        Button {
          playback.isPaused.toggle()
        } label: {
          Label(playback.isPaused ? "Resume tour" : "Pause tour", systemImage: playback.isPaused ? "play.fill" : "pause.fill")
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("tour-playback-toggle")
      }

      Spacer()
      Text("\(playback.chapter.rawValue + 1) of \(FeatureTourChapter.allCases.count)")
        .monospacedDigit()
        .foregroundStyle(Color.lensTextSecondary)
      Button(action: onContinue) {
        HStack(spacing: 10) {
          Text(primaryTitle)
          Image(systemName: "arrow.right")
        }
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(LensInk.panel(colorScheme))
        .padding(.horizontal, 22)
        .frame(height: 38)
        .background(LensInk.primaryFill(hovered: false, scheme: colorScheme), in: RoundedRectangle(cornerRadius: 9))
      }
      .buttonStyle(.pressable)
      .keyboardShortcut(primaryShortcut)
      .accessibilityIdentifier("tour-continue")
    }
    .font(.system(size: 12, weight: .medium))
    .foregroundStyle(Color.lensTextPrimary)
    .padding(.horizontal, 46)
    .padding(.bottom, 29)
  }
}

public struct FeatureTourWindow: View {
  @Environment(\.dismissWindow) private var dismissWindow

  public init() {
  }

  public var body: some View {
    FeatureTourView(primaryTitle: String(localized: "Done"), primaryShortcut: .cancelAction) {
      dismissWindow(id: "lens-feature-tour")
    }
    .ignoresSafeArea()
  }
}
