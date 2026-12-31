import AppKit
import ButtonsUI
import DesignTokens
import ProxyEngine
import SwiftUI
import TransactionDetailUI

@MainActor
final class FloatingTrafficController: NSObject, NSWindowDelegate {
  private var panel: NSPanel?
  private weak var main: NSWindow?
  private let peek: TrafficPeek = .init()
  private var smallFrame: CGRect?

  private final class Panel: NSPanel {
    override var canBecomeKey: Bool {
      true
    }

    override var canBecomeMain: Bool {
      false
    }
  }

  func show(tools: TrafficTools, loader: TrafficBodyLoader) {
    if let panel {
      panel.orderFront(nil); return
    }
    main = NSApp.mainWindow
    let panel = Panel(
      contentRect: CGRect(x: 0, y: 0, width: 430, height: 278),
      styleMask: [.nonactivatingPanel, .titled, .closable, .resizable],
      backing: .buffered,
      defer: false,
    )
    panel.identifier = NSUserInterfaceItemIdentifier("lens.floatingTraffic")
    panel.title = String(localized: "Floating Traffic")
    panel.level = .floating
    panel.isFloatingPanel = true
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.minSize = NSSize(width: 340, height: 180)
    panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    panel.delegate = self
    let host = NSHostingView(rootView: FloatingTrafficView(tools: tools, peek: peek)
      .environment(\.trafficBodyLoader, loader).environment(tools))
    host.sizingOptions = []
    panel.contentView = host
    if let bounds = (main?.screen ?? NSScreen.main)?.visibleFrame {
      panel.setFrameTopLeftPoint(NSPoint(x: bounds.maxX - panel.frame.width - 16, y: bounds.maxY - 16))
    }
    self.panel = panel
    panel.orderFront(nil)
  }

  func reconcile(_ rows: [HttpTransaction]) {
    peek.reconcile(with: rows)
    if peek.item == nil {
      restore()
    }
  }

  func preview(_ row: HttpTransaction) {
    guard let panel, peek.item == nil else { return }
    let bounds = panel.screen?.visibleFrame ?? panel.frame
    let frame = panel.frame
    smallFrame = frame
    let width = min(bounds.width, max(880, frame.width))
    let height = min(bounds.height, max(560, frame.height))
    let x = max(bounds.minX, min(frame.midX - width / 2, bounds.maxX - width))
    let y = max(bounds.minY, min(frame.midY - height / 2, bounds.maxY - height))
    panel.setFrame(CGRect(x: x, y: y, width: width, height: height), display: true)
    panel.makeKeyAndOrderFront(nil)
    peek.present(row, at: nil)
  }

  func restore() {
    guard let smallFrame else { return }
    self.smallFrame = nil
    panel?.setFrame(smallFrame, display: true)
  }

  func open(_ row: HttpTransaction, tools: TrafficTools) {
    guard tools.rows.contains(where: { $0 === row }) else { return }
    main?.deminiaturize(nil)
    main?.makeKeyAndOrderFront(nil)
    NSApp.activate()
    tools.jump = .init(id: row.id)
  }

  func close() {
    panel?.close()
  }

  func windowWillClose(_: Notification) {
    peek.clear()
    smallFrame = nil
    panel?.contentView = nil
    panel = nil
    main = nil
  }
}

private struct FloatingTrafficView: View {
  let tools: TrafficTools
  let peek: TrafficPeek
  @State private var errorsOnly = false
  @State private var query = ""
  @State private var click: FloatingRowClick = .init()

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        TextField("Host or path", text: $query)
          .textFieldStyle(.roundedBorder)
        Toggle("Errors", isOn: $errorsOnly)
          .toggleStyle(.lensCheckbox)
      }
      .font(.appBody)
      .padding(AppLayout.Padding.sm)
      Divider()
      TrafficWatchStrip(tools: tools)
      ScrollView {
        LazyVStack(spacing: 0) {
          let rows = click.rows ?? visibleRows
          if rows.isEmpty {
            Text("No Matching Results").font(.appBody).foregroundStyle(.secondary)
              .padding(AppLayout.Padding.xl)
          }
          ForEach(rows) { row in
            HStack(spacing: AppLayout.Padding.sm) {
              Text(verbatim: row.method).font(.appBadge).frame(width: 50, alignment: .leading)
              Text(verbatim: TrafficTransactionRow.titleLabel(row))
                .truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
              TrafficStatus(row: row)
              Text(verbatim: TrafficTransactionRow.durationLabel(row)).foregroundStyle(.secondary)
                .frame(width: 72, alignment: .trailing)
            }
            .font(.appMonoSmall).lineLimit(1)
            .padding(.horizontal, AppLayout.Padding.sm)
            .frame(height: 28)
            .contentShape(Rectangle())
            .background { Color.accentColor.opacity(click.row == row.id ? 0.18 : 0) }
            .onPress {
              click.pressed(row, among: rows, clickCount: $0.clickCount)
            } clicked: { _ in
              rowClicked(row)
            } ended: {
              click.ended()
            }
            .onDisappear { click.disappeared(row) }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("floatingRow-\(row.sequenceNumber)")
            .accessibilityAction { tools.floating.preview(row) }
            .accessibilityAction(named: "Show in Traffic") { tools.floating.open(row, tools: tools) }
          }
        }
      }
      Divider()
      Text("Click to preview · Double-click to show in Traffic")
        .font(.appCaption).foregroundStyle(.secondary).padding(AppLayout.Padding.sm)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Color.lensBackgroundDefault)
    .disabled(peek.item != nil)
    .accessibilityHidden(peek.item != nil)
    .overlay {
      if let item = peek.item {
        TrafficPeekOverlay(peek: peek, item: item).id(item.id)
      }
    }
    .onChange(of: peek.item?.id) { _, id in
      if id == nil {
        tools.floating.restore()
      }
    }
    .onDisappear { click.cancel() }
  }

  private func rowClicked(_ row: HttpTransaction) {
    click.clicked {
      guard tools.rows.contains(where: { $0 === row }) else { return }
      tools.floating.preview(row)
    } open: {
      tools.floating.open(row, tools: tools)
    }
  }

  private var visibleRows: [HttpTransaction] {
    let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
    let matches = tools.rows.lazy.filter {
      (!errorsOnly || $0.isTrafficError) && (search.isEmpty || $0.host.localizedCaseInsensitiveContains(search)
        || $0.url.path.localizedCaseInsensitiveContains(search))
    }
    if tools.newestFirst {
      return Array(matches.prefix(100))
    }
    return Array(matches.sorted { $0.sequenceNumber > $1.sequenceNumber }.prefix(100))
  }
}
