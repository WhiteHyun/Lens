import AppKit
import SwiftUI

@Observable
public final class PageKeyboard {
  public private(set) var canSearch = false

  public private(set) var isInFront = false

  @ObservationIgnored public var page: WorkspacePage? {
    didSet {
      guard page != oldValue else { return }
      wanted = nil
      placesChanged()
    }
  }

  @ObservationIgnored public weak var window: NSWindow? {
    didSet {
      if window !== oldValue {
        frontWatch = window.map { window in FrontWatch(window) { [weak self] in self?.isInFront = $0 } }
        isInFront = window?.isKeyWindow == true
      }
      placesChanged()
    }
  }

  @ObservationIgnored public var isCovered: () -> Bool = { false }

  @ObservationIgnored private let places: NSHashTable<PagePlaceView> = .weakObjects()
  @ObservationIgnored private var wanted: PagePlace.Kind?
  @ObservationIgnored private var waiting: Task<Void, Never>?
  @ObservationIgnored private var frontWatch: FrontWatch?

  private static let attempts = 50
  private static let attemptsOnceFree = 150
  private static let interval: Duration = .milliseconds(10)

  public init(page: WorkspacePage? = .allTraffic) {
    self.page = page
  }

  public var isMoving: Bool {
    waiting != nil
  }

  public var isComposing: Bool {
    (window?.firstResponder as? NSTextView)?.hasMarkedText() == true
  }

  public func giveToList() {
    if place(.list)?.hasKeyboard == true {
      wanted = nil
      return
    }
    window?.makeFirstResponder(nil)
    wait(for: .list)
  }

  public func giveToListOnceFree() {
    wanted = .list
    keepTrying(attempts: Self.attemptsOnceFree)
  }

  @discardableResult
  public func enterList() -> Bool {
    guard let list = place(.list) else { return false }
    giveToList()
    list.enter()
    return true
  }

  public func focusSearch() {
    guard canSearch else { return }
    if let field = place(.search), field.hasKeyboard {
      wanted = nil
      field.selectText()
      return
    }
    wait(for: .search)
  }

  public var isSearchInSight: Bool {
    place(.search) != nil
  }

  func add(_ place: PagePlaceView) {
    places.add(place)
  }

  func placesChanged() {
    let canSearch = !available(.search).isEmpty
    if canSearch != self.canSearch {
      self.canSearch = canSearch
    }
    if wanted != nil, waiting == nil {
      keepTrying()
    }
  }

  func listWent(from page: WorkspacePage?) {
    guard page == self.page, wanted == nil else { return }
    wanted = .list
    keepTrying()
  }

  func listUncovered(on page: WorkspacePage?) {
    guard page == self.page, wanted == nil else { return }
    giveToListOnceFree()
  }

  private func available(_ kind: PagePlace.Kind) -> [PagePlaceView] {
    places.allObjects.filter { $0.place.kind == kind && $0.place.page == page && $0.isAvailable }
  }

  private func place(_ kind: PagePlace.Kind) -> PagePlaceView? {
    guard let window else { return nil }
    return available(kind)
      .filter { $0.isShowing(in: window) }
      .max { $0.availableSince < $1.availableSince }
  }

  private func wait(for kind: PagePlace.Kind) {
    wanted = kind
    if isSettled() {
      waiting?.cancel()
      waiting = nil
    } else {
      keepTrying()
    }
  }

  private func keepTrying(attempts: Int = PageKeyboard.attempts) {
    waiting?.cancel()
    waiting = Task { [weak self] in await self?.settle(attempts: attempts) }
  }

  private func settle(attempts: Int) async {
    for _ in 0 ..< attempts {
      try? await Task.sleep(for: Self.interval)
      guard !Task.isCancelled else { return }
      if isSettled() {
        waiting = nil
        return
      }
    }
    waiting = nil
    if wanted == .search || window?.keyboardView != nil || !available(.list).isEmpty {
      wanted = nil
    }
  }

  private func isSettled() -> Bool {
    guard let wanted else { return true }
    guard let window, let place = place(wanted), !isCovered() else { return false }
    if place.hasKeyboard {
      if wanted == .search {
        place.selectText()
      }
      self.wanted = nil
      return true
    }
    if wanted == .search || window.keyboardView == nil {
      place.takeKeyboard()
    }
    return false
  }
}

private final class FrontWatch: NSObject {
  private let changed: (Bool) -> Void

