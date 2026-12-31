import DesignTokens
import ProxyEngine
import SwiftUI

struct WebSocketMessageView: View {
  let message: WebSocketMessage

  @State private var short: ShortMessagePayload = .init()
  @State private var long: MessagePayload?
  @State private var isLate = false
  @State private var findController: TextViewerFindController = .init()

  private var payload: MessagePayload? {
    long ?? short.payload(of: message)
  }

  var body: some View {
    let payload = payload
    let isText = payload?.isText == true
    VStack(spacing: 0) {
      viewbar(canFind: isText)

      Divider()

      content(payload)
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
        .padding(14)
        .background(Color.lensBackgroundLower)
    }
    .background {
      BodyFindPlace(half: .response, hasText: isText, controller: findController)
    }
    .task { await messageChosen() }
  }

  private func messageChosen() async {
    guard payload == nil else { return }
    long = await MessagePayload.made(from: message)
  }

  private func viewbar(canFind: Bool) -> some View {
    DetailViewbar(title: message.direction == .sent ? String(localized: "Sent") : String(localized: "Received")) {
      HStack(spacing: AppLayout.Padding.sm) {
        metadata
        ViewbarFindButton(isEnabled: canFind) { findController.showFindInterface() }
        ViewbarCopyButton(rowID: message.id) { TransactionCopyService.messageText(message) }
      }
    }
    .lineLimit(1)
    .frame(height: WebSocketMessagesView.barHeight)
  }

  private var metadata: some View {
    Group {
      if message.opcode != .text {
        Text(verbatim: message.opcode.rawValue.uppercased())
          .font(.appMonoSmall)
      }
      Text("\(message.payload.count) bytes")
        .font(.appCaption)
        .monospacedDigit()
    }
    .foregroundStyle(.secondary)
  }

  @ViewBuilder
  private func content(_ payload: MessagePayload?) -> some View {
    if let payload {
      viewer(of: payload)
    } else {
      ProgressView()
        .controlSize(.small)
        .accessibilityLabel("Loading...")
        .opacity(isLate ? 1 : 0)
        .task { await payloadIsAwaited() }
    }
  }

  private func payloadIsAwaited() async {
    guard await (try? Task.sleep(for: BodyStage.patience)) != nil else { return }
    isLate = true
  }

  @ViewBuilder
  private func viewer(of payload: MessagePayload) -> some View {
    switch payload {
    case let .json(json):
      JSONBodyView(document: .prepared(json), findController: findController)

    case let .text(text):
      PlainTextView(text: text, findController: findController)

    case let .bytes(dump):
      ScrollView([.horizontal, .vertical]) {
        HexDumpView(dump: dump)
      }
      .defaultScrollAnchor(.topLeading)
      .scrollBounceBehavior(.basedOnSize, axes: [.horizontal, .vertical])

    case .empty:
      PaneEmptyHint(text: "Empty payload")
    }
  }
}

nonisolated enum MessagePayload {
  case json(PreparedContent)
  case text(String)
  case bytes(HexDump)
  case empty

  static let shortLength = 16 * 1024

  init(_ message: WebSocketMessage) {
    if message.payload.isEmpty {
      self = .empty
    } else if let text = message.text {
      if let pretty = JSONPrettyPrinter.prettyPrint(message.payload) {
        self = .json(PreparedContent(prettyJSON: pretty))
      } else {
        self = .text(text)
      }
    } else {
      self = .bytes(HexDump(message.payload))
    }
  }

  @concurrent
  static func made(from message: WebSocketMessage) async -> sending MessagePayload? {
    guard !Task.isCancelled else { return nil }
    return MessagePayload(message)
  }

  var isText: Bool {
    switch self {
    case .json, .text: true
    case .bytes, .empty: false
    }
  }
}

@MainActor
private final class ShortMessagePayload {
  private var made: MessagePayload?

  func payload(of message: WebSocketMessage) -> MessagePayload? {
    let isShort = message.opcode != .text || message.payload.count <= MessagePayload.shortLength
    if made == nil, isShort {
      made = MessagePayload(message)
    }
    return made
  }
}
