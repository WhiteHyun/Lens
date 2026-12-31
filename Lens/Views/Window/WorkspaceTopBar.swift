import AppFeature
import ButtonsUI
import CollectionsFeature
import ComposableArchitecture
import DesignTokens
import LensFoundation
import MotionUI
import ProxyEngine
import SpaceAccessClient
import SwiftUI
import ToastUI
import TooltipUI
import WorkspaceChromeUI

extension View {
  func withWorkspaceTopBar(fallbackTitle: String) -> some View {
    modifier(WorkspaceTopBarHost(fallbackTitle: fallbackTitle))
  }
}

struct WorkspaceTopBar: View {
  @Environment(AppState.self) private var appState
  @Environment(\.workspaceSidebarControl) private var sidebar
  static let height: CGFloat = 44

  let context: WorkspaceTopBarContext
  var onNewRequest: (() -> Void)?

  var body: some View {
    HStack(spacing: AppLayout.Padding.sm) {
      HStack(spacing: AppLayout.Padding.xs) {
        if appState.trafficChat.isPresented {
          ChatGrip()
        }
        let showsToggle = sidebar?.isCollapsed == true && !appState.trafficChat.isPresented
        if showsToggle {
          WorkspaceSidebarToggle()
            .accessibilityHidden(sidebar?.isRevealed == true)
        }
        if appState.isShownFromCollections, let place = appState.placeBehind {
          Button("Back to \(place.title)", systemImage: "arrow.left", action: appState.goBack)
            .buttonStyle(.lensQuiet)
            .accessibilityIdentifier("trafficReturn")
        } else {
          if appState.isSessionInFront {
            sessionListButton
          }
          pageContext
            .padding(
              .leading,
              showsToggle || appState.isSessionInFront || appState.trafficChat.isPresented ? 0 : AppLayout.Padding.xs,
            )
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      WorkspaceModeSwitch(mode: appState.workspace.mode, select: appState.switchWorkspace)

      HStack(spacing: AppLayout.Padding.sm) {
        if !appState.trafficChat.isPresented {
          Button {
            appState.chatButtonTapped()
          } label: {
            ChatMark(height: 18).frame(width: 28, height: 28).contentShape(Rectangle()).hoverHighlight()
          }
          .buttonStyle(.plain)
          .lensTooltip("Lens Chat", shortcut: "⌘J")
          .accessibilityLabel("Lens Chat")
          .accessibilityIdentifier("workspaceChat")
        }
        if let onNewRequest {
          Button(action: onNewRequest) {
            Label("New Request", systemImage: "plus")
          }
          .buttonStyle(.lensQuiet)
          .lensTooltip("New Request", shortcut: "⌘T")
          .accessibilityIdentifier("workspaceNewRequest")
        }
      }
      .frame(maxWidth: .infinity, alignment: .trailing)
    }
    .padding(.horizontal, AppLayout.Padding.sm)
    .frame(height: Self.height)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("workspaceTopBar")
  }

  private var sessionListButton: some View {
    Button(action: appState.showSessionList) {
      Image(systemName: "chevron.left")
        .font(.appHeadline)
        .foregroundStyle(.secondary)
        .frame(width: 28, height: 28)
        .contentShape(Rectangle())
        .hoverHighlight()
    }
    .buttonStyle(.plain)
    .lensTooltip("Back to Sessions")
    .accessibilityLabel("Back to Sessions")
    .accessibilityIdentifier("sessionBack")
  }

  private var pageContext: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(context.title).font(.appHeadline)
      if let subtitle = context.subtitle {
        Text(subtitle).font(.appCaption).foregroundStyle(.secondary)
      }
    }
    .lineLimit(1)
    .lensTooltip(verbatim: appState.isSessionInFront ? [context.title, context.subtitle ?? ""].joined(separator: "\n") : "")
    .accessibilityHint(Text(verbatim: ""))
  }
}

