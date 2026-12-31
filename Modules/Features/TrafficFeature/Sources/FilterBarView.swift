import BreakpointQueueFeature
import ButtonsUI
import ComposableArchitecture
import DesignTokens
import LensFoundation
import MotionUI
import ProxyControlClient
import ProxyEngine
import Sharing
import SwiftUI
import ThemeUI
import TooltipUI
import WorkspaceChromeUI

struct FilterBarView: View {
  @Binding var filter: TrafficFilter
  @Bindable var store: StoreOf<TrafficFeature>
  var contentSearch: TrafficContentSearch?
  var uncheckedCount = 0
  let isRecording: Bool
  var onStartProxy: (() -> Void)?
  var duplicateCount = 0
  var nPlusOneCount = 0
  var clearTitle = ""
  var onClearTraffic: () -> Void = {
  }

  @Environment(TrafficStore.self) private var trafficStore
  @Environment(BreakpointEngine.self) private var breakpointEngine
  @Environment(\.coreClient) private var core
  @SharedReader(.proxyStatus) private var proxyStatus
  @Environment(ThemeManager.self) private var theme: ThemeManager?
  @Environment(\.lensThemePalette) private var palette
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(TrafficTools.self) private var trafficTools: TrafficTools?
  @State private var showsFilterEditor = false

  private var accent: Color {
    theme?.palette.fillAccent ?? palette.fillAccent
  }

  var body: some View {
    VStack(spacing: 0) {
      PageToolbarLayout(spacing: AppLayout.Padding.sm, rowSpacing: AppLayout.Padding.xs) {
        searchAndCounts
        filters
        tools
      }
      .padding(.horizontal, AppLayout.Padding.sm)
      .padding(.vertical, AppLayout.Padding.xs)

      Divider()

      if store.queue.isPresented {
        breakpointQueueHeader
      } else if advancedFilterCount > 0 {
        appliedFilters
          .padding(.top, AppLayout.Padding.sm)
      }
    }
    .sheet(isPresented: $showsFilterEditor) {
      FilterEditorSheet(filter: $filter)
        .buttonsIgnoreActivatingClick()
    }
  }

  private var searchAndCounts: some View {
    HStack(spacing: AppLayout.Padding.sm) {
      captureControls
      searchField
        .frame(minWidth: 120, idealWidth: 180, maxWidth: .infinity)
      breakpointQueueButton
      duplicatesButton
      nPlusOneButton
    }
  }

  private var filters: some View {
    HStack(spacing: 0) {
      if !store.queue.isPresented {
        TrafficScopeChips(filter: $filter)
        Spacer(minLength: AppLayout.Padding.sm)
        filtersButton
      }
    }
  }

  private var tools: some View {
    HStack(spacing: AppLayout.Padding.sm) {
      if let trafficTools, !store.queue.isPresented {
        TrafficToolsMenu(tools: trafficTools)
      }
      saveCaptureButton
    }
  }

  @ViewBuilder
  private var breakpointQueueButton: some View {
    let count = breakpointEngine.activeInterceptions.count
    if count > 0 {
      Button {
        let ids = breakpointEngine.activeInterceptions
          .sorted { $0.createdAt < $1.createdAt }
          .map(\.id)
        store.send(.queue(.openRequested(orderedIds: ids)), animation: .lensToggle.unlessReduced(reduceMotion))
      } label: {
        HStack(spacing: AppLayout.Padding.xs) {
          Image(systemName: "hand.raised.fill")
            .foregroundStyle(.orange)
          Text("\(count) waiting")
            .foregroundStyle(.primary)
            .monospacedDigit()
          Image(systemName: "chevron.right")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(.tertiary)
        }
        .font(.appCaption.weight(.medium))
        .padding(.horizontal, AppLayout.Padding.xs)
        .frame(height: 32)
        .contentShape(Rectangle())
        .hoverHighlight()
      }
      .buttonStyle(.plain)
      .lensTooltip("Open Breakpoint Queue")
      .accessibilityLabel("Open breakpoint queue, \(count) requests waiting")
      .accessibilityIdentifier("breakpointQueueButton")
    }
  }

