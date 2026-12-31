import Foundation
import LensMCPProtocol
import LensMCPServer

@MainActor
@Observable
public final class MCPNetworkApproval {
  public enum Answer {
    case once
    case always
    case deny
  }

  public struct Prompt: Equatable {
    public struct Request: Equatable {
      public let host: String
      public let target: String
      public let appliesRules: Bool
      public let environment: String?
    }

    public enum Subject: Equatable {
      case request(Request)
      case systemProxy
    }

    public let client: String
    public let subject: Subject

    public init(client: String, host: String, request: String, appliesRules: Bool, environment: String? = nil) {
      self.client = client
      subject = .request(Request(host: host, target: request, appliesRules: appliesRules, environment: environment))
    }

    private init(client: String, subject: Subject) {
      self.client = client
      self.subject = subject
    }

    public static func systemProxy(client: String) -> Self {
      Self(client: client, subject: .systemProxy)
    }

    public var request: Request? {
      guard case let .request(request) = subject else { return nil }
      return request
    }

    public var offersAlways: Bool {
      request?.environment == nil
    }

    public var title: String {
      switch subject {
      case let .request(request): String(localized: "\(client) wants to send a request to \(request.host)")
      case .systemProxy: String(localized: "\(client) wants to turn on the system proxy")
      }
    }

    public var message: String {
      switch subject {
      case let .request(request):
        let detail = request.appliesRules
          ? String(localized: "Lens sends it through its proxy with this Space's rules, and captures the response.")
          : String(localized: "Lens sends it through its proxy without this Space's rules, and captures the response.")
        guard let environment = request.environment else { return request.target + "\n\n" + detail }
        let reason = String(localized: "It can change data in \(environment), which asks every time.")
        return [request.target, reason, detail].joined(separator: "\n\n")

      case .systemProxy:
        return String(localized: """
          This Mac's apps and browsers then go through Lens, and AI clients can read what Lens captures. To turn it \
          off again, use the System Proxy switch at the bottom of the sidebar.
          """)
      }
    }

    fileprivate var deniedAction: String {
      switch subject {
      case let .request(request): "sending this request to \(request.host.lowercased())"
      case .systemProxy: "turning on the system proxy"
      }
    }
  }

  public struct Presenter {
    public var present: @MainActor (Prompt, _ respond: @escaping @MainActor (Answer?) -> Void) -> Void
    public var dismiss: @MainActor () -> Void

    public init(
      present: @escaping @MainActor (Prompt, _ respond: @escaping @MainActor (Answer?) -> Void) -> Void,
      dismiss: @escaping @MainActor () -> Void,
    ) {
      self.present = present
      self.dismiss = dismiss
    }

    public static let none: Presenter = .init(present: { _, _ in }, dismiss: {
    })
  }

  private static let key = "mcp.approvedHosts"
  private static let systemProxyKey = "mcp.approvedSystemProxy"

  public private(set) var approvedHosts: [String]
  public private(set) var allowsSystemProxy: Bool
  public private(set) var pendingPrompt: Prompt?
  @ObservationIgnored private let defaults: UserDefaults
  @ObservationIgnored private let prompter: (@MainActor (Prompt) async -> Answer?)?
  @ObservationIgnored private let approvalTimeout: Duration
  @ObservationIgnored private let presenter: Presenter
  @ObservationIgnored private var pendingAnswer: CheckedContinuation<Answer?, Never>?
  @ObservationIgnored private var expiry: Task<Void, Never>?
  @ObservationIgnored public var onChange: (@MainActor () -> Void)?
  @ObservationIgnored private var isPrompting = false
  @ObservationIgnored private var waiting: [CheckedContinuation<Void, Never>] = []

  public init(
    defaults: UserDefaults,
    approvalTimeout: Duration = LensToolCatalog.networkApprovalWindow,
    presenter: Presenter = .none,
    prompter: (@MainActor (Prompt) async -> Answer?)? = nil,
  ) {
    self.presenter = presenter
    self.defaults = defaults
    self.approvalTimeout = approvalTimeout
    self.prompter = prompter
    approvedHosts = defaults.stringArray(forKey: Self.key) ?? []
    allowsSystemProxy = defaults.bool(forKey: Self.systemProxyKey)
  }

  public func reload() {
    defaults.synchronize()
    let stored = defaults.stringArray(forKey: Self.key) ?? []
    if stored != approvedHosts {
      approvedHosts = stored
    }
    let storedSystemProxy = defaults.bool(forKey: Self.systemProxyKey)
    if storedSystemProxy != allowsSystemProxy {
      allowsSystemProxy = storedSystemProxy
    }
  }

  private func isRemembered(_ prompt: Prompt) -> Bool {
    guard prompt.offersAlways else { return false }
    return switch prompt.subject {
    case let .request(request): approvedHosts.contains(request.host.lowercased())
    case .systemProxy: allowsSystemProxy
    }
  }

  private func remember(_ prompt: Prompt) {
    reload()
    switch prompt.subject {
    case let .request(request):
      let host = request.host.lowercased()
      if !approvedHosts.contains(host) {
        approvedHosts.append(host)
      }

    case .systemProxy:
      allowsSystemProxy = true
    }
    save()
    onChange?()
  }

  public func authorize(_ prompt: Prompt) async throws(ControlFailure) -> ReplayOutcome.Approval {
    reload()
    if isRemembered(prompt) {
      return .remembered
    }
    while isPrompting {
      await withCheckedContinuation { waiting.append($0) }
    }
    if isRemembered(prompt) {
      return .remembered
    }

    isPrompting = true
    let answer =
      if let prompter {
        await prompter(prompt)
      } else {
        await show(prompt)
      }
    isPrompting = false
    if !waiting.isEmpty {
      waiting.removeFirst().resume()
    }

    switch answer {
    case .once:
      return .once

    case .always:
      remember(prompt)
      return .always

    case .deny:
      throw ControlFailure("The user denied \(prompt.deniedAction).")

    case nil:
      throw ControlFailure(
        "Nobody approved \(prompt.deniedAction) within 60 seconds. "
          + "Ask the user to watch for Lens's prompt, then try again."
      )
    }
  }

  public func forgetAll() {
    approvedHosts = []
    allowsSystemProxy = false
    save()
    onChange?()
  }

  private func save() {
    defaults.set(approvedHosts, forKey: Self.key)
    defaults.set(allowsSystemProxy, forKey: Self.systemProxyKey)
    defaults.synchronize()
  }

  public func answer(_ answer: Answer?) {
    expiry?.cancel()
    expiry = nil
    presenter.dismiss()
    pendingPrompt = nil
    pendingAnswer?.resume(returning: answer)
    pendingAnswer = nil
  }

  private func show(_ prompt: Prompt) async -> Answer? {
    await withCheckedContinuation { continuation in
      pendingAnswer = continuation
      pendingPrompt = prompt
      presenter.present(prompt) { [weak self] answer in self?.answer(answer) }
      let timeout = approvalTimeout
      expiry = Task { [weak self] in
        try? await Task.sleep(for: timeout)
        guard !Task.isCancelled else { return }
        self?.answer(nil)
      }
    }
  }
}
