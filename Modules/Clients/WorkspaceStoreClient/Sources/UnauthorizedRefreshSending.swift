import Foundation
import LensDatabase
import LensFoundation
import ProxyEngine
import SQLiteData

public struct RefreshPlan: Equatable, Sendable {
  public enum Source: Equatable, Sendable {
    case request(id: UUID, name: String, login: Login?)
    case token(RequestAuth.OAuth2, spaceID: UUID?)
  }

  public let source: Source
  public let environmentID: UUID?
  public let seen: Int

  public struct Login: Equatable, Sendable {
    public let requestID: UUID
    public let requestName: String

    public init(requestID: UUID, requestName: String) {
      self.requestID = requestID
      self.requestName = requestName
    }
  }

  public init(source: Source, environmentID: UUID?, seen: Int) {
    self.source = source
    self.environmentID = environmentID
    self.seen = seen
  }

  public var requestID: UUID? {
    guard case let .request(id, _, _) = source else { return nil }
    return id
  }

  public var gateKey: RefreshGate.Key {
    RefreshGate.Key(source: source.gateSource, environmentID: environmentID)
  }

  public func report(first: UUID, run: RefreshRun) -> RefreshReport {
    RefreshReport(
      requestID: requestID,
      requestName: source.name,
      firstTransactionID: first,
      refreshTransactionID: run.transactionID,
      login: run.login,
      outcome: run.stop ?? .unchanged,
    )
  }
}

extension RefreshPlan.Source {
  fileprivate var gateSource: RefreshGate.Key.Source {
    switch self {
    case let .request(id, _, _): .request(id)
    case let .token(setting, spaceID): .token(setting, spaceID: spaceID)
    }
  }

  fileprivate var name: String {
    switch self {
    case let .request(_, name, _): name
    case .token: OAuth2Token.requestName
    }
  }
}

public struct RefreshRun: Equatable, Sendable {
  public var transactionID: UUID?
  public var login: RefreshReport.Login?
  public var stop: RefreshReport.Outcome?
  public var englishFailure: String?

  public init(
    transactionID: UUID? = nil,
    login: RefreshReport.Login? = nil,
    stop: RefreshReport.Outcome? = nil,
    englishFailure: String? = nil,
  ) {
    self.transactionID = transactionID
    self.login = login
    self.stop = stop
    self.englishFailure = englishFailure
  }
}

public struct RefreshedSend: Equatable, Sendable {
  public var transactionID: UUID
  public var failure: String?
  public var refresh: RefreshReport?

  public init(transactionID: UUID, failure: String? = nil, refresh: RefreshReport? = nil) {
    self.transactionID = transactionID
    self.failure = failure
    self.refresh = refresh
  }
}

extension WorkspaceStoreClient {
  public static func refreshPlan(
    forSavedRequest requestID: UUID?,
    inCollection collectionID: UUID?,
    ofSpace spaceID: UUID?,
    environment environmentID: UUID?,
    auth: RequestAuth?,
    database: any DatabaseReader,
    gate: RefreshGate = .shared,
  ) async -> RefreshPlan? {
    var source: RefreshPlan.Source?
    if requestID != nil || (collectionID != nil && spaceID != nil) {
      let named = try? await database.read { db -> CollectionRefreshStore.Named? in
        if let requestID {
          return try CollectionRefreshStore.refresh(bySavedRequest: requestID, db: db)
        }
        guard let collectionID, let spaceID else { return nil }
        return try CollectionRefreshStore.refresh(forRequest: nil, inCollection: collectionID, ofSpace: spaceID, db: db)
      }
      source = (named ?? nil).map { named in
        .request(
          id: named.target.requestID,
          name: named.name,
          login: named.target.loginID.flatMap { id in
            named.loginName.map { RefreshPlan.Login(requestID: id, requestName: $0) }
          },
        )
      }
    }
    if source == nil, case let .oauth2(setting)? = auth, setting.isComplete, let spaceID {
      source = .token(setting, spaceID: spaceID)
    }
    guard let source else { return nil }
    let key = RefreshGate.Key(source: source.gateSource, environmentID: environmentID)
    return await RefreshPlan(source: source, environmentID: environmentID, seen: gate.generation(of: key))
  }

