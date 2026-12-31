import ComposableArchitecture
import Foundation
import LensFoundation
import ProxyEngine
import RequestSenderClient
import SQLiteData
import WorkspaceStoreClient

@Reducer
public struct OAuthToken: Sendable {
  @ObservableState
  public struct State: Equatable, Sendable {
    public struct Asked: Equatable, Sendable {
      public var setting: RequestAuth.OAuth2
      public var spaceID: UUID

      public init(setting: RequestAuth.OAuth2, spaceID: UUID) {
        self.setting = setting
        self.spaceID = spaceID
      }
    }

    public enum Phase: Equatable, Sendable {
      case idle
      case loggingIn
      case asking
      case failed(String)
    }

    var asked: Asked?
    var transactionID: UUID?
    var isLoggingIn = false
    var failure: String?

    public init() {
    }

    public func phase(of asked: Asked) -> Phase {
      guard self.asked == asked else { return .idle }
      if transactionID != nil {
        return isLoggingIn ? .loggingIn : .asking
      }
      return failure.map(Phase.failed) ?? .idle
    }
  }

  public enum Action: Equatable, Sendable {
    case browserCameBack(transactionID: UUID)
    case cancelButtonTapped
    case finished(transactionID: UUID, failure: String?)
    case getTokenButtonTapped(State.Asked)
  }

  enum CancelID: Hashable {
    case asking(UUID)
  }

  static let loginLimit: Duration = .seconds(5 * 60)

  @Dependency(\.continuousClock) private var clock
  @Dependency(\.date) private var date
  @Dependency(\.oauthBrowser) private var browser
  @Dependency(\.requestSender) private var requestSender
  @Dependency(\.uuid) private var uuid
  @Dependency(\.withRandomNumberGenerator) private var withRandomNumberGenerator
  @Dependency(WorkspaceStoreClient.self) private var workspaceStore

  public init() {
  }

  public var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case let .browserCameBack(transactionID):
        guard state.transactionID == transactionID else { return .none }
        state.isLoggingIn = false
        return .none

      case .cancelButtonTapped:
        guard let id = state.transactionID else { return .none }
        state.transactionID = nil
        state.isLoggingIn = false
        return .cancel(id: CancelID.asking(id))

      case let .finished(transactionID, failure):
        guard state.transactionID == transactionID else { return .none }
        state.transactionID = nil
        state.isLoggingIn = false
        state.failure = failure
        return .none

      case let .getTokenButtonTapped(asked):
        guard state.asked != asked || state.transactionID == nil else { return .none }
        let earlier = state.transactionID.map { Effect<Action>.cancel(id: CancelID.asking($0)) } ?? .none
        let transactionID = uuid()
        state.asked = asked
        state.transactionID = transactionID
        state.isLoggingIn = asked.setting.grant == .authorizationCode
        state.failure = nil
        return .concatenate(earlier, ask(asked, transactionID: transactionID))
      }
    }
  }

  private func ask(_ asked: State.Asked, transactionID: UUID) -> Effect<Action> {
    .run { [date, requestSender, uuid, withRandomNumberGenerator, workspaceStore] send in
      @Dependency(\.defaultDatabase) var database
      var failure: String?
      do {
        try await workspaceStore.getToken(
          asked.setting,
          transactionID: transactionID,
          inSpace: asked.spaceID,
          database: database,
          at: { date.now.timeIntervalSinceReferenceDate },
          newID: { uuid() },
          random: { count in
            withRandomNumberGenerator { generator in
              Data((0 ..< count).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
            }
          },
          logIn: { login in
            let answer = try await logIn(login)
            await send(.browserCameBack(transactionID: transactionID))
            return answer
          },
          send: { await requestSender.send($0, true, $1) },
          response: { id in
            let response = await requestSender.response(id)
            return Task.isCancelled ? nil : response
          },
        )
      } catch {
        failure = error.localizedDescription
      }
      await send(.finished(transactionID: transactionID, failure: failure))
    }
    .cancellable(id: CancelID.asking(transactionID))
  }

  private func logIn(_ login: OAuth2Authorization) async throws -> String {
    try await withThrowingTaskGroup(of: String.self) { [browser, clock] group in
      group.addTask {
        try await browser.logIn(login.url, login.redirect) { login.accepts($0) }
      }
      group.addTask {
        try await clock.sleep(for: Self.loginLimit)
        throw OAuth2TokenError.timedOut
      }
      defer { group.cancelAll() }
      guard let answer = try await group.next() else { throw CancellationError() }
      return answer
    }
  }
}
