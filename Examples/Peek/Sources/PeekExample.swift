import SwiftUI

#if !PEEK_TEST
@main
struct PeekExampleApp: App {
  var body: some Scene {
    Window("Peek", id: "peek") {
      PeekExample()
    }
    .defaultSize(width: 1100, height: 720)
    .windowStyle(.hiddenTitleBar)
    .windowResizability(.contentMinSize)
  }
}
#endif

struct PeekExample: View {
  enum Phase { case idle, source, preview, closing, split, tab, backgroundTab }
  struct Selection: Identifiable {
    let id: UUID = .init()
    let sample: Sample
    let rect: CGRect
    let hasLabel: Bool
  }

  @Environment(\.colorScheme) private var scheme
  @Environment(\.accessibilityReduceMotion) private var reduced
  @FocusState private var focusedRow: Int?
  @FocusState private var closeFocused: Bool
  @State private var selection: Selection?
  @State private var phase: Phase = .idle
  @State private var swipe: BackSwipe = .init()
  @State private var tug: CGFloat = 0
  @State private var lastDrag: CGSize = .zero
  @State private var slow = false

  private var isModal: Bool {
    phase == .preview || phase == .closing || phase == .source
  }

  private var isTab: Bool {
    phase == .tab || phase == .backgroundTab
  }

  private var speed: Double {
    slow ? 0.25 : 1
  }

  private var panel: Color {
    LensInk.panel(scheme)
  }

