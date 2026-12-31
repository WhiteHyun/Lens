import AppKit
import ComposableArchitecture
import LensFoundation
import MotionUI
import SwiftUI

extension View {
  public func commandBarHost(_ store: StoreOf<CommandBarFeature>) -> some View {
    disabled(store.isPresented)
      .overlay { CommandBarOverlay(store: store) }
  }
}

private struct CommandBarOverlay: View {
  let store: StoreOf<CommandBarFeature>
  @Environment(\.colorScheme) private var scheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    GeometryReader { proxy in
      ZStack(alignment: .top) {
        Color.clear.allowsHitTesting(false)
        if store.isPresented {
          CommandBarStyle.scrim(scheme)
            .ignoresSafeArea()
            .onTapGesture { store.send(.dismissed) }
            .onContinuousHover(coordinateSpace: .global) { store.send(pointer: $0) }
            .background { closeShortcut }
        }
        ZStack(alignment: .top) {
          Color.clear.frame(width: CommandBarStyle.width, height: 0)
          if store.isPresented {
            CommandBarView(store: store)
              .transition(panelTransition)
          }
        }
        .padding(.top, proxy.size.height * CommandBarStyle.topFraction)
      }
    }
    .animation(.lensSnappy, value: store.isPresented)
  }

  private var closeShortcut: some View {
    Button("Close") { store.send(.dismissed) }
      .keyboardShortcut("w", modifiers: .command)
      .buttonStyle(.plain)
      .focusable(false)
      .opacity(0)
      .accessibilityHidden(true)
  }

  private var panelTransition: AnyTransition {
    reduceMotion ? .opacity : .scale(scale: CommandBarStyle.openScale, anchor: .top).combined(with: .opacity)
  }
}

extension StoreOf<CommandBarFeature> {
  fileprivate func send(pointer phase: HoverPhase, over command: Command.ID? = nil) {
    guard case let .active(location) = phase else { return }
    send(.pointerMoved(location, over: command))
  }
}

public struct CommandBarView: View {
  @Bindable var store: StoreOf<CommandBarFeature>
  @FocusState private var isFieldFocused: Bool
  @Environment(\.colorScheme) private var scheme

  public init(store: StoreOf<CommandBarFeature>) {
    self.store = store
  }

  public var body: some View {
    VStack(spacing: 0) {
      TextField("Search commands, rules, sessions…", text: $store.query)
        .textFieldStyle(.plain)
        .font(.system(size: CommandBarStyle.queryFontSize))
        .foregroundStyle(ink(0.9))
        .focused($isFieldFocused)
        .padding(.horizontal, CommandBarStyle.queryPadding)
        .frame(height: CommandBarStyle.queryHeight)
        .onSubmit { store.send(.returnKeyPressed) }
        .onKeyPress(.downArrow) { store.send(.moveSelection(.down)); return .handled }
        .onKeyPress(.upArrow) { store.send(.moveSelection(.up)); return .handled }
        .onKeyPress(keys: ["n", "p"]) { press in
          guard press.modifiers == .control else { return .ignored }
          store.send(.moveSelection(press.characters == "n" ? .down : .up))
          return .handled
        }
        .onExitCommand { store.send(.dismissed) }
        .background { ComposedText { store.send(.textComposed($0)) } }
        .accessibilityLabel("Command bar")
        .accessibilityIdentifier("commandQuery")

      if !store.sections.isEmpty {
        Rectangle().fill(ink(0.08)).frame(height: 1)
        results
      } else if !store.query.isEmpty {
        Rectangle().fill(ink(0.08)).frame(height: 1)
        Text("No matches")
          .font(.system(size: CommandBarStyle.rowFontSize))
          .foregroundStyle(ink(0.45))
          .frame(maxWidth: .infinity, minHeight: CommandBarStyle.rowHeight * 2)
      }
    }
    .frame(width: CommandBarStyle.width)
    .background(panel, in: panelShape)
    .overlay { panelShape.inset(by: 0.5).stroke(ink(0.1), lineWidth: 1) }
    .shadow(color: .black.opacity(scheme == .dark ? 0.45 : 0.18), radius: 30, y: 12)
    .onContinuousHover(coordinateSpace: .global) { store.send(pointer: $0) }
    .task(id: store.opening) { await barOpened() }
  }

  private func barOpened() async {
    await Task.yield()
    guard !Task.isCancelled, store.isPresented else { return }
    isFieldFocused = true
  }

