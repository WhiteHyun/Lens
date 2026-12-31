import AppKit
import Foundation

public struct RequestTabItem: Identifiable, Equatable, Sendable {
  public let id: UUID
  public var title: String
  public var isPreview: Bool
  public var isEdited: Bool
  public var isBusy: Bool
  public var isSaving: Bool
  public var canRename: Bool

  public init(
    id: UUID,
    title: String,
    isPreview: Bool = false,
    isEdited: Bool = false,
    isBusy: Bool = false,
    isSaving: Bool = false,
    canRename: Bool = true,
  ) {
    self.id = id
    self.title = title
    self.isPreview = isPreview
    self.isEdited = isEdited
    self.isBusy = isBusy
    self.isSaving = isSaving
    self.canRename = canRename
  }
}

struct RequestTabLayout: Equatable {
  struct Content: Equatable {
    var tabs: [RequestTabItem] = []
    var selection: UUID?
    var renaming: UUID?

    var shown: UUID? {
      renaming ?? selection
    }
  }

  struct Place: Equatable {
    let id: UUID
    let x: CGFloat
    let titleWidth: CGFloat
    let isCut: Bool

    var maxX: CGFloat {
      x + titleWidth + RequestTabLayout.markWidth
    }
  }

  struct Spot: Equatable {
    enum Part {
      case title
      case mark
    }

    let id: UUID
    let part: Part
  }

  static let height: CGFloat = 31
  static let markWidth: CGFloat = 16
  static let maxTitleWidth: CGFloat = 180
  static let nameFieldWidth: CGFloat = 168
  static let washOutset: CGFloat = 4

  private(set) var content: Content = .init()
  private(set) var places: [Place] = []
  private var borrowedWidths: [UUID: CGFloat] = [:]
  private var borrowedLength: CGFloat = 0
  private var titleWidths: [String: CGFloat] = [:]

  var length: CGFloat {
    max(places.last?.maxX ?? 0, borrowedLength)
  }

  var isHeld: Bool {
    borrowedLength > 0
  }

  func place(of id: UUID?) -> Place? {
    places.first { $0.id == id }
  }

  func spot(at x: CGFloat) -> Spot? {
    guard let place = places.first(where: { ($0.x ..< $0.maxX).contains(x) }), place.id != content.renaming else { return nil }
    return Spot(id: place.id, part: x < place.x + place.titleWidth ? .title : .mark)
  }

  mutating func show(_ content: Content, pointer: CGFloat?, closedByPointer: UUID? = nil) {
    let ids = Set(content.tabs.map(\.id))
    let closed = pointer.flatMap { pointer in
      places.firstIndex { $0.id == closedByPointer && !ids.contains($0.id) && ($0.x ..< $0.maxX).contains(pointer) }
    }
    if pointer == nil || closed == nil && content.tabs.count != places.count {
      letGo()
    }
    if let closed, let next = places[closed...].first(where: { ids.contains($0.id) }) {
      borrowedLength = length
      borrowedWidths[next.id] = places[closed].titleWidth
    }
    borrowedWidths = borrowedWidths.filter { ids.contains($0.key) }
    self.content = content
    titleWidths = Dictionary(content.tabs.map { ($0.title, titleWidths[$0.title] ?? Self.width(of: $0.title)) }) { width, _ in
      width
    }
    arrange()
  }

  mutating func letGo() {
    borrowedWidths = [:]
    borrowedLength = 0
    arrange()
  }

  func slides(from old: Self) -> Bool {
    let ids = content.tabs.map(\.id)
    let before = old.content.tabs.map(\.id)
    return ids.count != before.count && !ids.starts(with: before)
  }

  private mutating func arrange() {
    var x: CGFloat = 0
    places = content.tabs.map { tab in
      let whole = titleWidths[tab.title] ?? 0
      let width = tab.id == content.renaming
        ? Self.nameFieldWidth
        : borrowedWidths[tab.id] ?? min(whole, Self.maxTitleWidth)
      defer { x += width + Self.markWidth }
      return Place(id: tab.id, x: x, titleWidth: width, isCut: whole > width)
    }
  }

  static func width(of title: String) -> CGFloat {
    let widths = fonts.map { (title as NSString).size(withAttributes: [.font: $0]).width }
    return (widths.max() ?? 0).rounded(.up)
  }

  private static var fonts: [NSFont] {
    [NSFont.Weight.regular, .semibold].flatMap { weight in
      let upright = NSFont.systemFont(ofSize: 12, weight: weight)
      let italic = upright.fontDescriptor.withSymbolicTraits(upright.fontDescriptor.symbolicTraits.union(.italic))
      return [upright, NSFont(descriptor: italic, size: 12) ?? upright]
    }
  }
}
