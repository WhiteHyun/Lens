import AlertUI
import AppFeature
import ButtonsUI
import ComposableArchitecture
import DesignTokens
import FoundationModels
import LensCoreKit
import LensFoundation
import MethodBadgeUI
import MotionUI
import ProxyEngine
import SwiftUI
import ToastUI
import TooltipUI
import TrafficFeature
import WorkspaceChromeUI

struct TrafficChatPane: View {
  @Environment(AppState.self) private var appState
  @Bindable var chat: TrafficChat
  @FocusState private var focused: Bool
  @State private var cardHasKeyboard = false
  @State private var confirmClear = false
  @State private var targeted = false
  @State private var flight: ChatFlight = .init()
  @State private var followed: End?
  @State private var scrolledByHand = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    GeometryReader { proxy in
      content(height: proxy.size.height)
    }
    .background(.tint.opacity(0.025))
    .clipped()
    .onAppear { focused = true }
    .onChange(of: chat.keyboardRequests) { focused = true }
    .onChange(of: focused || cardHasKeyboard) { _, hasKeyboard in chat.hasKeyboard = hasKeyboard }
    .onHover { chat.isUnderPointer = $0 }
    .onChange(of: chat.id) { flight.land() }
    .onChange(of: chat.pending?.id) { _, card in
      if card != nil {
        cardCame()
      }
    }
    .onDisappear {
      flight.land()
      chat.hasKeyboard = false
      chat.isUnderPointer = false
    }
    .onChange(of: chat.attachment?.id) { _, id in
      if id != nil, chat.pending == nil {
        focused = true
      }
    }
    .dropDestination(for: ChatRequestDrag.self) { items, _ in
      guard items.count == 1, let id = items.first?.id, appState.attachToChat(id) else { return false }
      focused = true
      return true
    } isTargeted: { targeted = $0 }
    .lensAlert(
      isPresented: $confirmClear,
      verbatimTitle: String(localized: "Clear chat history?"),
      message: { String(localized: "All conversations, drafts and automatic approvals in this Space will be cleared.") },
      primaryTitle: String(localized: "Clear"),
      primaryRole: .destructive,
      cancelTitle: String(localized: "Cancel"),
      onPrimary: { chat.reset(); focused = true },
    )
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("trafficChat")
  }

  private func content(height: CGFloat) -> some View {
    VStack(spacing: 0) {
      header
      ZStack {
        if chat.messages.isEmpty {
          welcome.transition(.opacity)
        } else {
          transcript.id(chat.id).transition(.opacity)
        }
      }
      .frame(minHeight: chat.pending == nil || height < 360 ? 0 : 64)
      .animation(.lensToggle.unlessReduced(reduceMotion), value: chat.messages.isEmpty)
      if let action = chat.pending {
        approval(action, compact: height < 360)
      } else {
        composer(compact: height < 360)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .overlay {
      ChatFlightView(flight: flight)
        .mask { Rectangle().padding(.top, WorkspaceTopBar.height) }
    }
    .coordinateSpace(.named(ChatFlight.space))
  }

  private var header: some View {
    HStack(spacing: 8) {
      ChatGrip()
      if chat.hasSteps {
        steps
      }
      Text("Chat").font(.appHeadline).foregroundStyle(.primary).fixedSize()
      Text(verbatim: "/").foregroundStyle(.tertiary)
      Text(verbatim: chat.messages.isEmpty ? String(localized: "New Chat") : chat.title)
        .lineLimit(1).font(.appBody).foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
      Menu {
        ForEach(chat.conversations) { conversation in
          Button {
            chat.open(conversation.id)
            focused = true
          } label: {
            Text(verbatim: conversation.title)
          }
        }
        Divider()
        Button("Delete This Chat", role: .destructive, action: deleteButtonTapped)
          .disabled(chat.messages.isEmpty && chat.draft.isEmpty)
        Button("Clear chat history…", role: .destructive) { confirmClear = true }
      } label: {
        Label("Chat history", systemImage: "clock.arrow.circlepath")
          .frame(height: 22)
          .contentShape(Rectangle())
      }
      .menuStyle(.button)
      .menuIndicator(.hidden)
      .fixedSize()
      .disabled(chat.isExecuting)
      .lensTooltip("Chat history")
      .accessibilityIdentifier("chatHistory")
      Button("New Chat", systemImage: "plus.bubble") {
        chat.startConversation()
        appState.attachOpenRequest()
        focused = true
      }
      .disabled(chat.isExecuting || chat.isBlank)
      .lensTooltip("New Chat", shortcut: "⇧⌘J")
      .accessibilityIdentifier("newChat")
      Divider().frame(height: 16)
      Button("Minimize chat", systemImage: "minus") { chat.isPresented = false }
        .lensTooltip("Minimize chat")
        .accessibilityIdentifier("minimizeChat")
      Button("Close chat", systemImage: "xmark") { chat.close() }
        .disabled(chat.isExecuting)
        .lensTooltip("Close chat")
        .accessibilityIdentifier("closeChat")
    }
    .labelStyle(.iconOnly)
    .buttonStyle(.plain)
    .foregroundStyle(.secondary)
    .padding(.horizontal, 14)
    .frame(height: WorkspaceTopBar.height)
  }

  private var steps: some View {
    HStack(spacing: 6) {
      Button("Back", systemImage: "chevron.left") {
        chat.goBack()
        focused = true
      }
      .disabled(chat.titleBehind == nil)
      .lensTooltip(chat.titleBehind.map { "Back to \($0)" } ?? "Back", shortcut: "⌘[")
      .accessibilityIdentifier("chatBack")
      Button("Forward", systemImage: "chevron.right") {
        chat.goForward()
        focused = true
      }
      .disabled(chat.titleAhead == nil)
      .lensTooltip(chat.titleAhead.map { "Forward to \($0)" } ?? "Forward", shortcut: "⌘]")
      .accessibilityIdentifier("chatForward")
    }
  }

  private var transcript: some View {
    ScrollViewReader { reader in
      ScrollView {
        VStack(alignment: .leading, spacing: 22) {
          ForEach(chat.messages) { message in
            bubble(message)
          }
          if chat.busy {
            ChatActivity(step: chat.step)
              .transition(.asymmetric(insertion: .identity, removal: .opacity.animation(.lensToggle.unlessReduced(reduceMotion))))
          }
          Color.clear.frame(height: 1).id("latest")
        }
        .frame(maxWidth: 660)
        .padding(.horizontal, 18)
        .padding(.top, 16)
      }
      .defaultScrollAnchor(.bottom, for: .initialOffset)
      .defaultScrollAnchor(followed == end ? .bottom : nil, for: .sizeChanges)
      .defaultScrollAnchor(.top, for: .alignment)
      .onAppear { followed = end }
      .onScrollPhaseChange { _, phase in
        if phase == .tracking || phase == .interacting {
          scrolledByHand = true
        }
      }
      .onChange(of: end) { endChanged(reader) }
      .task(id: end) { await endReached(reader) }
    }
  }

  private var welcome: some View {
    GeometryReader { proxy in
      ScrollView {
        VStack(spacing: 12) {
          ChatMark(height: 60, enter: true).padding(.bottom, 12)
          if let row = chat.attachment {
            Text("What would you like to check?").font(.title2.weight(.semibold))
            ChatAttachmentLabel(row: row).frame(maxWidth: 270)
          } else {
            Text("What should we look at?").font(.title2.weight(.semibold))
            Text("Ask about captured requests or create a one-time mock from a response.")
              .foregroundStyle(.secondary)
              .frame(maxWidth: 270)
          }
          if case .unavailable = SystemLanguageModel.default.availability {
            Text("Apple Intelligence is unavailable. Measurements and MCP actions still work.")
              .font(.appBody).foregroundStyle(.secondary)
              .frame(maxWidth: 300)
          }
          VStack(spacing: 8) {
            if let row = chat.attachment {
              suggestion(row.suggestion)
              Button("Mock once", systemImage: "square.3.layers.3d") { request(.mockOnce) }
                .buttonStyle(.lensQuiet)
                .allowsWindowActivationEvents(false)
            } else {
              suggestion(String(localized: "Which errors should I check first?"))
              suggestion(String(localized: "Are any requests repeated?"))
              suggestion(String(localized: "How does P95 compare to the median?"))
            }
          }
          .padding(.top, 8)
        }
        .multilineTextAlignment(.center)
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: proxy.size.height)
      }
    }
  }

  private func suggestion(_ question: String) -> some View {
    Button {
      chat.draft = question
      send(suggested: true)
    } label: {
      Label { Text(verbatim: question) } icon: { Image(systemName: "arrow.up.right") }
    }
    .buttonStyle(.lensQuiet)
    .allowsWindowActivationEvents(false)
    .disabled(!chat.draft.isEmpty)
  }

  private struct End: Equatable {
    let message: UUID?
    let card: UUID?
  }

  private var end: End {
    End(message: chat.messages.last?.id, card: chat.pending?.id)
  }

  private func endChanged(_ reader: ScrollViewProxy) {
    scrolledByHand = false
    withAnimation(.lensSmooth.unlessReduced(reduceMotion)) { reader.scrollTo("latest", anchor: .bottom) }
  }

  private func endReached(_ reader: ScrollViewProxy) async {
    guard followed != end else { return }
    try? await Task.sleep(for: .milliseconds(30))
    guard !Task.isCancelled else { return }
    if !scrolledByHand {
      withAnimation(.lensSmooth.unlessReduced(reduceMotion)) { reader.scrollTo("latest", anchor: .bottom) }
    }
    try? await Task.sleep(for: .milliseconds(700))
    guard !Task.isCancelled else { return }
    followed = end
    if !scrolledByHand {
      withAnimation(.lensToggle.unlessReduced(reduceMotion)) { reader.scrollTo("latest", anchor: .bottom) }
    }
  }

  @ViewBuilder
  private func bubble(_ message: TrafficChat.Message) -> some View {
    if message.isUser {
      ChatQuestionBubble(message: message)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(ChatFlight.space)) } action: {
          flight.bubbleMoved(message.id, to: $0)
        }
        .opacity(flight.question?.id == message.id ? 0 : 1)
        .padding(.leading, 28)
        .frame(maxWidth: .infinity, alignment: .trailing)
    } else {
      HStack(alignment: .top, spacing: 12) {
        ChatMark(enter: message.id == chat.messages.last?.id)
        VStack(alignment: .leading, spacing: 10) {
          if let work = message.work {
            ChatWorkLine(work: work) { followed = nil } resized: { followed = end }
          }
          if let result = message.outcome, result.succeeded {
            if message.automatic {
              Label("Automatically approved", systemImage: "checkmark.shield")
                .font(.appCaption).foregroundStyle(.secondary)
            }
            Label { Text(verbatim: result.text) } icon: { Image(systemName: "checkmark") }
              .foregroundStyle(.green)
            if let rule = result.ruleID {
              Button("Open Rule", systemImage: "arrow.up.right") { appState.showRule(rule) }
                .buttonStyle(.plain).foregroundStyle(.tint)
            }
          } else {
            Text(verbatim: message.text).lineSpacing(3).textSelection(.enabled)
          }
          if let evidence = message.measurements {
            ChatEvidence(evidence: evidence, attach: attach)
          }
          if let findings = message.findings {
            ChatFindingsView(findings: findings, attach: attach)
          }
          if let row = message.reference, message.outcome?.succeeded == true {
            Button {
              AppTelemetry.track(.referenceOpened)
              appState.showInTraffic(row.id)
            } label: {
              ChatRoute(target: row, includeNumber: false).clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .disabled(appState.trafficMirror.transaction(byId: row.id) == nil)
          }
          answerActions(message)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .fixedSize(horizontal: false, vertical: true)
      .transition(answerTransition)
    }
  }

  private var answerTransition: AnyTransition {
    reduceMotion ? .identity : .offset(y: 14).combined(with: .opacity).animation(.lensFade)
  }

  private func approval(_ action: ChatProposal, compact: Bool) -> some View {
    let card = ChatApprovalCard(chat: chat, action: action, mcp: appState.mcp)
    return ViewThatFits(in: .vertical) {
      card
      ScrollView { card }.scrollBounceBehavior(.basedOnSize)
    }
    .padding(.horizontal, 14)
    .padding(.bottom, compact ? 6 : 14)
    .layoutPriority(1)
    .standsInForMessageField(takesKeyboard: chat.owesKeyboard, requests: chat.keyboardRequests) { cardHasKeyboard = $0 }
    .onDisappear { cardHasKeyboard = false }
    .id(action.id)
    .transition(fieldTransition)
  }

  private func answerActions(_ message: TrafficChat.Message) -> some View {
    HStack(spacing: 14) {
      if
        let row = message.reference ?? message.measurements?.references.first,
        (message.measurements?.references.count ?? 0) <= 1,
        message.id == chat.messages.last?.id, !chat.busy, chat.pending == nil {
        Button("Mock once", systemImage: "square.3.layers.3d") {
          attach(row)
          request(.mockOnce)
        }
        .foregroundStyle(.tint)
        .allowsWindowActivationEvents(false)
        .disabled(appState.trafficMirror.transaction(byId: row.id) == nil)
      }
      if let evidence = message.measurements {
        if evidence.showsRecentErrors, !evidence.references.isEmpty, !appState.isSessionInFront {
          Button("Show errors only", systemImage: "line.3.horizontal.decrease") {
            appState.selectedSidebarSection = .allTraffic
            var filter = appState.appStore.traffic.filter
            filter.scope = .errors
            appState.appStore.send(.traffic(.binding(.set(\.filter, filter))))
          }
          .lensTooltip("Show errors only")
        }
        CopyButton("Copy answer") { message.text }
          .lensTooltip("Copy answer")
          .labelStyle(.iconOnly)
      }
    }
    .buttonStyle(.plain)
    .foregroundStyle(.secondary)
    .font(.appBody)
  }

  private func composer(compact: Bool) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      if let grant = chat.permission {
        ChatPermissionBar(chat: chat, permission: grant)
      }
      if chat.draft.count > 1000 {
        Text("Use up to 1,000 characters.").foregroundStyle(.red)
      }
      VStack(alignment: .leading, spacing: 6) {
        if let target = chat.attachment, chat.pending == nil, !compact {
          Button { chat.removeAttachment() } label: {
            HStack(spacing: 8) {
              ChatAttachmentLabel(row: target)
              Image(systemName: "xmark").font(.appCaption)
            }
          }
          .buttonStyle(.lensQuiet)
          .disabled(chat.busy)
          .lensTooltip("Remove attached request")
          .accessibilityIdentifier("removeChatAttachment")
        }
        HStack(alignment: .bottom, spacing: 10) {
          actions
          TextField("Ask Lens…", text: $chat.draft, axis: .vertical)
            .textFieldStyle(.plain)
            .lineLimit(1 ... (compact ? 1 : 4))
            .focused($focused)
            .task { fieldAppeared() }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(ChatFlight.space)) } action: { flight.field = $0 }
            .padding(.vertical, 6)
            .onKeyPress(keys: [.return, "\u{3}"], action: returnPressed)
            .onSubmit(composedTextSubmitted)
            .accessibilityIdentifier("chatInput")
          if chat.isThinking {
            Button("Stop", systemImage: "stop.fill") { chat.stop() }
              .labelStyle(.iconOnly).buttonStyle(.lensQuiet)
              .allowsWindowActivationEvents(false)
          } else {
            Button("Send", systemImage: "arrow.up") { send() }
              .labelStyle(.iconOnly).buttonStyle(.lensPrimary)
              .disabled(!chat.canSend).accessibilityIdentifier("sendChatMessage")
              .allowsWindowActivationEvents(false)
          }
        }
      }
      .padding(10)
      .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 18))
      .overlay(RoundedRectangle(cornerRadius: 18)
        .strokeBorder(targeted ? Color.accentColor : Color.primary.opacity(focused ? 0.2 : 0.08), lineWidth: targeted ? 2 : 1))
      HStack {
        scope
        Spacer(minLength: 4)
        Label("On this Mac", systemImage: "lock")
          .font(.appCaption)
          .foregroundStyle(.secondary)
          .lensTooltip("Questions and measurements stay on this Mac. Chats are cleared when you quit Lens.")
      }
      .padding(.horizontal, 4)
    }
    .padding(.horizontal, 14)
    .padding(.bottom, compact ? 6 : 14)
    .transition(fieldTransition)
  }

  private var fieldTransition: AnyTransition {
    .opacity.animation(.lensToggle.unlessReduced(reduceMotion))
  }

  private var scope: some View {
    Menu {
      scopeOptions
    } label: {
      HStack(spacing: AppLayout.Padding.xs) {
        if let target = chat.attachment {
          Label("#\(target.number)", systemImage: "paperclip")
        } else {
          Label("Live capture · \(appState.trafficMirror.transactions.count)", systemImage: "waveform.path.ecg")
        }
        Image(systemName: "chevron.down").font(.appBadge)
      }
      .foregroundStyle(.secondary)
      .padding(.vertical, AppLayout.Padding.xxs)
      .contentShape(Rectangle())
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .menuIndicator(.hidden)
    .font(.appCaption)
    .fixedSize()
    .disabled(chat.busy || chat.pending != nil)
  }

  @ViewBuilder
  private var scopeOptions: some View {
    Button("Live capture", systemImage: "waveform.path.ecg") { chat.removeAttachment() }
    if
      let row = appState.selectedTransaction, appState.selectedSidebarSection.trafficPage != nil,
      !row.isUninspectedTunnel, row.connectionState == .completed {
      Button("Attach #\(row.sequenceNumber)", systemImage: "paperclip") { attach(ChatAttachment(row)) }
    }
    if chat.attachment != nil {
      Button("Remove attached request", systemImage: "xmark") { chat.removeAttachment() }
    }
  }

  private var actions: some View {
    Menu {
      scopeOptions
      Divider()
      ForEach(ChatIntent.allCases.filter { $0 != .answer }, id: \.self) { intent in
        let action = ChatProposal(intent: intent, space: appState.activeSpaceId, attachment: chat.attachment)
        Button(action.title) { request(intent) }
      }
    } label: {
      Label("Attach or run an MCP action", systemImage: "plus")
        .labelStyle(.iconOnly)
        .foregroundStyle(.secondary)
        .frame(width: 22, height: 28)
        .contentShape(Rectangle())
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .menuIndicator(.hidden)
    .fixedSize()
    .disabled(chat.busy || chat.pending != nil)
    .accessibilityIdentifier("chatActions")
  }

  private func deleteButtonTapped() {
    let space = appState.activeSpaceId
    guard let deleted = chat.deleteConversation() else { return }
    focused = true
    ToastCenter.shared.show(
      String(localized: "Deleted “\(deleted.title)”"),
      action: String(localized: "Undo"),
    ) { [appState, chat] in
      guard appState.activeSpaceId == space else { return }
      chat.restore(deleted)
    }
  }

  private func attach(_ target: ChatAttachment) {
    guard !chat.busy, chat.pending == nil else { return }
    chat.attachment = target
    focused = true
  }

  private func request(_ intent: ChatIntent) {
    let last = lastQuestion?.id
    chat.request(intent, space: appState.activeSpaceId, execute: appState.executeChatProposal)
    questionAsked(after: last)
  }

  private var lastQuestion: TrafficChat.Message? {
    chat.messages.last(where: \.isUser)
  }

  private func questionAsked(after last: UUID?) {
    guard !reduceMotion, let question = lastQuestion, question.id != last else { return }
    flight.begin(question)
  }

  private func fieldAppeared() {
    guard chat.owesKeyboard else { return }
    focused = true
  }

  private func cardCame() {
    guard chat.owesKeyboard else { return }
    (appState.mainWindow?.firstResponder as? NSTextView)?.unmarkText()
  }

  private func returnPressed(_ press: KeyPress) -> KeyPress.Result {
    let modifiers = press.modifiers.intersection([.command, .option, .control, .shift])
    guard modifiers != .shift else { return .handled }
    guard modifiers.isEmpty, !appState.pageKeyboard.isComposing else { return .ignored }
    send()
    return .handled
  }

  private func composedTextSubmitted() {
    send()
    guard !chat.draft.isEmpty else { return }
    Task { (appState.mainWindow?.firstResponder as? NSTextView)?.moveToEndOfDocument(nil) }
  }

  private func send(suggested: Bool = false) {
    let last = lastQuestion?.id
    chat.send(
      space: appState.activeSpaceId,
      suggested: suggested,
      read: appState.chatMeasurements,
      find: appState.chatFindings,
      execute: appState.executeChatProposal,
    )
    questionAsked(after: last)
    focused = true
  }
}