private struct WorkspaceModeSwitch: View {
  @Environment(AppState.self) private var appState
  @Environment(\.workspaceSidebarControl) private var sidebar
  @State private var targeting = false
  let mode: WorkspaceNavigation.Mode
  let select: (WorkspaceNavigation.Mode) -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var scheme
  @GestureState private var dragX: CGFloat?
  private let width: CGFloat = 112

  var body: some View {
    let position = dragX.map { min(width, max(0, $0 - width / 2)) } ?? (mode == .traffic ? 0 : width)
    HStack(spacing: 0) {
      modeButton(.traffic, "Traffic", symbol: "waveform.path.ecg", identifier: "workspace-Traffic")
      modeButton(.collections, "Collections", symbol: "folder", identifier: "nav-Collections")
        .background {
          if targeting {
            RoundedRectangle(cornerRadius: 8).fill(.primary.opacity(0.08))
          }
        }
        .dropDestination(for: CapturedRequestDrag.self) { _, _ in false } isTargeted: { inside in
          targeting = inside && mode == .traffic && appState.appStore.collections.access.canPersistWorkspaceChanges
            && !appState.captureRunLibrary.isViewingSnapshot
        }
        .task(id: targeting) {
          guard targeting else { return }
          try? await Task.sleep(for: .milliseconds(350))
          guard !Task.isCancelled, targeting else { return }
          if sidebar?.isCollapsed == true {
            sidebar?.toggle()
          }
          select(.collections)
          targeting = false
        }
    }
    .background(alignment: .leading) {
      RoundedRectangle(cornerRadius: AppLayout.CornerRadius.lg)
        .fill(scheme == .dark ? Color.primary.opacity(0.18) : Color.lensBackgroundDefault)
        .shadow(color: .black.opacity(0.12), radius: 1, y: 1)
        .frame(width: width)
        .offset(x: position)
        .animation(dragX == nil ? Animation.lensSnappy.unlessReduced(reduceMotion) : nil, value: position)
        .allowsHitTesting(false)
    }
    .contentShape(Rectangle())
    .highPriorityGesture(
      DragGesture(minimumDistance: 4)
        .updating($dragX) { value, location, _ in location = value.location.x }
        .onEnded { value in select(value.location.x < width ? .traffic : .collections) }
    )
    .padding(AppLayout.Padding.xxs)
    .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
    .fixedSize()
  }

  private func modeButton(
    _ mode: WorkspaceNavigation.Mode,
    _ title: LocalizedStringKey,
    symbol: String,
    identifier: String,
  ) -> some View {
    let selected = self.mode == mode
    return Button {
      select(mode)
    } label: {
      Label(title, systemImage: symbol)
        .font(.appBody.weight(selected ? .semibold : .medium))
        .foregroundStyle(selected ? Color.primary : Color.secondary)
        .lineLimit(1)
        .frame(width: width, height: 28)
        .contentShape(Rectangle())
        .hoverHighlight(isActive: !selected && dragX == nil)
    }
    .buttonStyle(PressButtonStyle(WorkspaceModeButtonStyle()))
    .modifier(ModeTooltip(section: mode == .traffic ? appState.workspace.trafficSection : .collections))
    .accessibilityAddTraits(selected ? .isSelected : [])
    .accessibilityIdentifier(identifier)
  }
}

private struct WorkspaceModeButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
  }
}

private struct ModeTooltip: ViewModifier {
  let section: SidebarSection

  func body(content: Content) -> some View {
    let isPage = SidebarSection(section.page) == section
    content.lensTooltip(isPage ? section.page.title : "Traffic", shortcut: isPage ? section.page.shortcut : nil)
  }
}

private struct WorkspaceTopBarHost: ViewModifier {
  let fallbackTitle: String
  @Environment(AppState.self) private var appState
  @State private var context: WorkspaceTopBarContext?

