import Foundation
import LensDatabase
import LensFoundation
import SQLiteData

public struct SessionsRequest: FetchKeyRequest {
  public struct Value: Equatable, Sendable {
    public var runs: [CaptureRunSummary] = []
    public var archivedEverywhere: [CaptureRunSummary] = []

    public init(runs: [CaptureRunSummary] = [], archivedEverywhere: [CaptureRunSummary] = []) {
      self.runs = runs
      self.archivedEverywhere = archivedEverywhere
    }

    mutating func rename(_ id: UUID, to name: String) {
      for index in runs.indices where runs[index].id == id {
        runs[index].name = name
      }
      for index in archivedEverywhere.indices where archivedEverywhere[index].id == id {
        archivedEverywhere[index].name = name
      }
    }
  }

  public let spaceId: UUID

  public init(spaceId: UUID) {
    self.spaceId = spaceId
  }

  public func fetch(_ db: Database) throws -> Value {
    let runs = try CaptureRunRecord
      .where { $0.spaceId.eq(spaceId) }
      .order { $0.completedAtTimeInterval.desc() }
      .fetchAll(db)
      .map(CaptureRunSummary.init)
    let archived = try CaptureRunRecord
      .fetchAll(db)
      .filter { $0.archivedAtTimeInterval != nil }
      .sorted { ($0.archivedAtTimeInterval ?? 0) > ($1.archivedAtTimeInterval ?? 0) }
      .map(CaptureRunSummary.init)
    return Value(runs: runs, archivedEverywhere: archived)
  }
}

public enum SessionFilter: String, CaseIterable, Sendable {
  case all
  case pinned
  case archived

  public var label: String {
    switch self {
    case .all: String(localized: "All")
    case .pinned: String(localized: "Pinned")
    case .archived: String(localized: "Archived")
    }
  }
}

struct SessionDay: Equatable, Identifiable {
  let id: Date
  var runs: [CaptureRunSummary]

  static func days(of runs: [CaptureRunSummary], calendar: Calendar = .current) -> [SessionDay] {
    runs.reduce(into: []) { days, run in
      let day = calendar.startOfDay(for: run.savedAt)
      if days.last?.id == day {
        days[days.count - 1].runs.append(run)
      } else {
        days.append(SessionDay(id: day, runs: [run]))
      }
    }
  }

  func title(now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
    if calendar.isDate(id, inSameDayAs: now) {
      return String(localized: "Today")
    }
    if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(id, inSameDayAs: yesterday) {
      return String(localized: "Yesterday")
    }
    let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
      .weekday(.wide).month(.wide).day()
    let isThisYear = calendar.isDate(id, equalTo: now, toGranularity: .year)
    return id.formatted(isThisYear ? style : style.year())
  }
}

public struct SessionSpace: Equatable, Sendable {
  public var name: String
  public var access: SpaceAccess
  public var keepsSessions: Bool

  public init(name: String, access: SpaceAccess, keepsSessions: Bool = true) {
    self.name = name
    self.access = access
    self.keepsSessions = keepsSessions
  }
}

public struct HARFile: Equatable, Sendable {
  public var name: String
  public var data: Data
}

public enum SessionFormat {
  public static func retentionLabel(archivedAt: Date, now: Date = Date()) -> String {
    let days = Int(ceil((archivedAt.addingTimeInterval(30 * 86400).timeIntervalSince(now)) / 86400))
    guard days > 0 else { return String(localized: "Removed soon") }
    return days == 1
      ? String(localized: "1 day left")
      : String(localized: "\(String(days)) days left")
  }

  static func hostsLabel(_ hosts: [String]) -> String? {
    guard let first = hosts.first else { return nil }
    return hosts.count == 1 ? first : String(localized: "\(first) and \(String(hosts.count - 1)) more")
  }

  public static func countLabel(requests: Int, connections: Int) -> String {
    if requests == 0, connections > 0 {
      return connections == 1
        ? String(localized: "1 connection")
        : String(localized: "\(connections.formatted()) connections")
    }
    return requests == 1 ? String(localized: "1 request") : String(localized: "\(requests.formatted()) requests")
  }

  static func countLabel(of digest: CaptureRunDigest) -> String {
    countLabel(requests: digest.requestCount, connections: digest.connectionCount)
  }

  public static func savedLabel(_ date: Date, now: Date) -> String {
    let day = SessionDay(id: Calendar.current.startOfDay(for: date), runs: []).title(now: now)
    return "\(day) \(timeLabel(date))"
  }

  static func timeLabel(_ date: Date) -> String {
    date.formatted(date: .omitted, time: .shortened)
  }

  public static func metaLabel(for run: CaptureRunSummary, digest: CaptureRunDigest?) -> String {
    var parts = [
      savedAtFormatter.string(from: run.savedAt),
      digest.map(countLabel(of:)) ?? String(localized: "\(String(run.transactionCount)) requests"),
    ]
    if run.webSocketMessageCount > 0 {
      parts.append(String(localized: "\(String(run.webSocketMessageCount)) ws messages"))
    }
    parts.append(sizeLabel(run.storedPayloadByteCount))
    if let clientSummary = run.clientSummary, !clientSummary.isEmpty {
      parts.append(CaptureClientDigest.displaySummary(clientSummary))
    }
    return parts.joined(separator: " · ")
  }

  static func sizeLabel(_ bytes: Int) -> String {
    switch bytes {
    case 1_048_576...: String(format: "%.1f MB", Double(bytes) / 1_048_576)
    case 1024...: String(format: "%.1f KB", Double(bytes) / 1024)
    default: "\(bytes) B"
    }
  }

  private static let savedAtFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy-MM-dd HH:mm"
    return formatter
  }()
}