  public func refresh(
    _ plan: RefreshPlan,
    after firstID: UUID,
    inSpace spaceID: UUID?,
    database: any DatabaseReader,
    gate: RefreshGate = .shared,
    at time: Double,
    newID: () -> UUID,
    send: (RepeatableRequest, UUID) async -> String?,
    response: (UUID) async -> CapturedResponse?,
    approve: (RepeatableRequest) async -> Bool = { _ in true },
  ) async -> RefreshRun? {
    guard await UnauthorizedRefresh.isUnauthorized(response(firstID)) else { return nil }
    guard await gate.begin(plan.gateKey, seen: plan.seen) == .run else { return RefreshRun() }
    let run = await runRefresh(
      plan,
      inSpace: spaceID,
      database: database,
      at: time,
      newID: newID,
      send: send,
      response: response,
      approve: approve,
    )
    if Task.isCancelled, !run.isAnswered {
      await gate.handOver(plan.gateKey)
    } else {
      await gate.end(plan.gateKey)
    }
    return run.value
  }

  private func runRefresh(
    _ plan: RefreshPlan,
    inSpace spaceID: UUID?,
    database: any DatabaseReader,
    at time: Double,
    newID: () -> UUID,
    send: (RepeatableRequest, UUID) async -> String?,
    response: (UUID) async -> CapturedResponse?,
    approve: (RepeatableRequest) async -> Bool,
  ) async -> (value: RefreshRun, isAnswered: Bool) {
    let values = await Self.variableValues(inSpace: spaceID, environment: plan.environmentID, database: database)
    guard case let .request(requestID, _, login) = plan.source else {
      let run = await sendForToken(
        plan,
        values: values,
        at: time,
        newID: newID,
        send: send,
        response: response,
        approve: approve,
      )
      return (run, run.stop == nil)
    }
    let refreshed = await sendForValues(
      requestID,
      values: values,
      inSpace: spaceID,
      environment: plan.environmentID,
      database: database,
      at: time,
      newID: newID,
      send: send,
      response: response,
      approve: approve,
    )
    let run = refreshed.run
    guard let login, refreshed.broughtNothing else { return (run, run.stop == nil) }
    guard !Task.isCancelled else { return (run, false) }
    let loggedIn = await sendForValues(
      login.requestID,
      values: values,
      inSpace: spaceID,
      environment: plan.environmentID,
      database: database,
      at: time,
      newID: newID,
      send: send,
      response: response,
      approve: approve,
    ).run
    return (
      RefreshRun(
        transactionID: run.transactionID,
        login: RefreshReport.Login(
          requestID: login.requestID,
          requestName: login.requestName,
          transactionID: loggedIn.transactionID,
        ),
        stop: loggedIn.stop,
        englishFailure: loggedIn.englishFailure,
      ),
      loggedIn.stop == nil,
    )
  }

  private func sendForValues(
    _ requestID: UUID,
    values: [String: String],
    inSpace spaceID: UUID?,
    environment environmentID: UUID?,
    database: any DatabaseReader,
    at time: Double,
    newID: () -> UUID,
    send: (RepeatableRequest, UUID) async -> String?,
    response: (UUID) async -> CapturedResponse?,
    approve: (RepeatableRequest) async -> Bool,
  ) async -> (run: RefreshRun, broughtNothing: Bool) {
    let read = try? await database.read { db -> RepeatableRequest? in
      guard let saved = try SavedRequest.find(requestID).fetchOne(db) else { return nil }
      return try RepeatableRequest.saved(saved, db: db)
    }
    guard let request = read ?? nil else {
      return (RefreshRun(stop: .missing), false)
    }
    let merged = await request.inheriting(Self.inheritance(bySavedRequest: request, database: database))
    guard await approve(merged.resolvingVariables(values)) else { return (RefreshRun(stop: .notAllowed), false) }
    let transactionID = newID()
    let outcome = await VariableSend.run(
      merged,
      values: values,
      send: { await send($0, transactionID) },
      response: { await response(transactionID) },
    )
    if let failure = outcome.failure {
      return (RefreshRun(transactionID: transactionID, stop: .failed(failure)), true)
    }
    do {
      try await writeCaptured(
        outcome,
        from: request.name,
        inSpace: spaceID,
        environment: environmentID,
        at: time,
        newID: newID,
      )
      let broughtNothing = outcome.found.allSatisfy { values[$0.key] == $0.value }
      return (RefreshRun(transactionID: transactionID), broughtNothing)
    } catch {
      let run = RefreshRun(
        transactionID: transactionID,
        stop: .failed(error.localizedDescription),
        englishFailure: englishDescription(of: error),
      )
      return (run, false)
    }
  }

