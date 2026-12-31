import ButtonsUI
import DesignTokens
import ProxyEngine
import SwiftUI
import TransactionDetailUI

public struct DuplicateCallContext {
  public var call: @MainActor (UUID) -> HttpTransaction?
  public var nPlusOne: @MainActor (UUID) -> [HttpTransaction]
  public var isLive: Bool

  public init(
    isLive: Bool,
    call: @escaping @MainActor (UUID) -> HttpTransaction?,
    nPlusOne: @escaping @MainActor (UUID) -> [HttpTransaction],
  ) {
    self.isLive = isLive
    self.call = call
    self.nPlusOne = nPlusOne
  }
}

extension EnvironmentValues {
  @Entry public var duplicateCallContext: DuplicateCallContext?
}

struct DuplicateCallNotice: View {
  let transaction: HttpTransaction
  let original: HttpTransaction?
  let onShow: () -> Void

  @Environment(\.trafficBodyLoader) private var bodies

  var body: some View {
    let isWrite = DuplicateCallTag.isWrite(transaction.method)
    HStack(spacing: 6) {
      Image(systemName: "square.on.square")
        .font(.appCaption)
      Text(Self.sentence(isWrite: isWrite, gap: gap, responses: responses))
        .font(.appCaption)
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: AppLayout.Padding.sm)
      if original != nil {
        Button("Show First Call") { onShow() }
          .buttonStyle(.lensQuiet)
          .accessibilityIdentifier("duplicateShowOriginal")
      }
    }
    .foregroundStyle(isWrite ? AnyShapeStyle(Color.lensTextWarning) : AnyShapeStyle(.secondary))
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 12)
    .padding(.vertical, 6)
    .background(isWrite ? Color.lensFillWarningWeak : Color.lensBackgroundLower)
    .accessibilityIdentifier("duplicateCallNotice")
    .task(id: BodiesKey(original)) {
      if let original {
        await bodies.load(original)
      }
    }
  }

  private struct BodiesKey: Equatable {
    let id: UUID?
    let loaded: Bool

    init(_ call: HttpTransaction?) {
      id = call?.id
      loaded = call?.bodiesLoaded ?? false
    }
  }

  private var gap: TimeInterval? {
    original.map { transaction.startTime.timeIntervalSince($0.startTime) }
  }

  private var responses: ResponseComparison? {
    original.flatMap { ResponseComparison(transaction, $0) }
  }

  enum ResponseComparison: Equatable {
    case same
    case sameStatusAndSize
    case different

    init?(_ call: HttpTransaction, _ original: HttpTransaction) {
      guard
        let status = call.statusCode, let originalStatus = original.statusCode,
        call.completionTime != nil, original.completionTime != nil
      else { return nil }
      guard status == originalStatus else {
        self = .different
        return
      }
      if call.bodiesLoaded, original.bodiesLoaded {
        self = (call.responseBody ?? Data()) == (original.responseBody ?? Data()) ? .same : .different
        return
      }
      guard call.responseSize == original.responseSize else { return nil }
      self = .sameStatusAndSize
    }
  }

  static func sentence(isWrite: Bool, gap: TimeInterval?, responses: ResponseComparison?) -> String {
    let what =
      switch (isWrite, gap) {
      case let (true, gap?): String(localized: "The same request was sent \(span(gap)) earlier.")
      case (true, nil): String(localized: "The same request was sent just before.")
      case let (false, gap?): String(localized: "Repeats a call made \(span(gap)) earlier.")
      case (false, nil): String(localized: "Repeats a call made just before.")
      }
    let answer: String? =
      switch responses {
      case .same: String(localized: "Both got the same response.")
      case .sameStatusAndSize: String(localized: "Both responses have the same status and size.")
      case .different: String(localized: "The responses differ.")
      case nil: nil
      }
    return [what, answer].compactMap(\.self).joined(separator: " ")
  }

  static func span(_ gap: TimeInterval) -> String {
    let gap = max(gap, 0)
    return gap < 1 ? "\(Int((gap * 1000).rounded())) ms" : String(format: "%.1f s", gap)
  }
}
