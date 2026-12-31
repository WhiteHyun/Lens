import AppKit
import DesignTokens
import FilterToggleUI
import ProxyEngine
import SearchFieldUI
import SwiftUI
import ThemeUI

public struct WebSocketMessagesView: View {
  let transaction: HttpTransaction

  public init(transaction: HttpTransaction) {
    self.transaction = transaction
  }

  static let barHeight: CGFloat = 36

  @State private var selectedMessageId: UUID?
  @State private var searchText: String = ""
  @State private var directionFilter: DirectionFilter = .all
  @State private var goneRow: UUID?
  @State private var follower: MessageListFollower = .init()
  @Environment(\.lensThemePalette) private var palette

  private var messages: [WebSocketMessage] {
    _ = transaction.bodiesLoaded
    return transaction.webSocketMessages
  }

  private var filteredMessages: [WebSocketMessage] {
    messages.filter { message in
      let matchesDirection =
        switch directionFilter {
        case .all: true
        case .sent: message.direction == .sent
        case .received: message.direction == .received
        }

      guard matchesDirection else { return false }

      if searchText.isEmpty {
        return true
      }
      if let text = message.text {
        return text.localizedCaseInsensitiveContains(searchText)
      }
      return message.opcode.rawValue.localizedCaseInsensitiveContains(searchText)
    }
  }

  private var selectedMessage: WebSocketMessage? {
    guard let selectedMessageId else { return nil }
    return messages.first { $0.id == selectedMessageId }
  }

  private var isWaiting: Bool {
    !transaction.bodiesLoaded && transaction.webSocketMessageCount > 0 && goneRow != transaction.id
  }

  public var body: some View {
    VStack(spacing: 0) {
      if !messages.isEmpty {
        HSplitView {
          messageList
            .frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity)

          messageDetail
            .frame(minWidth: 200, maxWidth: .infinity, maxHeight: .infinity)
        }
      } else if isWaiting {
        Color.clear
      } else {
        ContentUnavailableView(
          "No Messages",
          systemImage: "arrow.left.arrow.right",
          description: Text("WebSocket messages will appear here."),
        )
      }
    }
    .loadingBodies(of: transaction, gone: $goneRow)
  }

  private var messageList: some View {
    VStack(spacing: 0) {
      searchRow
      Divider()
      messageListContent
    }
    .onChange(of: searchText) { follower.rowsFiltered() }
    .onChange(of: directionFilter) { follower.rowsFiltered() }
  }

  private var searchRow: some View {
    HStack(spacing: AppLayout.Padding.sm) {
      LensSearchField(placeholder: "Search", text: $searchText, minWidth: 60, maxWidth: .infinity)
      directionChips
    }
    .padding(.horizontal, AppLayout.Padding.sm)
    .frame(height: Self.barHeight)
  }

  private var directionChips: some View {
    let sent = messages.count(where: { $0.direction == .sent })
    return HStack(spacing: AppLayout.Padding.xs) {
      directionChip(.all, label: String(localized: "All"))
      directionChip(.sent, label: String(localized: "Sent \(sent)"))
      directionChip(.received, label: String(localized: "Received \(messages.count - sent)"))
    }
    .monospacedDigit()
    .fixedSize()
  }

  private func directionChip(_ direction: DirectionFilter, label: String) -> some View {
    FilterToggleButton(
      label: label,
      identifier: "messages-\(direction.rawValue)",
      isSelected: directionFilter == direction,
      color: palette.fillAccent,
      isMonospaced: false,
    ) {
      directionFilter = direction
    }
    .accessibilityAddTraits(directionFilter == direction ? .isSelected : [])
  }

  @ViewBuilder
  private var messageListContent: some View {
    let messages = filteredMessages
    if messages.isEmpty {
      ContentUnavailableView(
        "No Results",
        systemImage: "magnifyingglass",
        description: Text("No messages match your filter."),
      )
      .frame(maxHeight: .infinity)
    } else {
      list(of: messages)
    }
  }

  private func list(of listed: [WebSocketMessage]) -> some View {
    List(listed, selection: $selectedMessageId) { message in
      WebSocketMessageRow(message: message)
        .background { MessageTableProbe(follower: follower) }
        .tag(message.id)
    }
    .listStyle(.inset)
    .onCommand(#selector(NSText.copy(_:)), perform: selectedMessageId == nil ? nil : { copySelectedMessage() })
    .contextMenu(forSelectionType: UUID.self) { ids in
      if let message = listed.first(where: { ids.contains($0.id) }) {
        Button("Copy Message") { TransactionCopyService.copyMessage(message) }
      }
    }
    .onChange(of: ListEnd(newest: messages.last?.id, listed: listed.last?.id)) { old, new in
      guard new.newest != old.newest, new.listed != old.listed else { return }
      guard let row = listed.lastIndex(where: { $0.id == old.listed }) else { return }
      DispatchQueue.main.async { follower.rowsAdded(after: row) }
    }
  }

  private func copySelectedMessage() {
    guard let selectedMessage else { return }
    TransactionCopyService.copyMessage(selectedMessage)
  }

  private var messageDetail: some View {
    ZStack {
      if let message = selectedMessage {
        WebSocketMessageView(message: message)
          .id(message.id)
          .transition(.identity)
      } else if filteredMessages.isEmpty {
        Color.clear
      } else {
        ContentUnavailableView(
          "Select a Message",
          systemImage: "text.bubble",
          description: Text("Select a WebSocket message to view its payload."),
        )
      }
    }
  }
}

private enum DirectionFilter: String {
  case all
  case sent
  case received
}

private struct ListEnd: Equatable {
  let newest: UUID?
  let listed: UUID?
}