  private func sendForToken(
    _ plan: RefreshPlan,
    values: [String: String],
    at time: Double,
    newID: () -> UUID,
    send: (RepeatableRequest, UUID) async -> String?,
    response: (UUID) async -> CapturedResponse?,
    approve: (RepeatableRequest) async -> Bool,
  ) async -> RefreshRun {
    guard case let .token(setting, spaceID) = plan.source else { return RefreshRun(stop: .missing) }
    let exchange: OAuth2Token.Exchange
    switch setting.grant {
    case .clientCredentials:
      exchange = .clientCredentials
    case .authorizationCode:
      guard let token = values[setting.refreshTokenName], !token.isEmpty else {
        let failure = OAuth2TokenError.loginNeeded
        return RefreshRun(stop: .failed(failure.localizedDescription), englishFailure: englishDescription(of: failure))
      }
      exchange = .refreshToken(token)
    }
    let request = OAuth2Token.request(setting, exchange: exchange, values: values, id: newID())
    guard await approve(request) else { return RefreshRun(stop: .notAllowed) }
    let transactionID = newID()
    do {
      try await keepToken(
        of: setting,
        with: exchange,
        by: request,
        replacing: values,
        transactionID: transactionID,
        inSpace: spaceID,
        environment: plan.environmentID,
        at: time,
        newID: newID,
        send: send,
        response: response,
      )
      return RefreshRun(transactionID: transactionID)
    } catch {
      return RefreshRun(
        transactionID: transactionID,
        stop: .failed(error.localizedDescription),
        englishFailure: englishDescription(of: error),
      )
    }
  }

  public func sendRefreshing(
    _ template: RepeatableRequest,
    plan: RefreshPlan?,
    transactionID: UUID,
    inSpace spaceID: UUID?,
    environment environmentID: UUID?,
    database: any DatabaseReader,
    gate: RefreshGate = .shared,
    at time: Double,
    newID: () -> UUID,
    send: (RepeatableRequest, UUID) async -> String?,
    response: (UUID) async -> CapturedResponse?,
  ) async -> RefreshedSend {
    let values = template.variableNames.isEmpty
      ? [:]
      : await Self.variableValues(inSpace: spaceID, environment: environmentID, database: database)
    let sent = template.resolvingVariables(values)
    if let failure = await send(sent, transactionID) {
      return RefreshedSend(transactionID: transactionID, failure: failure)
    }
    guard let plan else { return RefreshedSend(transactionID: transactionID) }
    let run = await refresh(
      plan,
      after: transactionID,
      inSpace: spaceID,
      database: database,
      gate: gate,
      at: time,
      newID: newID,
      send: send,
      response: response,
    )
    guard let run else { return RefreshedSend(transactionID: transactionID) }
    var report = plan.report(first: transactionID, run: run)
    guard run.stop == nil else { return RefreshedSend(transactionID: transactionID, refresh: report) }
    let again = await template.resolvingVariables(
      Self.variableValues(inSpace: spaceID, environment: environmentID, database: database)
    )
    guard again != sent else { return RefreshedSend(transactionID: transactionID, refresh: report) }
    report.outcome = .resent
    let secondID = newID()
    let failure = await send(again, secondID)
    return RefreshedSend(transactionID: secondID, failure: failure, refresh: report)
  }
}