  private var results: some View {
    ScrollViewReader { scroller in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0) {
          ForEach(store.sections, id: \.title) { section in
            if let title = section.title {
              Text(title)
                .font(.system(size: CommandBarStyle.sectionFontSize, weight: .medium))
                .foregroundStyle(ink(0.45))
                .padding(.horizontal, CommandBarStyle.rowPadding)
                .padding(.top, CommandBarStyle.inset)
                .padding(.bottom, 4)
            }
            ForEach(section.commands) { command in
              CommandRow(command: command, isSelected: command.id == store.selection, scheme: scheme)
                .id(command.id)
                .onContinuousHover(coordinateSpace: .global) { store.send(pointer: $0, over: command.id) }
                .onTapGesture { store.send(.commandTapped(command.id)) }
            }
          }
        }
        .padding(CommandBarStyle.inset)
      }
      .frame(maxHeight: CommandBarStyle.rowHeight * CGFloat(CommandBarStyle.visibleRows) + 2 * CommandBarStyle.inset)
      .fixedSize(horizontal: false, vertical: true)
      .onScrollGeometryChange(for: CGFloat.self, of: \.contentOffset.y) { _, _ in store.send(.resultsScrolled) }
      .onChange(of: store.selection) { _, id in
        guard let id else { return }
        scroller.scrollTo(id)
      }
    }
  }

  private var panelShape: RoundedRectangle {
    RoundedRectangle(cornerRadius: CommandBarStyle.cornerRadius, style: .continuous)
  }

  private var panel: Color {
    scheme == .dark ? CommandBarStyle.darkPanel : .white
  }

  private func ink(_ opacity: Double) -> Color {
    (scheme == .dark ? Color.white : Color.black).opacity(opacity)
  }
}

private struct ComposedText: NSViewRepresentable {
  let changed: (String) -> Void

  final class Listener: NSView {
    var changed: ((String) -> Void)?

    override init(frame: NSRect) {
      super.init(frame: frame)
      let name = NSText.didChangeNotification
      NotificationCenter.default.addObserver(self, selector: #selector(textChanged), name: name, object: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
      fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_: NSPoint) -> NSView? {
      nil
    }

    @objc
    private func textChanged(_ notification: Notification) {
      guard
        let window, let editor = notification.object as? NSTextView,
        editor.window === window, editor.hasMarkedText()
      else { return }
      changed?(editor.string)
    }
  }

  func makeNSView(context _: Context) -> Listener {
    Listener()
  }

  func updateNSView(_ view: Listener, context _: Context) {
    view.changed = changed
  }
}

private struct CommandRow: View {
  let command: Command
  let isSelected: Bool
  let scheme: ColorScheme

  var body: some View {
    HStack(spacing: CommandBarStyle.iconSpacing) {
      Image(systemName: command.symbol)
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(ink(0.7))
        .frame(width: CommandBarStyle.iconSize, height: CommandBarStyle.iconSize)
        .background(ink(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
      Text(command.title)
        .font(.system(size: CommandBarStyle.rowFontSize))
        .foregroundStyle(ink(0.9))
        .lineLimit(1)
      Spacer(minLength: 12)
      Text(command.kind.label)
        .font(.system(size: CommandBarStyle.sectionFontSize))
        .foregroundStyle(ink(0.4))
      if let shortcut = command.shortcut {
        Text(shortcut)
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(ink(0.6))
          .padding(.horizontal, 5)
          .padding(.vertical, 1)
          .background(ink(0.08), in: RoundedRectangle(cornerRadius: CommandBarStyle.keyCornerRadius, style: .continuous))
      }
    }
    .padding(.horizontal, CommandBarStyle.rowPadding)
    .frame(height: CommandBarStyle.rowHeight)
    .background(
      isSelected ? ink(0.08) : .clear,
      in: RoundedRectangle(cornerRadius: CommandBarStyle.rowCornerRadius, style: .continuous),
    )
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
  }

  private func ink(_ opacity: Double) -> Color {
    (scheme == .dark ? Color.white : Color.black).opacity(opacity)
  }
}

enum CommandBarStyle {
  static let width: CGFloat = 640
  static let topFraction: CGFloat = 0.2
  static let cornerRadius: CGFloat = 12
  static let queryHeight: CGFloat = 50
  static let queryFontSize: CGFloat = 18
  static let queryPadding: CGFloat = 20
  static let inset: CGFloat = 8
  static let rowHeight: CGFloat = 36
  static let rowPadding: CGFloat = 12
  static let rowCornerRadius: CGFloat = 8
  static let rowFontSize: CGFloat = 13
  static let sectionFontSize: CGFloat = 11
  static let iconSize: CGFloat = 24
  static let iconSpacing: CGFloat = 10
  static let keyCornerRadius: CGFloat = 4
  static let visibleRows = 8
  static let openScale: CGFloat = 0.95
  static let darkPanel: Color = .init(red: 0x1C / 255, green: 0x1C / 255, blue: 0x1C / 255)

  static func scrim(_ scheme: ColorScheme) -> Color {
    scheme == .dark ? .white.opacity(0.06) : .black.opacity(0.16)
  }
}
