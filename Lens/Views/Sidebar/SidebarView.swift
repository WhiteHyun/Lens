import AlertUI
import AppFeature
import AppKit
import ButtonsUI
import ClientIconUI
import CommandBarFeature
import ComposableArchitecture
import DesignTokens
import DeviceStatusFeature
import LensDatabase
import LensFoundation
import ManageSpacesFeature
import MotionUI
import ProxyEngine
import RulesClient
import RulesFeature
import SessionsFeature
import SettingsFeature
import SettingsUI
import SidebarUI
import SpaceAccessClient
import SpacesFeature
import SwiftUI
import ThemeUI
import TooltipUI
import TrafficFeature
import UpdateNoticeFeature
import WorkspaceChromeUI

enum SidebarSection: Hashable {
  case allTraffic
  case sessions
  case collections
  case rules
  case hostFilter(String)
  case deviceFilter(TrafficClientID, app: TrafficClientApp.ID? = nil, host: String? = nil)

  var hostFilter: String? {
    switch self {
    case let .hostFilter(host): host
    case let .deviceFilter(_, _, host): host
    default: nil
    }
  }

  var deviceFilter: TrafficClientID? {
    if case let .deviceFilter(device, _, _) = self {
      return device
    }
    return nil
  }

  var appFilter: TrafficClientApp.ID? {
    if case let .deviceFilter(_, app, _) = self {
      return app
    }
    return nil
  }

  var trafficPage: TrafficPage? {
    switch self {
    case .allTraffic, .hostFilter, .deviceFilter:
      TrafficPage(host: hostFilter, device: deviceFilter, app: appFilter)
    case .sessions, .collections, .rules:
      nil
    }
  }
}

enum SidebarCaptureGroup: Hashable {
  case device(TrafficClientID)
  case app(TrafficClientID, TrafficClientApp.ID)
  case domains

  var filter: SidebarSection? {
    switch self {
    case let .device(device): .deviceFilter(device)
    case let .app(device, app): .deviceFilter(device, app: app)
    case .domains: nil
    }
  }

  var depth: Int {
    switch self {
    case let .device(device): device.isSimulator ? 1 : 0
    case let .app(device, _): device.isSimulator ? 2 : 1
    case .domains: 0
    }
  }

  func containsDescendant(_ section: SidebarSection) -> Bool {
    switch (self, section) {
    case let (.device(device), .deviceFilter(selected, app, host)):
      device == selected ? app != nil || host != nil : device.includes(selected)
    case let (.app(device, app), .deviceFilter(selected, selectedApp, host)):
      device == selected && app == selectedApp && host != nil
    case (.domains, .hostFilter):
      true
    default:
      false
    }
  }
}

struct WorkspaceNavigation {
  enum Mode { case traffic, collections }

  private(set) var trafficSection: SidebarSection = .allTraffic
  var selection: SidebarSection = .allTraffic {
    didSet {
      if selection != .collections {
        trafficSection = selection
      }
    }
  }

  var mode: Mode {
    selection == .collections ? .collections : .traffic
  }
}

struct SidebarView: View {
  @Binding var selection: SidebarSection
  var importCollection: () -> Void = {
  }

  var onToggleProxy: () -> Void = {
  }

  var window: NSWindow?

  var onNewSpace: () -> Void = {
  }

  var spacePagePosition: Double?
  var pageSnapshots: [UUID: ShellSpacePageSnapshot] = [:]
  var pageSnapshot: ShellSpacePageSnapshot?
  var rendersNavigationOnly = false
  var creationDraft: ShellSpaceCreationDraft?
  var creationReturnOffset = 0.0
  var onCreateSpace: () -> Void = {
  }

  var onCancelSpace: () -> Void = {
  }

