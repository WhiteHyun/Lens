import Foundation
import LensMCPProtocol

public actor AnalyticsOutbox {
  public typealias Transport = @Sendable (URLRequest) async throws -> Int

  static let capacity = 1000

  private let fileURL: URL
  private let apiKey: String
  private let context: AnalyticsContext
  private let transport: Transport
  private let isAllowed: @Sendable () -> Bool
  private let deviceID: @Sendable () -> String
  private var pending: [AnalyticsEvent]
  private var isSending = false

  public init(
    fileURL: URL,
    apiKey: String,
    context: AnalyticsContext = .current,
    isAllowed: @escaping @Sendable () -> Bool = { TelemetrySettings.sharesAnalytics() },
    deviceID: @escaping @Sendable () -> String = { TelemetrySettings.deviceID() },
    transport: @escaping Transport = AnalyticsOutbox.urlSessionTransport,
  ) {
    self.fileURL = fileURL
    self.apiKey = apiKey
    self.context = context
    self.isAllowed = isAllowed
    self.deviceID = deviceID
    self.transport = transport
    pending = (try? Data(contentsOf: fileURL))
      .flatMap { try? JSONDecoder().decode([AnalyticsEvent].self, from: $0) } ?? []
  }

  public static func live(named name: String, keys: TelemetryKeys = .bundled) -> AnalyticsOutbox? {
    guard let apiKey = keys.amplitudeAPIKey else { return nil }
    return AnalyticsOutbox(fileURL: TelemetryFiles.url(name), apiKey: apiKey)
  }

  public var pendingEvents: [AnalyticsEvent] {
    pending
  }

  public func send(_ events: [AnalyticsEvent]) async {
    guard isAllowed() else { return }
    pending.append(contentsOf: events)
    if pending.count > Self.capacity {
      pending.removeFirst(pending.count - Self.capacity)
    }
    save()
    await flush()
  }

  public func flush() async {
    guard !isSending else { return }
    guard isAllowed() else {
      discardAll()
      return
    }
    isSending = true
    defer { isSending = false }
    while !pending.isEmpty {
      let batch = Array(pending.prefix(AmplitudeBatch.maxEvents))
      guard let request = request(for: batch) else { return }
      let status = try? await transport(request)
      guard let status else { return }
      switch status {
      case 200 ..< 300,
           // Amplitude: refuses a malformed batch for good.
           400:
        pending.removeFirst(min(batch.count, pending.count))
        save()

      default:
        return
      }
    }
  }

  public func discardAll() {
    pending = []
    try? FileManager.default.removeItem(at: fileURL)
  }

  private func request(for events: [AnalyticsEvent]) -> URLRequest? {
    let batch = AmplitudeBatch(apiKey: apiKey, deviceID: deviceID(), context: context, events: events)
    guard let body = try? batch.encoded() else { return nil }
    var request = URLRequest(url: AmplitudeBatch.endpoint)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = body
    return request
  }

  private func save() {
    if pending.isEmpty {
      try? FileManager.default.removeItem(at: fileURL)
      return
    }
    guard let data = try? JSONEncoder().encode(pending) else { return }
    try? FileManager.default.createDirectory(
      at: fileURL.deletingLastPathComponent(),
      withIntermediateDirectories: true,
    )
    try? data.write(to: fileURL, options: .atomic)
  }

  public static let urlSessionTransport: Transport = { request in
    let (_, response) = try await TelemetryNetwork.directSession.data(for: request)
    return (response as? HTTPURLResponse)?.statusCode ?? 0
  }
}

public enum TelemetryFiles {
  public static func url(_ name: String) -> URL {
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    return support
      .appendingPathComponent(LensPreferences.dataFolder, isDirectory: true)
      .appendingPathComponent(name)
  }
}