  var body: some View {
    VStack(spacing: 0) {
      topBar
      GeometryReader { proxy in
        let size = proxy.size
        ZStack(alignment: .topLeading) {
          traffic
            .frame(width: phase == .split ? (size.width - 8) / 2 : size.width, height: size.height)
            .background(panel, in: .rect(cornerRadius: AppLayout.CornerRadius.xl))
            .disabled(isModal || phase == .tab)
            .accessibilityHidden(isModal || phase == .tab)
            .opacity(phase == .tab ? 0 : 1)

          if let item = selection {
            if isModal {
              RoundedRectangle(cornerRadius: PeekMotion.radius).fill(.black.opacity(phase == .preview ? 0.16 : 0))
                .contentShape(Rectangle())
                .onTapGesture { close() }
                .accessibilityHidden(true)
            }
            card(item, size: size)
              .id(item.id)
              .transition(.identity)
              .task { await start(item) }
          }
        }
        .frame(width: size.width, height: size.height)
        .coordinateSpace(name: "canvas")
        .background {
          if phase == .preview {
            PeekBackInput(send: handle)
          }
        }
      }
      .padding([.horizontal, .bottom], 10)
    }
    .font(.appBody)
    .frame(minWidth: 860, minHeight: 500)
    .background(Color(nsColor: .windowBackgroundColor))
    .onChange(of: reduced) { _, _ in cancelInput() }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in cancelInput() }
  }

  private var topBar: some View {
    HStack(spacing: AppLayout.Padding.md) {
      if isTab {
        Button { phase = .backgroundTab } label: {
          Label("Traffic", systemImage: "waveform.path.ecg")
            .font(.appHeadline)
            .padding(.horizontal, AppLayout.Padding.sm).frame(height: 28)
            .background(.primary.opacity(phase == .tab ? 0 : 0.06), in: .rect(cornerRadius: 6))
        }.buttonStyle(.plain)
      } else {
        Label("Traffic", systemImage: "waveform.path.ecg").font(.appHeadline)
      }
      if let selection, isTab {
        Button { phase = .tab } label: {
          Text(selection.sample.path).font(.appMono)
            .padding(.horizontal, AppLayout.Padding.sm).frame(height: 28)
            .background(.primary.opacity(phase == .tab ? 0.06 : 0), in: .rect(cornerRadius: 6))
        }.buttonStyle(.plain)
      }
      Spacer()
      Text("Sample data").foregroundStyle(.secondary)
      Toggle("Slow motion", isOn: $slow).toggleStyle(.switch).controlSize(.small).disabled(reduced)
    }
    .padding(.leading, AppLayout.Padding.xl).padding(.trailing, AppLayout.Padding.lg)
    .frame(height: 44)
    .disabled(isModal)
    .accessibilityHidden(isModal)
  }

  private var traffic: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
        Text("Requests").font(.title2.weight(.semibold))
        Text("Click Peek or Shift-click a request. Swipe right with two fingers to go back.")
          .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        Text("api.lens.example").font(.appHeadline)
          .padding(.top, AppLayout.Padding.lg)
        VStack(spacing: 0) {
          ForEach(Sample.all) { sample in
            TrafficRow(sample: sample, isSelected: selection?.sample == sample && phase == .split, open: { rect, hasLabel in
              guard !isModal else { return }
              if selection?.sample == sample {
                if phase == .backgroundTab {
                  phase = .tab
                }
                closeFocused = true
                return
              }
              selection = Selection(sample: sample, rect: rect, hasLabel: hasLabel)
              if phase != .split {
                phase = .source
              }
            }, focus: $focusedRow)
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(AppLayout.Padding.xl)
      .frame(maxWidth: .infinity)
    }
  }

  private func card(_ item: Selection, size: CGSize) -> some View {
    let expanded = PeekMotion.frame(in: size)
    let collapsed = !reduced && (phase == .source || phase == .closing)
    let frame = destination(size, expanded: expanded)
    let scale = collapsed ? max(0.001, item.rect.width / expanded.width) : PeekMotion.scale(tug: tug)
    let radius = collapsed ? AppLayout.CornerRadius.md / scale : PeekMotion.radius
    let shadow = isModal && !collapsed
    return VStack(spacing: 0) {
      controls(item)
      Divider()
      Inspector(sample: item.sample)
    }
    .frame(width: frame.width, height: frame.height)
    .background(panel)
    .overlay {
      if item.hasLabel, isModal {
        PeekLabel()
          .scaleEffect(expanded.width / max(1, item.rect.width))
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(panel)
          .opacity(collapsed ? 1 : 0)
          .animation(PeekMotion.labelFade(opening: !collapsed, speed: speed).unlessReduced(reduced), value: collapsed)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
    }
    .frame(height: collapsed ? item.rect.height / scale : frame.height)
    .clipShape(.rect(cornerRadius: radius))
    .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(.primary.opacity(0.12), lineWidth: 0.5) }
    .shadow(color: .black.opacity(shadow ? 0.25 : 0), radius: shadow ? 22 : 0, y: shadow ? 14 : 0)
    .scaleEffect(scale)
    .position(x: collapsed ? item.rect.midX : frame.midX + tug, y: collapsed ? item.rect.midY : frame.midY)
    .opacity(phase == .backgroundTab || (collapsed && !item.hasLabel) ? 0 : 1)
    .allowsHitTesting(phase != .backgroundTab && phase != .closing)
    .accessibilityHidden(phase == .backgroundTab)
  }

  private func destination(_ size: CGSize, expanded: CGRect) -> CGRect {
    switch phase {
    case .split:
      CGRect(x: (size.width + 8) / 2, y: 0, width: (size.width - 8) / 2, height: size.height)
    case .tab, .backgroundTab:
      CGRect(origin: .zero, size: size)
    default:
      expanded
    }
  }

  private func controls(_ item: Selection) -> some View {
    HStack(spacing: AppLayout.Padding.sm) {
      Button("Close", systemImage: "xmark", action: close)
        .labelStyle(.iconOnly).help("Close (Esc)").keyboardShortcut(.cancelAction).focused($closeFocused)
      HStack(spacing: AppLayout.Padding.sm) {
        Image(systemName: "lock.fill").font(.appCaption).foregroundStyle(.secondary)
        Text(item.sample.host).font(.appHeadline)
        if isModal {
          Text(swipe.armed ? "Release to close" : "Drag right to close").foregroundStyle(.secondary)
        }
      }
      .frame(maxWidth: .infinity).frame(height: 40)
      .contentShape(Rectangle())
      .gesture(headerDrag, isEnabled: phase == .preview)
      if phase != .split {
        Button("Open as Split", systemImage: "rectangle.split.2x1") { promote(.split) }
          .labelStyle(.iconOnly).help("Open as Split")
      }
      if !isTab {
        Button("Open in New Tab", systemImage: "arrow.up.right.square") { promote(.tab) }
          .labelStyle(.iconOnly).keyboardShortcut(.return, modifiers: .command).help("Open in New Tab (⌘↩)")
      }
    }
    .controlSize(.regular)
    .buttonStyle(PeekControlStyle())
    .padding(.horizontal, AppLayout.Padding.lg)
    .frame(height: 44)
  }

  private var headerDrag: some Gesture {
    DragGesture(minimumDistance: 2, coordinateSpace: .global)
      .onChanged { value in
        let delta = CGSize(width: value.translation.width - lastDrag.width, height: value.translation.height - lastDrag.height)
        lastDrag = value.translation
        _ = handle(.delta(delta))
      }
      .onEnded { _ in _ = handle(.end(cancelled: false)) }
  }

  private func handle(_ input: PeekBackInput.Input) -> Bool {
    guard phase == .preview else { return false }
    switch input {
    case .begin:
      cancelInput()

    case let .delta(delta):
      if swipe.move(by: delta) {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
      }
      if !reduced {
        tug = swipe.tug
      }

    case let .end(cancelled):
      if swipe.finish(cancelled: cancelled) {
        close()
      } else {
        cancelInput()
      }
    }
    return swipe.axis == .horizontal
  }

  private func cancelInput() {
    swipe = BackSwipe()
    lastDrag = .zero
    withAnimation(PeekMotion.restore.speed(speed).unlessReduced(reduced)) { tug = 0 }
  }

  private func start(_ item: Selection) async {
    guard phase == .source else { return }
    if !reduced {
      try? await Task.sleep(for: .milliseconds(16))
    }
    guard !Task.isCancelled, selection?.id == item.id, phase == .source else { return }
    withAnimation(PeekMotion.open.speed(speed).unlessReduced(reduced)) { phase = .preview }
    closeFocused = true
  }

  private func promote(_ destination: Phase) {
    guard phase != .closing else { return }
    cancelInput()
    withAnimation(Animation.lensSmooth.speed(speed).unlessReduced(reduced)) { phase = destination }
  }

  private func close() {
    guard let item = selection, phase != .closing else { return }
    swipe = BackSwipe()
    lastDrag = .zero
    guard isModal else {
      withAnimation(Animation.lensToggle.unlessReduced(reduced)) {
        selection = nil
        phase = .idle
      }
      focusedRow = item.sample.id
      return
    }
    withAnimation(PeekMotion.close.speed(speed).unlessReduced(reduced), completionCriteria: .removed) {
      tug = 0
      phase = .closing
    } completion: {
      guard selection?.id == item.id, phase == .closing else { return }
      selection = nil
      phase = .idle
      focusedRow = item.sample.id
    }
  }
}

private struct PeekControlStyle: ButtonStyle {
  @State private var hovered = false

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: AppLayout.IconSize.md))
      .frame(width: 28, height: 28)
      .contentShape(Rectangle())
      .background(.primary.opacity(configuration.isPressed ? 0.12 : hovered ? 0.06 : 0), in: .rect(cornerRadius: 6))
      .onHover { hovered = $0 }
  }
}

#Preview { PeekExample().frame(width: 1100, height: 720) }
