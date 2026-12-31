import Foundation
import FoundationModels
import Observation
import ProxyEngine

@Observable
@MainActor
final class TrafficChat {
  struct Message: Identifiable {
    let id: UUID = .init()
    let text: String
    var isUser = false
    var requestNumber: Int?
    var measurements: ChatMeasurements?
    var findings: ChatFindings?
    var asksWhatToFind = false
    var reference: ChatAttachment?
    var outcome: ChatOutcome?
    var automatic = false
    var work: ChatWork?
  }

  typealias Execute = @MainActor (ChatProposal) async -> ChatOutcome
  typealias Find = @MainActor (ChatSearch, ChatAttachment?) async -> ChatSearchOutcome

  struct Conversation: Identifiable {
    static let titleLength = 40

    var id: UUID = .init()
    var messages: [Message] = []
    var draft = ""
    var attachment: ChatAttachment?

    var title: String {
      let text = (messages.first?.text ?? draft).split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
      guard !text.isEmpty else { return String(localized: "New Chat") }
      return text.count > Self.titleLength ? "\(text.prefix(Self.titleLength))…" : text
    }

    var isBlank: Bool {
      messages.isEmpty && draft.isEmpty
    }
  }

  private struct Shelf {
    var conversations: [Conversation]
    var current: Conversation
    var history: PageHistory<UUID>
  }

  private struct Removal: Hashable {
    let chat: UUID
    let request: UUID
  }

  static let limit = 20

  private(set) var id: UUID = .init()
  private(set) var conversations: [Conversation] = []
  private(set) var history: PageHistory<UUID> = .init()
  @ObservationIgnored private var shelves: [UUID: Shelf] = [:]
  private(set) var permission: ChatMockPermission?
  var isPresented = false {
    didSet {
      if isPresented, !oldValue {
        AppTelemetry.track(.chatOpened)
        owesKeyboard = true
      }
    }
  }

  var hasKeyboard = false {
    didSet {
      if hasKeyboard {
        owesKeyboard = false
      }
    }
  }

  @ObservationIgnored var isUnderPointer = false
  private(set) var keyboardRequests = 0

  var swapped = false
  func swapPanes() {
    swapped.toggle()
  }

  var draft = ""
  var attachment: ChatAttachment?
  @ObservationIgnored private var removals: Set<Removal> = []
  private(set) var messages: [Message] = []
  private(set) var pending: ChatProposal? {
    didSet {
      if (oldValue == nil) != (pending == nil) {
        owesKeyboard = hasKeyboard
      }
    }
  }

  @ObservationIgnored private(set) var owesKeyboard = false
  private var executing: Set<UUID> = []
  private(set) var isThinking = false
  private var steps: [ChatStep] = []
  @ObservationIgnored private var grantRevision = 0
  @ObservationIgnored private var task: Task<Void, Never>?

  var isExecuting: Bool {
    executing.contains(id)
  }

  var busy: Bool {
    isThinking || isExecuting
  }

  var step: ChatStep? {
    isExecuting ? .running : steps.last
  }

  var canSend: Bool {
    !busy && pending == nil && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && draft.count <= 1000
  }

  func send(
    space: UUID,
    suggested: Bool = false,
    read: @escaping @MainActor (ChatAttachment?) async -> ChatMeasurements?,
    find: Find? = nil,
    execute: Execute? = nil,
    respond: @escaping @MainActor (String) async throws -> TrafficChatReply = TrafficChatModel.respond,
  ) {
    guard canSend else { return }
    let question = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    let attached = attachment
    let start = ContinuousClock.now
    AppTelemetry.track(.message(attached: attached != nil, suggested: suggested))
    let history = recentHistory
    let request = ChatQuestion(
      question,
      previous: messages.last { $0.findings != nil }?.findings?.search,
      answersUnclear: messages.last?.asksWhatToFind == true,
    )
    messages.append(Message(text: question, isUser: true, requestNumber: attached?.number, reference: attached))
    draft = ""
    steps = []
    isThinking = true
    task = Task {
      var result = ProductEvent.Response.cancelled
      defer {
        AppTelemetry.track(.response(result, since: start))
        if !Task.isCancelled, isThinking {
          isThinking = false; task = nil
        }
      }
      if let find, request != .other {
        result = await answer(request, attached: attached, since: start, find: find)
        return
      }
      steps.append(.reading(attached?.number))
      let evidence = await read(attached)
      guard !Task.isCancelled else { return }
      guard var evidence else {
        result = .missingAttachment
        dropAttachment()
        return
      }
      if !ChatQuestion.isAboutErrors(question) {
        evidence.leaveOutRecentErrors()
      }
      let scope = attached == nil ? "live capture" : "attached request"
      let prompt = """
        Previous turns:
        \(history)
        Current scope: \(scope). \(evidence.details)
        User: \(question)
        """
      steps.append(.writing)
      do {
        let reply = try await respond(prompt)
        guard !Task.isCancelled else { return }
        if reply.intent != .answer {
          isThinking = false
          task = nil
          result = .proposal
          propose(reply.intent, space: space, target: attached, execute: Self.explicitMock(question) ? execute : nil)
          return
        }
        let answer = reply.answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answer.isEmpty else { throw ChatError.empty }
        result = .answer
        messages.append(Message(text: answer, measurements: evidence, work: work(since: start)))
      } catch {
        guard !Task.isCancelled else { return }
        result = .fallback
        steps.removeAll { $0 == .writing }
        let fallback =
          String(localized: "On-device AI couldn’t answer. You can still review the measurements or choose an MCP action.")
        messages.append(Message(text: fallback, measurements: evidence, work: work(since: start)))
      }
    }
  }