  @ViewBuilder
  private var nPlusOneButton: some View {
    let count = nPlusOneCount
    let isOn = filter.showsOnlyNPlusOne
    if count > 0 || isOn, !store.queue.isPresented {
      Button {
        filter.setShowsOnlyNPlusOne(!isOn)
      } label: {
        HStack(spacing: AppLayout.Padding.xs) {
          Image(systemName: "square.stack.3d.down.right")
            .foregroundStyle(isOn ? accent : Color.secondary)
          Text("N+1 \(count)")
            .foregroundStyle(isOn ? accent : Color.primary)
            .monospacedDigit()
        }
        .font(.appCaption.weight(.medium))
        .padding(.horizontal, AppLayout.Padding.xs)
        .frame(height: 32)
        .contentShape(Rectangle())
        .hoverHighlight()
      }
      .buttonStyle(.plain)
      .lensTooltip(isOn ? "Show All Traffic" : "Show Only N+1 Calls")
      .accessibilityLabel("N+1 calls, \(count)")
      .accessibilityIdentifier("nPlusOneButton")
    }
  }

  private var showsOnlyDuplicates: Bool {
    filter.showsOnlyDuplicates
  }

  @ViewBuilder
  private var duplicatesButton: some View {
    let count = duplicateCount
    if count > 0 || showsOnlyDuplicates, !store.queue.isPresented {
      Button {
        filter.setShowsOnlyDuplicates(!showsOnlyDuplicates)
      } label: {
        HStack(spacing: AppLayout.Padding.xs) {
          Image(systemName: "square.on.square")
            .foregroundStyle(showsOnlyDuplicates ? accent : Color.secondary)
          Text("Duplicates \(count)")
            .foregroundStyle(showsOnlyDuplicates ? accent : Color.primary)
            .monospacedDigit()
        }
        .font(.appCaption.weight(.medium))
        .padding(.horizontal, AppLayout.Padding.xs)
        .frame(height: 32)
        .contentShape(Rectangle())
        .hoverHighlight()
      }
      .buttonStyle(.plain)
      .lensTooltip(showsOnlyDuplicates ? "Show All Traffic" : "Show Only Duplicate Calls")
      .accessibilityLabel("Duplicate calls, \(count)")
      .accessibilityIdentifier("duplicatesButton")
    }
  }