  init(_ window: NSWindow, changed: @escaping (Bool) -> Void) {
    self.changed = changed
    super.init()
    let center = NotificationCenter.default
    center.addObserver(self, selector: #selector(cameToFront), name: NSWindow.didBecomeKeyNotification, object: window)
    center.addObserver(self, selector: #selector(leftFront), name: NSWindow.didResignKeyNotification, object: window)
  }

  @objc
  private func cameToFront() {
    changed(true)
  }

  @objc
  private func leftFront() {
    changed(false)
  }
}

struct PagePlace {
  enum Kind { case list, search }

  let kind: Kind
  let page: WorkspacePage?
  let focus: FocusState<Bool>.Binding
  var enter: () -> Void = {
  }
}

extension View {
  public func pageList(
    _ page: WorkspacePage?,
    isActive: Bool = true,
    focus: FocusState<Bool>.Binding,
    enter: @escaping () -> Void = {
    },
  ) -> some View {
    modifier(PagePlaceModifier(place: PagePlace(kind: .list, page: page, focus: focus, enter: enter), isActive: isActive))
  }

  public func pageSearch(_ page: WorkspacePage, text: Binding<String>) -> some View {
    modifier(PageSearchModifier(page: page, text: text))
  }

  public func pageSearch(_ page: WorkspacePage?, focus: FocusState<Bool>.Binding) -> some View {
    modifier(PagePlaceModifier(place: PagePlace(kind: .search, page: page, focus: focus), isActive: true))
  }
}

private struct PagePlaceModifier: ViewModifier {
  let place: PagePlace
  let isActive: Bool
  @Environment(PageKeyboard.self) private var keyboard: PageKeyboard?

  func body(content: Content) -> some View {
    content
      .background {
        PagePlaceStandIn(place: place, isActive: isActive, isFocused: place.focus.wrappedValue, keyboard: keyboard)
          .accessibilityHidden(true)
      }
  }
}

private struct PageSearchModifier: ViewModifier {
  let page: WorkspacePage
  @Binding var text: String
  @Environment(PageKeyboard.self) private var keyboard: PageKeyboard?
  @FocusState private var isFocused: Bool

  func body(content: Content) -> some View {
    content
      .focused($isFocused)
      .onExitCommand(perform: escapePressed)
      .onSubmit { keyboard?.enterList() }
      .onKeyPress(keys: [.downArrow], phases: .down, action: downArrowPressed)
      .modifier(PagePlaceModifier(place: PagePlace(kind: .search, page: page, focus: $isFocused), isActive: true))
  }

  private func escapePressed() {
    if !text.isEmpty {
      text = ""
    } else {
      keyboard?.giveToList()
    }
  }

  private func downArrowPressed(_ press: KeyPress) -> KeyPress.Result {
    guard
      press.modifiers.isDisjoint(with: [.command, .option, .control, .shift]),
      let keyboard, !keyboard.isComposing, keyboard.enterList()
    else { return .ignored }
    return .handled
  }
}

private struct PagePlaceStandIn: NSViewRepresentable {
  let place: PagePlace
  let isActive: Bool
  let isFocused: Bool
  let keyboard: PageKeyboard?

  func makeNSView(context _: Context) -> PagePlaceView {
    PagePlaceView(place: place)
  }

  func updateNSView(_ view: PagePlaceView, context: Context) {
    view.place = place
    view.focusDrawn(isFocused)
    view.keyboard = keyboard
    view.isEnabled = context.environment.isEnabled
    view.isActive = isActive
  }
}

final class PagePlaceView: NSView {
  var place: PagePlace
  private var hadKeyboard = false
  private weak var keyboardView: NSView?

  weak var keyboard: PageKeyboard? {
    didSet {
      if keyboard !== oldValue {
        keyboard?.add(self)
        availabilityChanged()
      }
    }
  }

  var isEnabled = false {
    didSet { availabilityChanged() }
  }

  var isActive = false {
    didSet {
      availabilityChanged()
      if isActive, !oldValue, window != nil, place.kind == .list {
        keyboard?.listUncovered(on: place.page)
      }
    }
  }

  private(set) var isAvailable = false
  private(set) var availableSince = 0

  private static var clock = 0

  init(place: PagePlace) {
    self.place = place
    super.init(frame: .zero)
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func hitTest(_: NSPoint) -> NSView? {
    nil
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    availabilityChanged()
    if window == nil, hadKeyboard, place.kind == .list {
      keyboard?.listWent(from: place.page)
    }
  }

  private func availabilityChanged() {
    let isAvailable = window != nil && isEnabled && isActive
    guard isAvailable != self.isAvailable else { return }
    self.isAvailable = isAvailable
    if isAvailable {
      Self.clock += 1
      availableSince = Self.clock
    }
    keyboard?.placesChanged()
  }

  func focusDrawn(_ isFocused: Bool) {
    let keyboardView = window?.keyboardView
    if isFocused {
      hadKeyboard = true
      self.keyboardView = keyboardView
    } else if keyboardView == nil || keyboardView !== self.keyboardView {
      hadKeyboard = false
    }
  }

  var hasKeyboard: Bool {
    guard let window else { return false }
    return place.focus.wrappedValue && window.firstResponder !== window
  }

  func takeKeyboard() {
    if place.focus.wrappedValue {
      place.focus.wrappedValue = false
    }
    place.focus.wrappedValue = true
  }

  func enter() {
    place.enter()
  }

  func selectText() {
    guard let editor = window?.firstResponder as? NSTextView, editor.isFieldEditor else { return }
    if editor.hasMarkedText() {
      editor.unmarkText()
      editor.inputContext?.discardMarkedText()
    }
    editor.selectAll(nil)
  }
}