  private func answer(
    _ request: ChatQuestion,
    attached: ChatAttachment?,
    since start: ContinuousClock.Instant,
    find: Find,
  ) async -> ProductEvent.Response {
    guard case let .find(search) = request else {
      messages.append(Message(
        text: String(
          localized: "What should Lens look for? Include text from the request or response, an ID, or a JSON field and its value."
        ),
        asksWhatToFind: true,
      ))
      return .answer
    }
    steps.append(attached.map { .reading($0.number) } ?? .searching)
    let outcome = await find(search, attached)
    guard !Task.isCancelled else { return .cancelled }
    switch outcome {
    case let .searched(findings):
      messages.append(Message(text: findings.headline, findings: findings, work: work(since: start)))
      return .answer

    case .attachmentMissing:
      dropAttachment()
      return .missingAttachment

    case .unanswered:
      messages.append(Message(text: String(localized: "The search didn’t finish. Try again.")))
      return .fallback
    }
  }

  private func work(since start: ContinuousClock.Instant) -> ChatWork? {
    ChatWork(steps: steps, time: start.duration(to: .now))
  }

  private func dropAttachment() {
    attachment = nil
    messages.append(Message(text: String(localized: "The attached request is no longer available.")))
  }

  func request(_ intent: ChatIntent, space: UUID, execute: Execute? = nil) {
    guard !busy, pending == nil, intent != .answer else { return }
    let action = ChatProposal(intent: intent, space: space, attachment: attachment)
    messages.append(Message(text: action.title, isUser: true, requestNumber: attachment?.number, reference: attachment))
    propose(intent, space: space, target: attachment, execute: execute)
  }

  private static func explicitMock(_ question: String) -> Bool {
    let request = question.lowercased().filter { !$0.isWhitespace }
      .trimmingCharacters(in: CharacterSet(charactersIn: ".!"))
    return request
      .wholeMatch(
        of: /(?:그럼)?(?:이응답|첨부한응답|이요청)?(?:으로|을|만)?(?:한번만|한번|1회)?모킹해(?:줘|줘요|주세요)|(?:please)?mock(?:this|theattached)(?:response|request)?(?:once)?/
      ) !=
      nil
  }

  private func propose(_ intent: ChatIntent, space: UUID, target: ChatAttachment?, execute: Execute?) {
    let action = ChatProposal(intent: intent, space: space, attachment: target)
    if action.change == nil {
      messages.append(Message(text: String(localized: "Select a finished request in Traffic and attach it first.")))
      return
    }
    AppTelemetry.track(.requested(intent))
    pending = action
    if let execute, permission?.allows(action) == true {
      approve(action.id, mode: .automatic, execute: execute)
    }
  }

  func approve(_ proposal: UUID, continuing: Bool = false, execute: @escaping Execute) {
    approve(proposal, mode: continuing ? .continuing : .once, execute: execute)
  }

  private func approve(_ proposal: UUID, mode: ProductEvent.Decision, execute: @escaping Execute) {
    guard let action = pending, action.id == proposal, !busy else { return }
    if mode == .continuing, action.permission == nil {
      return
    }
    pending = nil
    let chat = id
    executing.insert(chat)
    let revision = grantRevision
    Task {
      guard executing.contains(chat) else { return }
      if mode == .automatic, permission?.allows(action) != true {
        executing.remove(chat)
        if chat == id {
          pending = action
        } else {
          deliver(Self.nothingRun, to: chat)
        }
        return
      }
      AppTelemetry.track(.decided(action.intent, mode))
      let result = await execute(action)
      AppTelemetry.track(.executed(action.intent, success: result.succeeded))
      guard executing.remove(chat) != nil else { return }
      if mode == .continuing, result.succeeded, revision == grantRevision {
        permission = action.permission
      } else if mode == .automatic, !result.succeeded, chat == id {
        revoke()
      }
      deliver(Message(
        text: result.text,
        reference: action.intent == .mockOnce ? action.attachment : nil,
        outcome: result,
        automatic: mode == .automatic,
      ), to: chat)
    }
  }