  func body(content: Content) -> some View {
    VStack(spacing: 0) {
      WorkspaceTopBar(
        context: context ?? WorkspaceTopBarContext(title: fallbackTitle),
        onNewRequest: appState.spaceAccess(for: appState.activeSpaceId) == .unavailable
          ? nil
          : { appState.newRequestButtonTapped() },
      )
      Divider()
      content
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .lensToastAnchor()
    }
    .onPreferenceChange(WorkspaceTopBarContextKey.self) { context = $0 }
  }
}

struct ChatWorkspaceBar: View {
  @Environment(AppState.self) private var appState
  let window: NSWindow?
  let toggleSidebar: () -> Void

  var body: some View {
    HStack(spacing: 12) {
      WindowTrafficLights(window: window)
      WorkspaceSidebarToggle()
        .environment(\.workspaceSidebarControl, WorkspaceSidebarControl(isCollapsed: true, toggle: toggleSidebar))
      ChatMark(height: 20)
      Menu {
        SpaceSwitchItems()
      } label: {
        HStack(spacing: AppLayout.Padding.xs) {
          Text(verbatim: appState.activeSpace?.name ?? "Lens")
            .font(.appHeadline)
            .lineLimit(1)
            .cappedWidth(162)
          Image(systemName: "chevron.down")
            .font(.appBadge)
            .foregroundStyle(.secondary)
        }
        .frame(height: 28)
        .contentShape(Rectangle())
      }
      .menuStyle(.button)
      .buttonStyle(.plain)
      .menuIndicator(.hidden)
      .fixedSize(horizontal: true, vertical: false)
      .frame(maxWidth: 220, alignment: .leading)
      .accessibilityIdentifier("chatSpaceMenu")
      WindowDragHandle().frame(maxWidth: .infinity, maxHeight: .infinity)
      HStack(spacing: 6) {
        Circle().fill(statusColor).frame(width: 8, height: 8)
        Text(status).font(.appBody)
      }
      .fixedSize()
      if appState.canEditTheme(for: appState.activeSpaceId) {
        Button {
          toggleSidebar()
          appState.isEditingTheme = true
        } label: {
          Image(systemName: "paintpalette").frame(width: 28, height: 28).contentShape(Rectangle()).hoverHighlight()
        }
        .buttonStyle(.plain)
        .lensTooltip("Edit Theme")
        .accessibilityLabel("Edit Theme")
      }
      Menu {
        Button("Traffic", systemImage: "waveform.path.ecg") { appState.chosenSection = .allTraffic }
        Button("Collections", systemImage: "folder") { appState.switchWorkspace(to: .collections) }
        Button("Rules", systemImage: "square.3.layers.3d") { appState.chosenSection = .rules }
        Button("Sessions", systemImage: "clock") { appState.chosenSection = .sessions }
        Divider()
        Button("Swap panes", systemImage: "arrow.left.arrow.right") { appState.trafficChat.swapPanes() }
      } label: {
        Label("Open panel", systemImage: "plus")
          .font(.appBody.weight(.semibold))
          .padding(.horizontal, 12)
          .frame(height: 28)
          .foregroundStyle(Color.lensBackgroundDefault)
          .background(Color.primary.opacity(0.85), in: RoundedRectangle(cornerRadius: 8))
      }
      .menuStyle(.button)
      .buttonStyle(.plain)
      .menuIndicator(.hidden)
      .fixedSize()
      .accessibilityIdentifier("chatPanelMenu")
    }
    .padding(.horizontal, 16)
    .frame(height: 50)
  }

  private var status: LocalizedStringKey {
    if appState.isStarting {
      return "Starting"
    }
    guard appState.isProxyRunning else { return "Proxy stopped" }
    return appState.trafficMirror.isPaused ? "Paused" : "Capturing"
  }

  private var statusColor: Color {
    guard appState.isProxyRunning else { return .secondary }
    return appState.trafficMirror.isPaused ? .orange : .green
  }
}