  @Environment(AppState.self) private var appState
  @Environment(SidebarCapture.self) private var inheritedCapture: SidebarCapture?
  @State private var ownCapture: SidebarCapture = .init()
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.lensAppColorScheme) private var appColorScheme
  @Environment(ThemeManager.self) private var theme: ThemeManager?

  @State private var showMutedHosts = false
  @State private var showTeamSpaces = false
  private enum Sharing: Identifiable {
    case current
    case empty
    var id: Self {
      self
    }
  }

  private enum AfterSignIn: Equatable {
    case invite
    case share(Sharing)
    case teamSpaces
  }

  @State private var sharing: Sharing?
  @State private var isSigningIn = false
  @State private var hasSignedIn = false
  @State private var afterSignIn: AfterSignIn?
  @State private var teamPage: TeamSpacePanel.Page?
  @State private var createdTeam: UUID?

  @State private var deviceExpansion: [TrafficClientID: Bool] = [:]
  @State private var appExpansion: [SidebarCaptureGroup: Bool] = [:]
  @AppStorage("sidebarDomainsExpanded") private var domainsExpanded = false
  @AppStorage("sidebarCaptureExpanded") private var captureExpanded = true
  @State private var captureContinues = false
  @State private var collectionsContinue = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.openSettings) private var openSettings

  @AppStorage("deviceStatusCardExpanded") private var deviceStatusCardExpanded = false

  private var sidebarAccent: Color {
    ThemeCanvasComposer.uiAccent(
      ThemeCanvasComposer.rgb(ofHex: pageSnapshot?.accentHex ?? theme?.accentHex ?? ThemeManager.defaultAccentHex),
      isDark: colorScheme == .dark,
    )
  }

  var body: some View {
    if rendersNavigationOnly {
      navList
    } else {
      sidebar
    }
  }

  private var capture: SidebarCapture {
    inheritedCapture ?? ownCapture
  }

  private var sidebar: some View {
    VStack(spacing: 0) {
      SidebarHeader(
        window: window,
        position: spacePagePosition,
        showsName: creationDraft == nil,
        openAccount: accountButtonTapped,
      ) {
        spaceContextMenu()
      }
      SidebarAccountNotice(openAccount: accountButtonTapped)

      GeometryReader { geometry in
        let width = max(geometry.size.width, 1)
        ZStack {
          let spaces = appState.spaces
          let active = appState.activeSpaceId
          let position = spacePagePosition ?? Double((spaces.firstIndex { $0.id == active } ?? 0) + 1)
          ForEach(spaces.enumerated(), id: \.element.id) { index, space in
            let distance = Double(index + 1) - position
            if space.id == active || (spacePagePosition != nil && abs(distance) < 1.1) {
              let interactive = spacePagePosition == nil && creationDraft == nil && space.id == active
              spaceContentColumn(for: space, active: space.id == active)
                .frame(width: width)
                .offset(x: creationDraft == nil ? distance * width + creationReturnOffset : -width)
                .allowsHitTesting(interactive)
                .accessibilityHidden(!interactive)
            }
          }
          if let draft = creationDraft {
            ShellSpaceCreationView(
              draft: draft,
              existingNames: appState.spaces.map(\.name),
              onCreate: onCreateSpace,
              onCancel: onCancelSpace,
            )
            .transition(.move(edge: .trailing))
            .id(draft.id)
          }
        }
      }
      .clipped()

      if creationDraft == nil {
        newMenu
      }

      if canShare, let space = appState.activeSpace {
        sharingRow(space: space)
      }
      if appState.teamWorkspace == nil, let pin = appState.teamPin {
        Button {
          showTeamSpaces = true
        } label: {
          Label("\(pin.name) v\(pin.version) · \(pin.enabled.count) on", systemImage: "person.2")
            .font(.appBody).lineLimit(1)
        }
        .buttonStyle(.lensQuiet)
        .lensTooltip("Team rules are running. Personal rules are paused.")
      }
      bottomChrome
    }
    .animation(.bouncy(duration: 0.5, extraBounce: 0.02).unlessReduced(reduceMotion), value: deviceStatusCardExpanded)
    .animation(.lensToggle.unlessReduced(reduceMotion), value: appState.appStore.updateNotice.update != nil)
    .background(alignment: .topLeading) {
      GeometryReader { proxy in
        spaceMenuPresentations(hostSize: spacePresentationHostSize(fallback: proxy.size))
      }
    }
    .modifier(
      TeamInviteHost(
        isSigningIn: afterSignIn != nil,
        signIn: { signIn(then: .invite) },
        willShow: { sharing = nil },
      )
    )
    .onChange(of: appState.teamUserID) { _, _ in sharing = nil; createdTeam = nil }
    .onChange(of: appState.workspace.trafficSection) { _, section in
      if case .hostFilter = section, !domainsExpanded || !captureExpanded {
        withAnimation(.sidebarReflow.unlessReduced(reduceMotion)) {
          domainsExpanded = true
          captureExpanded = true
        }
      }
    }
    .sheet(isPresented: $showTeamSpaces, onDismiss: { teamPage = nil }) {
      if let user = appState.teamUserID, let session = appState.authSessionStore {
        TeamSpacePanel(
          user: user,
          host: appState.activeSpaceId,
          session: session,
          initialPage: teamPage,
          workspace: appState.teamWorkspace,
        )
        .environment(\.colorScheme, appColorScheme ?? colorScheme)
        .buttonsIgnoreActivatingClick()
      }
    }
    .sheet(isPresented: $isSigningIn, onDismiss: signInClosed) {
      SignInSheet(reason: afterSignIn == .invite ? .invite : .share) { hasSignedIn = true }
        .environment(\.colorScheme, appColorScheme ?? colorScheme)
        .environment(\.isEnabled, true)
        .buttonsIgnoreActivatingClick()
    }
    .task { await spaceMenu.send(.task).finish() }
    // SwiftUI: never runs a `.task` on a view that draws nothing.
    .task { await appState.appStore.send(.updateNotice(.task)).finish() }
    .background { SidebarCaptureFollower(capture: ownCapture) }
    .onChange(of: appState.activeSpaceId) { _, id in
      sharing = id == createdTeam && appState.teamWorkspace?.id == id ? .current : nil
      createdTeam = nil
      showMutedHosts = false
    }
  }

  private func accountButtonTapped() {
    appState.appStore.send(.settings(.select(.account)))
    openSettings()
  }

  private func spaceContentColumn(for space: Space, active: Bool) -> some View {
    let snapshot = spacePagePosition == nil ? nil : pageSnapshots[space.id]
    return Group {
      if appState.workspace.mode == .collections {
        CollectionsSidebarScreen(
          importFile: importCollection,
          spaceID: space.id,
          isPaging: spacePagePosition != nil,
          spaceMenu: { spaceContextMenu() },
        )
        .modifier(ListContinues { collectionsContinue = $0 })
      } else if active {
        navList
      } else if let snapshot {
        SidebarView(selection: .constant(selection), pageSnapshot: snapshot, rendersNavigationOnly: true)
          .environment(capture)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .contentShape(Rectangle())
  }

  private var navList: some View {
    VStack(spacing: 0) {
      tiles
      ScrollViewReader { proxy in
        ScrollView {
          ZStack(alignment: .top) {
            emptyArea
            captureList
              .padding(.bottom, SidebarMetrics.groupSpacing)
          }
        }
        .scrollIndicators(.never)
        .coordinateSpace(.named(SidebarHostDrag.viewport))
        .modifier(ListContinues { captureContinues = $0 })
        .overlayPreferenceValue(SidebarSelectionPlaceKey.self) { place in
          selectionPill(proxy, place: place)
            .animation(.lensSnappy.unlessReduced(reduceMotion), value: place)
        }
      }
    }
  }

  private var emptyArea: some View {
    Color.clear
      .containerRelativeFrame(.vertical)
      .contentShape(Rectangle())
      .contextMenu { spaceContextMenu() }
      .accessibilityHidden(true)
  }

  private var tiles: some View {
    HStack(spacing: SidebarMetrics.groupSpacing) {
      AllTrafficTile(label: Self.tileLabel("All Traffic", count: capture.requestCount), selection: $selection)
      tile("Rules", symbol: WorkspacePage.rules.symbol, section: .rules, count: ruleCount)
      tile(
        "Sessions",
        symbol: WorkspacePage.sessions.symbol,
        section: .sessions,
        count: pageSnapshot?.sessionCount ?? appState.appStore.sessions.activeRunCount,
      )
    }
    .tint(sidebarAccent)
    .padding(.horizontal, SidebarMetrics.edgeInset)
    .padding(.vertical, 7)
  }

  private func tile(
    _ title: LocalizedStringResource,
    symbol: String,
    section: SidebarSection,
    count: Int,
  ) -> some View {
    let label = Self.tileLabel(title, count: count)
    return SidebarTile(symbol: symbol, selected: selection == section) { selection = section }
      .lensTooltip(verbatim: label, shortcut: section.page.shortcut)
      .accessibilityLabel(Text(verbatim: label))
      .accessibilityIdentifier("nav-\(Self.navIdentifier(section))")
  }

  private static func tileLabel(_ title: LocalizedStringResource, count: Int) -> String {
    count > 0 ? "\(catalogText(title)) · \(abbreviatedCount(count))" : catalogText(title)
  }

  private var ruleCount: Int {
    let snapshot = appState.appStore.rules.snapshot
    return snapshot.breakpoints.count + snapshot.mapLocal.count + snapshot.rewrite.count
  }

  @ViewBuilder
  private var captureList: some View {
    let showsDevices = capture.roster.hasOtherDevices || capture.roster.hasApps
    let hosts = partitionedHostEntries
    let showsDomains = !hosts.isEmpty || !presentedMutedHosts.isEmpty
    if showsDevices || showsDomains {
      VStack(spacing: 0) {
        captureTitle
        if captureExpanded {
          VStack(spacing: 0) {
            if showsDevices {
              ForEach(deviceEntries, id: \.client.id) { deviceGroup($0.client, title: $0.title) }
            }
            if showsDomains {
              domainsGroup(hosts)
            }
          }
          .padding(.horizontal, SidebarMetrics.edgeInset)
          .modifier(SidebarOrderHold(capture: capture))
          .transition(.opacity)
        }
      }
      .contentShape(Rectangle())
    }
  }

  private var captureTitle: some View {
    SidebarSectionHeader("Capture", identifier: "nav-Capture", expanded: captureExpanded) {
      withAnimation(.sidebarReflow.unlessReduced(reduceMotion)) { captureExpanded.toggle() }
    } accessory: {
      if !captureExpanded, selection.hostFilter != nil || selection.deviceFilter != nil {
        revealButton(identifier: "nav-Capture-reveal") {
          withAnimation(.sidebarReflow.unlessReduced(reduceMotion)) { captureExpanded = true }
        }
      }
    }
  }

  private func deviceGroup(_ client: TrafficClient, title: String) -> some View {
    let expanded = isExpanded(client.id)
    return VStack(spacing: SidebarMetrics.rowSpacing) {
      captureHeader(.device(client.id), title: title, count: client.requestCount, expanded: expanded) {
        rowGlyph(client.symbolName)
      }
      .lensTooltip(verbatim: Self.deviceTooltip(client))
      .contextMenu { SidebarSenderMenu(page: TrafficPage(device: client.id), name: title) }
      if expanded {
        deviceChildren(of: client.id, title: title)
      }
    }
    .sidebarGroup(expanded: expanded)
  }

  private func domainsGroup(_ hosts: [SidebarCapture.Host]) -> some View {
    VStack(spacing: SidebarMetrics.rowSpacing) {
      captureHeader(.domains, title: String(localized: "Domains"), count: hosts.count, expanded: domainsExpanded) {
        rowGlyph("globe")
      }
      .contextMenu {
        if !hostOrder.isByRequestCount {
          Button("Sort by Request Count") { sortByRequestCountButtonTapped() }
        }
        if !presentedMutedHosts.isEmpty {
          SidebarDomainsMenu(showsMutedHosts: $showMutedHosts)
        }
      }
      if domainsExpanded {
        SidebarHostRows(
          hosts: hosts,
          mutedCount: hosts.count { isMuted($0.host) },
          moved: placeHosts,
        ) { index, entry in
          hostRow(
            host: entry.host,
            count: entry.count,
            level: 1,
            moveUp: hostMove(from: index, to: index - 1, in: hosts),
            moveDown: hostMove(from: index, to: index + 1, in: hosts),
          )
        }
      }
    }
    .sidebarGroup(expanded: domainsExpanded)
  }

  private func selectionPill(_ proxy: ScrollViewProxy, place: SidebarSelectionPlace) -> some View {
    ZStack {
      if place != .visible {
        SidebarOverflowPill(place: place, title: selectionTitle) {
          withAnimation(.sidebarReflow.unlessReduced(reduceMotion)) {
            proxy.scrollTo(selection, anchor: .center)
          }
        } mark: {
          selectionMark
        }
        .frame(maxHeight: .infinity, alignment: place == .above ? .top : .bottom)
        .id(place)
        .transition(.opacity)
        .accessibilityIdentifier("nav-selection-reveal")
      }
    }
  }

  private var selectionTitle: String {
    if let host = selection.hostFilter {
      return TrafficTransactionRow.hostLabel(host)
    }
    if let device = selection.deviceFilter, let app = selection.appFilter {
      return TrafficPage(device: device, app: app).title(devices: capture.roster)
    }
    return (deviceEntries + simulatorEntries).first { $0.client.id == selection.deviceFilter }?.title ?? ""
  }

  @ViewBuilder
  private var selectionMark: some View {
    if selection.hostFilter != nil {
      rowGlyph("server.rack")
    } else if
      let device = selection.deviceFilter, let id = selection.appFilter,
      let entry = capture.roster.apps(of: device).first(where: { $0.app.id == id }) {
      TrafficClientAppIcon(app: entry.app, size: Self.appIconSize)
    } else if let entry = (deviceEntries + simulatorEntries).first(where: { $0.client.id == selection.deviceFilter }) {
      rowGlyph(entry.client.symbolName)
    }
  }

  private func revealButton(identifier: String, action: @escaping () -> Void) -> some View {
    SidebarRevealButton(action: action)
      .tint(sidebarAccent)
      .accessibilityLabel("Reveal Current Filter")
      .lensTooltip("Reveal Current Filter")
      .accessibilityIdentifier(identifier)
  }

  static func navIdentifier(_ section: SidebarSection) -> String {
    switch section {
    case .allTraffic: "Traffic"
    case let .hostFilter(host): host
    case let .deviceFilter(device, app, host):
      "device-\(device.rawValue)" + (app.map { "-app-\($0)" } ?? "") + (host.map { "-\($0)" } ?? "")
    case .sessions: "Sessions"
    case .collections: "Collections"
    case .rules: "Rules"
    }
  }

  static func abbreviatedCount(_ count: Int) -> String {
    if count < 1000 {
      return "\(count)"
    }
    let thousands = Double(count) / 1000
    return thousands < 10
      ? String(format: "%.1fK", thousands)
      : "\(Int(thousands.rounded()))K"
  }

  private var newMenu: some View {
    Menu {
      Button { appState.newRequestButtonTapped() } label: {
        Label("New Request", systemImage: "plus.square")
      }
      ForEach(appState.newItemCommands(), id: \.command.id) { item in
        Button(item.command.title, systemImage: item.command.symbol) {
          Task { await item.run() }
        }
      }

      Divider()
      Button { onNewSpace() } label: {
        Label("New Space", systemImage: "square.on.square")
      }
      if canShare {
        Button("New Team Space", systemImage: "person.2.badge.plus") { shareButtonTapped(.empty) }
      }
    } label: {
      SidebarNewRowLabel(continues: appState.workspace.mode == .collections ? collectionsContinue : captureContinues)
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .menuIndicator(.hidden)
    .accessibilityIdentifier("newSpaceMenu")
  }

  private var bottomChrome: some View {
    VStack(spacing: 0) {
      VStack(spacing: AppLayout.Padding.sm) {
        UpdateNoticeView(store: appState.appStore.scope(state: \.updateNotice, action: \.updateNotice))

        GlassEffectContainer {
          DeviceStatusCard(
            store: appState.appStore.scope(state: \.deviceStatus, action: \.deviceStatus),
            forcedState: DeviceStatusCardState.snapshotOverride,
            onToggleProxy: onToggleProxy,
          )
        }
      }
      .padding(.horizontal, SidebarMetrics.edgeInset)
      .padding(.top, SidebarMetrics.edgeInset)

      SpacePageControl(
        store: appState.spaceStore,
        position: spacePagePosition,
        onSwitch: { id in appState.requestSpaceSwitch(to: id) },
        onReorder: { appState.reorderSpaces($0) },
        onSearch: { appState.toggleCommandBar() },
      )
    }
  }

  private var canShare: Bool {
    appState.authSessionStore != nil &&
      (appState.teamWorkspace != nil || appState.spaceAccess(for: appState.activeSpaceId) == .personal)
  }

  private func shareButtonTapped(_ mode: Sharing) {
    if appState.teamUserID == nil {
      signIn(then: .share(mode))
    } else {
      sharing = mode
    }
  }

  private func teamSpacesButtonTapped() {
    if appState.teamWorkspace != nil {
      sharing = .current
    } else if appState.teamUserID == nil {
      signIn(then: .teamSpaces)
    } else {
      showTeamSpaces = true
    }
  }

  private func signIn(then next: AfterSignIn) {
    afterSignIn = next
    hasSignedIn = false
    isSigningIn = true
  }

  private func signInClosed() {
    let next = afterSignIn
    afterSignIn = nil
    guard hasSignedIn, appState.teamUserID != nil else {
      appState.pendingTeamInvite = nil
      return
    }
    switch next {
    case let .share(mode): sharing = mode
    case .teamSpaces: showTeamSpaces = appState.pendingTeamInvite == nil
    case .invite, nil: break
    }
  }

  private func sharingRow(space: Space) -> some View {
    let workspace = appState.teamWorkspace
    let issue = workspace?.hasIssue == true
    let syncing = workspace.map { $0.model.dirty || $0.model.saving } == true
    return Button { shareButtonTapped(.current) } label: {
      HStack(spacing: AppLayout.Padding.sm) {
        Image(systemName: issue ? "exclamationmark.triangle" : workspace == nil ? "person.badge.plus" : "person.2")
        let title = issue ? workspace?.status ?? space.name : space.name
        SidebarTitle(title)
          .lensTooltip(verbatim: title)
        Spacer(minLength: 0)
        if syncing, !issue {
          ProgressView().controlSize(.mini)
        }
        Group {
          if workspace == nil {
            Text("Share with Team")
          } else if issue {
            Text("Review")
          } else if workspace?.model.state?.role == .owner {
            Text("Share")
          } else {
            Text("Team Settings")
          }
        }
        .fixedSize()
      }
      .font(.appBody.weight(.medium))
      .foregroundStyle(SidebarInk.title)
      .padding(.horizontal, AppLayout.Padding.md)
      .frame(height: 36)
      .background(SidebarFill.rest, in: RoundedRectangle(cornerRadius: SidebarMetrics.tileRadius, style: .continuous))
      .contentShape(Rectangle())
      .hoverHighlight(cornerRadius: SidebarMetrics.tileRadius)
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier(workspace == nil ? "team-share" : "team-workspace")
    .padding(.horizontal, SidebarMetrics.edgeInset)
    .popover(item: $sharing, arrowEdge: .trailing) { mode in
      if let user = appState.teamUserID, let session = appState.authSessionStore {
        TeamSpacePopover(
          space: space,
          user: user,
          session: session,
          workspace: mode == .empty ? nil : workspace,
          empty: mode == .empty,
          open: { page in
            sharing = nil
            teamPage = page
            showTeamSpaces = true
          },
          editTheme: {
            sharing = nil
            editThemeButtonTapped(space)
          },
          created: { team in
            sharing = nil
            createdTeam = team.id
            appState.openTeamSpace(team)
          },
        )
        .id(space.id)
        .environment(\.colorScheme, appColorScheme ?? colorScheme)
      }
    }
  }

  @ViewBuilder
  private func spaceContextMenu() -> some View {
    if let space = appState.activeSpace {
      let role = rolePresentation(for: space)

      if role.canEditIdentity, !appState.isTeamSpace(space.id) {
        Button {
          renameSpaceButtonTapped(space)
        } label: {
          Label("Rename Space…", systemImage: "pencil")
        }
      }
      if canEditTheme(space) {
        Button {
          editThemeButtonTapped(space)
        } label: {
          Label("Edit Theme Color…", systemImage: "paintpalette")
        }

        Divider()
      }

      Button {
        manageSpacesButtonTapped()
      } label: {
        Label("Manage Spaces…", systemImage: "square.grid.2x2")
      }

      sharingMenuItems(for: space, role: role)

      if !space.isDefault, !appState.isTeamSpace(space.id), role.canDelete {
        Divider()
        Button(role: .destructive) { spaceMenu.send(.deleteButtonTapped(space)) } label: {
          Label("Delete Space…", systemImage: "trash")
        }
      }
    }
  }

  @ViewBuilder
  private func sharingMenuItems(for space: Space, role: SpaceRolePresentation) -> some View {
    let offersTeams = appState.authSessionStore != nil
    let isPersonal = appState.spaceAccess(for: space.id) == .personal
    let isTeam = appState.isTeamSpace(space.id)
    let iCloudAction = space.isDefault || isTeam ? nil : role.sharingAction

    if (offersTeams && isPersonal) || iCloudAction != nil {
      Divider()
    }
    if offersTeams, isPersonal {
      Button {
        shareButtonTapped(.current)
      } label: {
        Label("Share with Team…", systemImage: "person.badge.plus")
      }
    }
    if let action = iCloudAction, let label = role.sharingActionLabel, let symbol = role.sharingActionSymbol {
      Button {
        spaceMenu.send(.sharingActionButtonTapped(spaceId: space.id, action: action))
      } label: {
        Label(label, systemImage: symbol)
      }
      .disabled(spaceMenu.isSharingWorking)
    }
    if offersTeams, isPersonal || isTeam {
      Divider()
      Button {
        teamSpacesButtonTapped()
      } label: {
        Label("Team Spaces…", systemImage: "person.2")
      }
    }
  }

  private var spaceMenu: StoreOf<SpaceEditing> {
    appState.appStore.scope(state: \.spaceMenu, action: \.spaceMenu)
  }

  private func rolePresentation(for space: Space) -> SpaceRolePresentation {
    spaceMenu.state.role(for: space.id)
  }

  private func renameSpaceButtonTapped(_ space: Space) {
    spaceMenu.send(.renameButtonTapped(space))
  }

  private func canEditTheme(_ space: Space) -> Bool {
    if appState.isTeamSpace(space.id) {
      return appState.canEditTheme(for: space.id)
    }
    return rolePresentation(for: space).canEditIdentity
  }

  private func editThemeButtonTapped(_ space: Space) {
    guard
      space.id == appState.activeSpaceId,
      canEditTheme(space)
    else { return }
    withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
      appState.isManagingSpaces = false
      appState.isEditingTheme = true
    }
  }

  private func manageSpacesButtonTapped() {
    withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
      appState.isEditingTheme = false
      appState.isManagingSpaces = true
    }
  }

  private func spaceMenuPresentations(hostSize: CGSize) -> some View {
    @Bindable var spaceMenu = spaceMenu
    let renamingSpace = appState.spaces.first { $0.id == spaceMenu.renamingSpaceId }
    return Color.clear
      .frame(width: hostSize.width, height: hostSize.height)
      .lensInputAlert(
        isPresented: $spaceMenu.renamingSpaceId.isPresented,
        title: { "Rename Space" },
        message: { "Enter a new name for \"\(renamingSpace?.name ?? String(localized: "Space"))\"." },
        text: $spaceMenu.nameDraft,
        placeholder: "Space name",
        primaryTitle: "Rename",
        onPrimary: { renameAlertPrimaryButtonTapped() },
        onCancel: { spaceMenu.send(.renameCancelled) },
      )
      .deleteSpaceAlert(spaceMenu)
  }

  private func renameAlertPrimaryButtonTapped() {
    guard let space = appState.spaces.first(where: { $0.id == spaceMenu.renamingSpaceId }) else { return }
    spaceMenu.send(.renameCommitted(space))
  }

  private func spacePresentationHostSize(fallback: CGSize) -> CGSize {
    guard
      let size = window?.contentView?.bounds.size,
      size.width > 0,
      size.height > 0
    else { return fallback }
    return size
  }

  private var partitionedHostEntries: [SidebarCapture.Host] {
    let entries = hostOrder.arranged(capture.hosts)
    return entries.filter { !isMuted($0.host) } + entries.filter { isMuted($0.host) }
  }

  private func isMuted(_ host: String) -> Bool {
    presentedMutedHosts.contains(MutedHostRecord.normalizedHost(host))
  }

  private var hostOrder: SidebarHostOrder {
    pageSnapshot?.hostOrder ?? appState.hostOrders[appState.activeSpaceId]
  }

  private func placeHosts(_ hosts: [String]) {
    var order = hostOrder
    order.place(hosts.filter { !isMuted($0) }, in: order.arranged(capture.hosts).map(\.host))
    order.place(hosts.filter(isMuted), in: order.hosts)
    appState.hostOrders[appState.activeSpaceId] = order
  }

  private func hostMove(from index: Int, to next: Int, in hosts: [SidebarCapture.Host]) -> (() -> Void)? {
    guard
      hosts.indices.contains(index), hosts.indices.contains(next),
      isMuted(hosts[index].host) == isMuted(hosts[next].host)
    else { return nil }
    return {
      var order = hosts.map(\.host)
      order.swapAt(index, next)
      withAnimation(.sidebarReflow.unlessReduced(reduceMotion)) { placeHosts(order) }
    }
  }

  private func sortByRequestCountButtonTapped() {
    withAnimation(.sidebarReflow.unlessReduced(reduceMotion)) {
      appState.hostOrders[appState.activeSpaceId] = .init()
    }
  }

  private var presentedMutedHosts: Set<String> {
    pageSnapshot?.mutedHosts ?? appState.mutedHosts
  }

  private var mutedHostsManager: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.md) {
      Text("Muted Hosts")
        .font(.headline)
      Text("Hidden from Traffic in this Space. Requests are still captured.")
        .font(.appBody)
        .foregroundStyle(.secondary)
      ScrollView {
        VStack(spacing: AppLayout.Padding.sm) {
          ForEach(appState.mutedHosts.sorted(), id: \.self) { host in
            HStack {
              Text(host)
                .font(.appMonoSmall)
                .lineLimit(1)
                .truncationMode(.middle)
                .lensTooltip(verbatim: host)
              Spacer()
              Button("Unmute") { unmuteButtonTapped(host) }
                .buttonStyle(.lensQuiet)
                .accessibilityLabel("Unmute \(host)")
            }
          }
        }
      }
      .frame(maxHeight: 240)
      Button("Unmute All") {
        appState.clearMutedHosts()
        showMutedHosts = false
      }
      .buttonStyle(.lensQuiet)
    }
    .padding(AppLayout.Padding.lg)
    .frame(width: 340)
    .environment(\.colorScheme, appColorScheme ?? colorScheme)
  }

  private func unmuteButtonTapped(_ host: String) {
    appState.toggleMute(host: host)
    if appState.mutedHosts.isEmpty {
      showMutedHosts = false
    }
  }

  @ViewBuilder
  private func hostRow(
    host: String,
    count: Int,
    device: TrafficClientID? = nil,
    app: TrafficClientApp.ID? = nil,
    sender: String? = nil,
    level: Int,
    moveUp: (() -> Void)? = nil,
    moveDown: (() -> Void)? = nil,
  ) -> some View {
    let isMuted = isMuted(host)
    let section = device.map { SidebarSection.deviceFilter($0, app: app, host: host) } ?? .hostFilter(host)
    let selected = selection == section
    Button {
      selection = section
    } label: {
      HStack(spacing: AppLayout.Padding.xs) {
        captureLabel(TrafficTransactionRow.hostLabel(host), ink: selected ? SidebarInk.selected : SidebarInk.row) {
          rowGlyph(isMuted ? "speaker.slash" : "server.rack")
        }
        Spacer(minLength: 0)
        captureCount("\(count)")
      }
      .opacity(isMuted ? 0.5 : 1.0)
      .sidebarRowContent()
    }
    .buttonStyle(PressButtonStyle(.sidebarRow))
    .sidebarRow(depth: level, selected: selected)
    .sidebarSelection(selected)
    .id(section)
    .accessibilityAddTraits(selected ? .isSelected : [])
    .accessibilityIdentifier("nav-\(Self.navIdentifier(section))")
    .lensTooltip(verbatim: isMuted ? String(localized: "\(host)\nMuted — right-click to unmute") : host)
    .contextMenu {
      SidebarHostMenu(
        host: host,
        page: TrafficPage(host: host, device: device, app: app),
        sender: sender,
        isMuted: isMuted,
        moveUp: moveUp,
        moveDown: moveDown,
      )
    }
  }

  private func captureHeader(
    _ group: SidebarCaptureGroup,
    title: String,
    count: Int,
    expanded: Bool,
    @ViewBuilder mark: () -> some View,
  ) -> some View {
    let selected = group.filter == selection
    let identifier = "nav-" + (group.filter.map(Self.navIdentifier) ?? "Domains")
    let countLabel = Self.abbreviatedCount(count)
    return Button {
      if let filter = group.filter {
        selection = filter
      } else {
        setExpanded(!expanded, for: group)
      }
    } label: {
      Color.clear
        .frame(height: SidebarMetrics.rowHeight)
        .sidebarRowContent()
    }
    .buttonStyle(PressButtonStyle(.sidebarRow, actsOnPress: group.filter != nil))
    .accessibilityLabel(Text(verbatim: "\(title), \(countLabel)"))
    .accessibilityAddTraits(selected ? .isSelected : [])
    .accessibilityHint(group == .domains ? (expanded ? Text("Hide hosts") : Text("Show hosts")) : Text(""))
    .accessibilityIdentifier(identifier)
    .overlay {
      HStack(spacing: 0) {
        captureLabel(title, ink: selected ? SidebarInk.selected : SidebarInk.title, mark: mark)
          .fontWeight(group.depth == 0 ? .semibold : .medium)
          .allowsHitTesting(false)
          .accessibilityHidden(true)

        if group == .domains {
          SidebarDisclosure(expanded: expanded)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        } else {
          Button { setExpanded(!expanded, for: group) } label: {
            SidebarDisclosure(expanded: expanded)
          }
          .buttonStyle(.plain)
          .accessibilityLabel(expanded ? "Collapse \(title)" : "Expand \(title)")
          .accessibilityIdentifier("\(identifier)-disclosure")
        }

        Spacer(minLength: 0)
        if !expanded, group.containsDescendant(selection) {
          revealButton(identifier: "\(identifier)-reveal") { setExpanded(true, for: group, reveal: true) }
        }
        if group == .domains, !presentedMutedHosts.isEmpty {
          mutedHostsButton
            .padding(.trailing, AppLayout.Padding.xs)
        }
        captureCount(countLabel)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
      .padding(SidebarMetrics.rowInsets)
    }
    .sidebarRow(depth: group.depth, selected: selected, alone: group.depth == 0 && !expanded)
    .sidebarSelection(selected)
    .id(group.filter)
  }

  private func setExpanded(_ expanded: Bool, for group: SidebarCaptureGroup, reveal: Bool = false) {
    withAnimation(.sidebarReflow.unlessReduced(reduceMotion)) {
      switch group {
      case let .device(device):
        deviceExpansion[device] = expanded
        if reveal {
          openSelectionPath(under: device)
        }

      case .app:
        appExpansion[group] = expanded

      case .domains:
        domainsExpanded = expanded
      }
    }
  }

  private func openSelectionPath(under device: TrafficClientID) {
    guard let selected = selection.deviceFilter else { return }
    let app = selection.appFilter
    if selected != device, app != nil || selection.hostFilter != nil {
      deviceExpansion[selected] = true
    }
    if let app, selection.hostFilter != nil {
      appExpansion[.app(selected, app)] = true
    }
  }

  private var mutedHostsButton: some View {
    Button { showMutedHosts = true } label: {
      Label("\(presentedMutedHosts.count)", systemImage: "speaker.slash")
        .font(.system(size: 10))
        .foregroundStyle(SidebarInk.quiet)
        .padding(.horizontal, AppLayout.Padding.xs)
        .frame(height: 28)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .lensTooltip("Manage muted hosts in this Space")
    .accessibilityLabel("Muted hosts, \(presentedMutedHosts.count)")
    .popover(isPresented: $showMutedHosts) {
      mutedHostsManager
    }
  }

  private func captureLabel(_ title: String, ink: Color, @ViewBuilder mark: () -> some View) -> some View {
    HStack(spacing: AppLayout.Padding.sm) {
      mark()
        .frame(width: SidebarMetrics.markWidth, height: SidebarMetrics.markWidth)
      SidebarTitle(title)
        .font(.system(size: 13))
        .foregroundStyle(ink)
    }
  }

  private func captureCount(_ count: String) -> some View {
    Text(verbatim: count)
      .font(.appCaption)
      .foregroundStyle(SidebarInk.quiet)
      .monospacedDigit()
      .fixedSize()
  }

  private func rowGlyph(_ symbol: String) -> some View {
    Image(systemName: symbol)
      .font(.system(size: Self.glyphSize))
      .foregroundStyle(SidebarInk.row)
  }

  private static let glyphSize: CGFloat = 12
  private static let appIconSize: CGFloat = 16

  private var deviceEntries: [(client: TrafficClient, title: String)] {
    entries(for: capture.devices)
  }

  private var simulatorEntries: [(client: TrafficClient, title: String)] {
    entries(for: capture.simulators)
  }

  private func entries(for clients: [TrafficClient]) -> [(client: TrafficClient, title: String)] {
    Array(zip(clients, TrafficClient.titles(of: clients)).map { ($0, $1) })
  }

  private func isExpanded(_ device: TrafficClientID) -> Bool {
    deviceExpansion[device]
      ?? (device.address != nil || (device == .thisMac && capture.roster.hasApps))
  }

  @ViewBuilder
  private func deviceChildren(of device: TrafficClientID, title: String) -> some View {
    if device == .thisMac {
      ForEach(simulatorEntries, id: \.client.id) { simulatorRows($0.client, title: $0.title) }
    }
    if device == .thisMac, capture.roster.hasApps {
      appRows(of: device)
    } else {
      ForEach(capture.hosts(of: device), id: \.host) { host in
        hostRow(host: host.host, count: host.count, device: device, sender: title, level: 1)
      }
    }
  }

  @ViewBuilder
  private func simulatorRows(_ client: TrafficClient, title: String) -> some View {
    let expanded = isExpanded(client.id)
    captureHeader(.device(client.id), title: title, count: client.requestCount, expanded: expanded) {
      rowGlyph(client.symbolName)
    }
    .lensTooltip(verbatim: Self.deviceTooltip(client))
    .contextMenu { SidebarSenderMenu(page: TrafficPage(device: client.id), name: title) }
    if expanded {
      appRows(of: client.id)
    }
  }

  private func appRows(of device: TrafficClientID) -> some View {
    ForEach(capture.apps(of: device), id: \.app.id) { entry in
      let group = SidebarCaptureGroup.app(device, entry.app.id)
      let expanded = appExpansion[group] == true
      let page = TrafficPage(device: device, app: entry.app.id)
      let title = page.title(devices: capture.roster)
      captureHeader(group, title: entry.app.name, count: entry.count, expanded: expanded) {
        TrafficClientAppIcon(app: entry.app, size: Self.appIconSize)
      }
      .lensTooltip(verbatim: entry.app.path)
      .contextMenu { SidebarSenderMenu(page: page, name: title) }
      if expanded {
        ForEach(capture.hosts(of: device, app: entry.app.id), id: \.host) { host in
          hostRow(
            host: host.host,
            count: host.count,
            device: device,
            app: entry.app.id,
            sender: title,
            level: group.depth + 1,
          )
        }
      }
    }
  }

  private static func deviceTooltip(_ client: TrafficClient) -> String {
    switch client.id {
    case .thisMac: String(localized: "Apps, simulators and emulators on this Mac")
    case .lens: String(localized: "Requests Lens sent: the Request window, Repeat and MCP")
    case .unknown: String(localized: "Requests captured without a client address")
    case .simulator, .device: client.localizedDescription()
    }
  }
}

private struct SidebarOrderHold: ViewModifier {
  let capture: SidebarCapture
  @State private var isUnderPointer = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func body(content: Content) -> some View {
    content
      .onHover { pointerCrossedEdge(isInside: $0) }
      .onDisappear { pointerCrossedEdge(isInside: false) }
  }

  private func pointerCrossedEdge(isInside: Bool) {
    guard isInside != isUnderPointer else { return }
    isUnderPointer = isInside
    if isInside {
      capture.holdOrder()
    } else {
      withAnimation(.sidebarReflow.unlessReduced(reduceMotion)) { capture.releaseOrder() }
    }
  }
}

private struct ListContinues: ViewModifier {
  let changed: (Bool) -> Void

  func body(content: Content) -> some View {
    content.onScrollGeometryChange(for: Bool.self) { geometry in
      let end = geometry.contentSize.height - 1
      return geometry.visibleRect.height < end && geometry.visibleRect.maxY < end
    } action: { _, continues in
      changed(continues)
    }
  }
}