  private var breakpointQueueHeader: some View {
    HStack(spacing: AppLayout.Padding.sm) {
      Button {
        store.send(.queue(.dismissed), animation: .lensToggle.unlessReduced(reduceMotion))
      } label: {
        Label("All Traffic", systemImage: "chevron.left")
          .font(.appCaption.weight(.medium))
          .foregroundStyle(accent)
          .padding(.horizontal, AppLayout.Padding.xs)
          .frame(height: 24)
          .contentShape(Rectangle())
          .hoverHighlight()
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("closeBreakpointQueue")

      Text("Breakpoint Queue · \(breakpointEngine.activeInterceptions.count) waiting")
        .font(.appCaption.weight(.semibold))
        .foregroundStyle(.primary)
        .monospacedDigit()
        .lineLimit(1)

      Spacer(minLength: AppLayout.Padding.sm)

      breakpointsSwitch

      Text("Esc")
        .font(.appBadge)
        .foregroundStyle(.tertiary)
    }
    .padding(.horizontal, AppLayout.Padding.sm)
    .padding(.vertical, AppLayout.Padding.xs)
    .transition(.opacity)
  }

  private var breakpointsSwitch: some View {
    Button { breakpointsSwitchTapped() } label: {
      Text(breakpointEngine.isArmed ? "Turn Off Breakpoints" : "Turn On Breakpoints")
        .font(.appCaption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, AppLayout.Padding.xs)
        .frame(height: 24)
        .contentShape(Rectangle())
        .hoverHighlight()
    }
    .buttonStyle(.plain)
    .allowsWindowActivationEvents(false)
    .accessibilityIdentifier("breakpointsSwitch")
  }

  private func breakpointsSwitchTapped() {
    SecondClickGuard.shared.start()
    core.setBreakpointsArmed(!breakpointEngine.isArmed)
  }

  private var filtersButton: some View {
    Button {
      showsFilterEditor = true
    } label: {
      HStack(spacing: AppLayout.Padding.xs) {
        Image(systemName: "line.3.horizontal.decrease")
        Text("Filters")
        if advancedFilterCount > 0 {
          Text("\(advancedFilterCount)")
            .monospacedDigit()
        }
      }
      .font(.appCaption.weight(.medium))
      .foregroundStyle(advancedFilterCount > 0 ? accent : .secondary)
      .padding(.horizontal, AppLayout.Padding.sm)
      .frame(height: 26)
      .contentShape(Rectangle())
      .hoverHighlight()
    }
    .buttonStyle(.plain)
    .lensTooltip("Advanced filters")
    .accessibilityLabel("Advanced filters, \(advancedFilterCount) active")
    .accessibilityIdentifier("advancedFiltersButton")
  }

  private var advancedFilterCount: Int {
    filter.rules.count + (filter.contentTypeFilter == nil ? 0 : 1) + (filter.showOnlyBreakpointed ? 1 : 0)
  }

  private var appliedFilters: some View {
    HStack(spacing: AppLayout.Padding.sm) {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: AppLayout.Padding.xs) {
          if let contentType = filter.contentTypeFilter {
            FilterChip(
              title: String(localized: "Response: \(contentType.label)"),
              icon: "doc.text",
              identifier: "advancedContentTypeChip",
              removeIdentifier: "removeContentTypeFilter",
              onEdit: { showsFilterEditor = true },
              onRemove: { filter.contentTypeFilter = nil },
            )
          }
          if filter.showOnlyBreakpointed {
            FilterChip(
              title: String(localized: "Breakpoint hits"),
              icon: "hand.raised",
              identifier: "advancedBreakpointChip",
              removeIdentifier: "removeBreakpointFilter",
              onEdit: { showsFilterEditor = true },
              onRemove: { filter.showOnlyBreakpointed = false },
            )
          }
          ForEach(Array(filter.rules.enumerated()), id: \.element.id) { index, rule in
            if index > 0 {
              Text(filter.rules[index - 1].combinator.rawValue)
                .font(.appBadge)
                .foregroundStyle(.secondary)
            }
            FilterChip(
              title: rule.label,
              icon: rule.property.icon,
              identifier: "advancedFilterChip-\(rule.id)",
              removeIdentifier: "removeAdvancedFilter-\(rule.id)",
              onEdit: { showsFilterEditor = true },
              onRemove: { filter.removeRule(id: rule.id) },
            )
          }
        }
      }
      if let contentSearch {
        TrafficSearchStatusLabel(search: contentSearch, uncheckedCount: uncheckedCount)
      }
      Button("Clear advanced") {
        filter.rules.removeAll()
        filter.contentTypeFilter = nil
        filter.showOnlyBreakpointed = false
      }
      .buttonStyle(.plain)
      .font(.appCaption)
      .foregroundStyle(.secondary)
      .padding(AppLayout.Padding.xs)
      .hoverHighlight()
      .lensTooltip("Clear advanced conditions; keep the search and the scope")
      .accessibilityIdentifier("clearAdvancedFilters")
    }
    .padding(.horizontal, AppLayout.Padding.sm)
    .padding(.bottom, AppLayout.Padding.sm)
  }

  private var captureControls: some View {
    HStack(spacing: 0) {
      captureToggleButton
      recordToggleButton

      clearButton
    }
    .font(.system(size: AppLayout.IconSize.sm))
  }

  private var recordToggleButton: some View {
    Button {
      store.send(.recordButtonTapped(isRecording: isRecording))
    } label: {
      Image(systemName: isRecording ? "stop.circle.fill" : "record.circle")
        .foregroundStyle(isRecording ? Color.red : Color.secondary)
        .contentTransition(.symbolEffect(.replace))
        .frame(width: 32, height: 32)
        .contentShape(Rectangle())
        .hoverHighlight()
    }
    .buttonStyle(.plain)
    .lensTooltip(isRecording ? "Stop Recording" : "Start Recording…", shortcut: "⇧⌘R")
    .accessibilityIdentifier("recordToggle")
    .allowsWindowActivationEvents(false)
  }

  private var isCapturing: Bool {
    proxyStatus == .running && !trafficStore.isPaused
  }

  private var captureToggleButton: some View {
    Button {
      guard proxyStatus != .starting else { return }
      if isCapturing {
        withAnimation(Self.captureAnimation.unlessReduced(reduceMotion)) { core.setCapturePaused(true) }
      } else if proxyStatus == .running {
        withAnimation(Self.captureAnimation.unlessReduced(reduceMotion)) { core.setCapturePaused(false) }
      } else {
        onStartProxy?()
      }
    } label: {
      Image(systemName: captureIconName)
        .foregroundStyle(.secondary)
        .contentTransition(.symbolEffect(.replace))
        .symbolEffect(
          .variableColor.iterative.reversing.dimInactiveLayers,
          options: .repeat(.continuous),
          isActive: proxyStatus == .starting,
        )
        .frame(width: 32, height: 32)
        .contentShape(Rectangle())
        .hoverHighlight()
    }
    .buttonStyle(.plain)
    .lensTooltip(verbatim: captureToggleHelp, shortcut: proxyStatus == .running ? "⌥⌘P" : nil)
    .accessibilityIdentifier("pauseCapture")
    .allowsWindowActivationEvents(false)
  }

  private var captureIconName: String {
    if proxyStatus == .starting {
      return "ellipsis"
    }
    return isCapturing ? "pause.fill" : "play.fill"
  }

  private var captureToggleHelp: String {
    if proxyStatus == .starting {
      return String(localized: "Starting…")
    }
    if isCapturing {
      return String(localized: "Pause Capture")
    }
    if proxyStatus == .running {
      return String(localized: "Resume Capture")
    }
    return String(localized: "Start Proxy")
  }

  private static let captureAnimation: Animation = .bouncy(duration: 0.5, extraBounce: 0.02)

  private var clearButton: some View {
    Button(action: clearButtonTapped) {
      Image(systemName: "trash")
        .foregroundStyle(.secondary)
        .frame(width: 32, height: 32)
        .contentShape(Rectangle())
        .hoverHighlight()
    }
    .buttonStyle(.plain)
    .lensTooltip(verbatim: clearTitle, shortcut: "⌘K")
    .accessibilityLabel(clearTitle)
    .accessibilityIdentifier("clearAll")
    .allowsWindowActivationEvents(false)
  }

  private func clearButtonTapped() {
    SecondClickGuard.shared.start()
    onClearTraffic()
  }

  private var saveCaptureButton: some View {
    Button {
      store.send(.saveCaptureButtonTapped)
    } label: {
      Image(systemName: "square.and.arrow.down")
        .font(.system(size: AppLayout.IconSize.sm))
        .foregroundStyle(.secondary)
        .frame(width: 32, height: 32)
        .contentShape(Rectangle())
        .hoverHighlight()
    }
    .buttonStyle(.plain)
    .lensTooltip("Save Current Capture", shortcut: "⇧⌘S")
    .disabled(trafficStore.isEmpty)
    .accessibilityIdentifier("saveCapture")
  }

  private var searchField: some View {
    HStack(spacing: AppLayout.Padding.xs) {
      if store.queue.isPresented {
        Image(systemName: "magnifyingglass")
          .foregroundStyle(.secondary)
          .font(.system(size: AppLayout.IconSize.sm))
      } else {
        searchTargetMenu
      }

      TextField(searchPlaceholder, text: searchTextBinding)
        .font(.appBody)
        .textFieldStyle(.plain)
        .pageSearch(.allTraffic, text: searchTextBinding)
        .accessibilityIdentifier("searchField")

      if let contentSearch, advancedFilterCount == 0, !store.queue.isPresented, filter.searchRule != nil {
        TrafficSearchStatusLabel(search: contentSearch, uncheckedCount: uncheckedCount, showsText: false)
      }

      if !searchTextBinding.wrappedValue.isEmpty {
        Button { searchTextBinding.wrappedValue = "" } label: {
          Image(systemName: "xmark.circle.fill")
            .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .lensTooltip("Clear search")
        .accessibilityLabel("Clear search")
        .accessibilityIdentifier("clearSearch")
      }
    }
    .padding(.horizontal, AppLayout.Padding.sm)
    .frame(height: 28)
    .background(
      Color("AppSurfaceSecondary", bundle: .main),
      in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.lg, style: .continuous),
    )
  }

  private var searchTargetMenu: some View {
    Menu {
      Picker("Search In", selection: $filter.searchTarget) {
        ForEach(TrafficSearchTarget.allCases, id: \.self) { target in
          Text(target.title).tag(target)
        }
      }
      .pickerStyle(.inline)
    } label: {
      HStack(spacing: 1) {
        Image(systemName: "magnifyingglass")
          .font(.system(size: AppLayout.IconSize.sm))
        Image(systemName: "chevron.down")
          .font(.system(size: 7, weight: .bold))
      }
      .foregroundStyle(.secondary)
      .contentShape(Rectangle())
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .menuIndicator(.hidden)
    .fixedSize()
    .lensTooltip("Choose where to search")
    .accessibilityLabel("Search In")
    .accessibilityValue(filter.searchTarget.title)
    .accessibilityIdentifier("searchTargetMenu")
  }

  private var searchPlaceholder: String {
    store.queue.isPresented
      ? String(localized: "Search waiting requests")
      : filter.searchTarget.placeholder
  }

  private var searchTextBinding: Binding<String> {
    if store.queue.isPresented {
      return $store.queue.searchText
    }
    return $filter.searchText
  }
}

