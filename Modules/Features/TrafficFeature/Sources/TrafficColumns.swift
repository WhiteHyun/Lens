import AppKit
import DesignTokens

public struct TrafficColumns: Equatable, Sendable {
  public enum Column: String, CaseIterable, Sendable {
    case number
    case host
    case device
    case status
    case rule
    case time
    case duration
    case requestSize
    case size

    var sortColumn: TrafficTableColumnID? {
      switch self {
      case .number: .sequenceNumber
      case .host: .host
      case .device: .device
      case .status: .status
      case .rule: nil
      case .time: .time
      case .duration: .duration
      case .requestSize: .requestSize
      case .size: .size
      }
    }

    var isTrailing: Bool {
      switch self {
      case .number, .time, .duration, .requestSize, .size: true
      case .host, .device, .status, .rule: false
      }
    }
  }

  public static let storageKey = "traffic.columns"

  public static let `default`: TrafficColumns = .init(hidden: [.requestSize], widths: [:])

  static let defaultWidths: [Column: CGFloat] = [
    .number: 36,
    .host: 132,
    .device: 92,
    .status: 52,
    .rule: 54,
    .time: 64,
    .duration: 64,
    .requestSize: 60,
    .size: 60,
  ]

  static let minimumWidth: CGFloat = 32
  static let maximumWidth: CGFloat = 420
  static let spacing: CGFloat = 12
  static let methodWidth: CGFloat = 60
  static let minimumPathWidth: CGFloat = 180

  public var hidden: Set<Column>
  public var widths: [Column: CGFloat]

  public init(hidden: Set<Column>, widths: [Column: CGFloat]) {
    self.hidden = hidden
    self.widths = widths
  }

  public func shows(_ column: Column) -> Bool {
    !hidden.contains(column)
  }

  public subscript(shows column: Column) -> Bool {
    get { shows(column) }
    set {
      if newValue {
        hidden.remove(column)
      } else {
        hidden.insert(column)
      }
    }
  }

  public func width(_ column: Column) -> CGFloat {
    let width = widths[column] ?? Self.defaultWidths[column] ?? 64
    return min(max(width, Self.minimumWidth), Self.maximumWidth)
  }

  public mutating func setWidth(_ width: CGFloat, for column: Column) {
    widths[column] = min(max(width, Self.minimumWidth), Self.maximumWidth).rounded()
  }

  func visible(showsDevice: Bool, compact: Bool) -> [Column] {
    Column.allCases.filter { column in
      switch column {
      case .device: showsDevice && shows(.device)
      case .host: !compact && shows(.host)
      default: shows(column)
      }
    }
  }

  @MainActor
  static func barWidth(of style: NSScroller.Style) -> CGFloat {
    style == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
  }

  static func scrollbarWidth(container: CGFloat, content: CGFloat) -> CGFloat {
    guard content > 0 else { return 0 }
    return max(0, container - content)
  }

  func fixedWidth(showsDevice: Bool) -> CGFloat {
    let columns = visible(showsDevice: showsDevice, compact: false)
    let widths = columns.reduce(Self.methodWidth) { $0 + width($1) }
    return widths + CGFloat(columns.count + 1) * Self.spacing
  }

  @MainActor
  public func compactBelow(showsDevice: Bool, extra: CGFloat = 0) -> CGFloat {
    fixedWidth(showsDevice: showsDevice) + Self.minimumPathWidth + 2 * AppLayout.Padding.md + extra
  }
}

extension TrafficColumns: RawRepresentable {
  private struct Stored: Codable {
    var hidden: [String]
    var widths: [String: Double]
  }

  public init?(rawValue: String) {
    guard let stored = try? JSONDecoder().decode(Stored.self, from: Data(rawValue.utf8)) else {
      return nil
    }
    hidden = Set(stored.hidden.compactMap(Column.init(rawValue:)))
    widths = Dictionary(
      uniqueKeysWithValues: stored.widths.compactMap { key, value in
        Column(rawValue: key).map { ($0, CGFloat(value)) }
      }
    )
  }

  public var rawValue: String {
    let stored = Stored(
      hidden: hidden.map(\.rawValue).sorted(),
      widths: Dictionary(uniqueKeysWithValues: widths.map { ($0.key.rawValue, Double($0.value)) }),
    )
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    guard let data = try? encoder.encode(stored) else { return "" }
    return String(decoding: data, as: UTF8.self)
  }
}