  private func deliver(_ message: Message, to chat: UUID) {
    if chat == id {
      messages.append(message)
    } else if let space = shelves.first(where: { $0.value.current.id == chat })?.key {
      shelves[space]?.current.messages.append(message)
    }
  }

  private static var nothingRun: Message {
    Message(text: String(localized: "Cancelled. Nothing was run."))
  }

  func revoke() {
    grantRevision &+= 1
    permission = nil
  }

  func removeAttachment() {
    guard let request = attachment?.id else { return }
    removals.insert(Removal(chat: id, request: request))
    attachment = nil
  }

  func wantsOpenRequest(_ request: UUID, in capture: TrafficStore) -> Bool {
    let hasRequest = attachment.map { capture.transaction(byId: $0.id) != nil } ?? false
    return current.isBlank && !hasRequest && !removals.contains(Removal(chat: id, request: request))
  }

  private var current: Conversation {
    get { Conversation(id: id, messages: messages, draft: draft, attachment: attachment) }
    set {
      id = newValue.id
      messages = newValue.messages
      draft = newValue.draft
      attachment = newValue.attachment
    }
  }

  var title: String {
    current.title
  }

  var isBlank: Bool {
    current.isBlank && attachment == nil
  }

  func startConversation() {
    guard !isExecuting, !isBlank else { return }
    go(to: Conversation())
  }

  func open(_ conversation: UUID) {
    guard !isExecuting, let next = conversations.first(where: { $0.id == conversation }) else { return }
    go(to: next)
  }

  func close() {
    guard !isExecuting else { return }
    startConversation()
    isPresented = false
  }

  func present() {
    isPresented = true
    keyboardRequests += 1
  }

  private func go(to next: Conversation) {
    let last = id
    show(next)
    history.left(last)
    if !conversations.contains(where: { $0.id == last }) {
      history.remove(last, from: id)
    }
  }

  private func show(_ next: Conversation) {
    settle()
    conversations.removeAll { $0.id == next.id }
    if !current.isBlank {
      conversations.insert(current, at: 0)
    }
    current = next
    while conversations.count > Self.limit {
      history.remove(conversations.removeLast().id, from: id)
    }
  }

  private func settle() {
    if isThinking {
      stop()
    }
    if pending != nil {
      decline()
    }
    revoke()
  }

  var hasSteps: Bool {
    !history.back.isEmpty || !history.forward.isEmpty
  }

  var titleBehind: String? {
    isExecuting ? nil : history.back.last.map(title(of:))
  }

  var titleAhead: String? {
    isExecuting ? nil : history.forward.last.map(title(of:))
  }

  func goBack() {
    step { $0.goBack(from: $1) }
  }

  func goForward() {
    step { $0.goForward(from: $1) }
  }

  private func step(_ step: (inout PageHistory<UUID>, UUID) -> UUID?) {
    guard !isExecuting, let next = step(&history, id) else { return }
    show(conversation(next))
  }

  private func conversation(_ id: UUID) -> Conversation {
    conversations.first { $0.id == id } ?? Conversation(id: id)
  }

  private func title(of id: UUID) -> String {
    conversation(id).title
  }

  func deleteConversation() -> Conversation? {
    guard !isExecuting, !current.isBlank else { return nil }
    settle()
    let gone = current
    current = Conversation()
    history.remove(gone.id, from: id)
    return gone
  }

  func restore(_ deleted: Conversation) {
    guard !isExecuting, deleted.id != id, !conversations.contains(where: { $0.id == deleted.id }) else { return }
    go(to: deleted)
  }

  func spaceChanged(from last: UUID, to next: UUID, spaces: [UUID]) {
    settle()
    shelves[last] = Shelf(conversations: conversations, current: current, history: history)
    let shelf = shelves.removeValue(forKey: next)
    conversations = shelf?.conversations ?? []
    current = shelf?.current ?? Conversation()
    history = shelf?.history ?? PageHistory()
    shelves = shelves.filter { spaces.contains($0.key) }
  }

  func decline() {
    guard let action = pending else { return }
    AppTelemetry.track(.decided(action.intent, .declined))
    pending = nil
    messages.append(Self.nothingRun)
  }

  func stop() {
    guard isThinking else { return }
    task?.cancel()
    task = nil
    isThinking = false
    messages.append(Message(text: String(localized: "Stopped generating.")))
  }

  func reset() {
    revoke()
    task?.cancel()
    task = nil
    isThinking = false
    executing.remove(id)
    pending = nil
    conversations = []
    current = Conversation()
    history = PageHistory()
  }

  private var recentHistory: String {
    messages.suffix(6).map { message in
      let author = message.isUser ? "User" : "Lens"
      let stats = message.measurements.map { " [\($0.counts)]" } ?? ""
      return "\(author): \(message.text.prefix(240))\(stats)"
    }.joined(separator: "\n")
  }

  private enum ChatError: Error { case empty }
}