enum TrafficSearchStatus: Equatable {
  case stopped
  case searching(TrafficContentSearch.Progress)
  case unchecked(Int)

  init?(isStopped: Bool, progress: TrafficContentSearch.Progress?, uncheckedCount: Int) {
    if isStopped {
      self = .stopped
    } else if let progress {
      self = .searching(progress)
    } else if uncheckedCount > 0 {
      self = .unchecked(uncheckedCount)
    } else {
      return nil
    }
  }

  var label: String {
    switch self {
    case .stopped:
      String(localized: "Search stopped")
    case let .searching(progress):
      String(localized: "Searching… \(progress.searched.formatted()) of \(progress.total.formatted())")
    case let .unchecked(count):
      count == 1
        ? String(localized: "1 request not checked")
        : String(localized: "\(count.formatted()) requests not checked")
    }
  }

  var help: String? {
    switch self {
    case .stopped:
      String(
        localized: "Lens's capture stopped responding, so the list still shows the earlier filter. The search starts over when it's back."
      )

    case .searching:
      nil

    case let .unchecked(count):
      count == 1
        ? String(
          localized: "A regular expression ran past its time limit on 1 request, so the list leaves it out. A simpler pattern may finish."
        )
        : String(
          localized: "A regular expression ran past its time limit on \(count.formatted()) requests, so the list leaves them out. A simpler pattern may finish."
        )
    }
  }

  static func uncheckedEmptyState(_ count: Int) -> String {
    count == 1
      ? String(localized: "A regular expression took too long on 1 request, so it wasn't checked. Try a simpler pattern.")
      : String(
        localized: "A regular expression took too long on \(count.formatted()) requests, so they weren't checked. Try a simpler pattern."
      )
  }
}

private struct TrafficSearchStatusLabel: View {
  let search: TrafficContentSearch
  let uncheckedCount: Int
  var showsText = true

  var body: some View {
    if
      let status = TrafficSearchStatus(
        isStopped: search.isStopped,
        progress: search.progress,
        uncheckedCount: uncheckedCount,
      ) {
      HStack(spacing: AppLayout.Padding.xs) {
        switch status {
        case .searching:
          ProgressView()
            .controlSize(.mini)

        case .stopped, .unchecked:
          Image(systemName: "exclamationmark.triangle.fill")
            .font(.system(size: 10))
            .foregroundStyle(.orange)
        }
        if showsText {
          Text(verbatim: status.label)
            .font(.appCaption)
            .foregroundStyle(.secondary)
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
        }
      }
      .lensTooltip(verbatim: tooltip(for: status))
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(Text(verbatim: status.label))
      .accessibilityHint(Text(verbatim: status.help ?? ""))
      .accessibilityIdentifier(status.accessibilityIdentifier)
    }
  }
}

extension TrafficSearchStatusLabel {
  private func tooltip(for status: TrafficSearchStatus) -> String {
    if showsText {
      return status.help ?? ""
    }
    guard let help = status.help else { return status.label }
    return "\(status.label)\n\(help)"
  }
}

extension TrafficSearchStatus {
  fileprivate var accessibilityIdentifier: String {
    switch self {
    case .stopped: "trafficSearchStopped"
    case .searching: "trafficSearchProgress"
    case .unchecked: "trafficSearchUnchecked"
    }
  }
}
