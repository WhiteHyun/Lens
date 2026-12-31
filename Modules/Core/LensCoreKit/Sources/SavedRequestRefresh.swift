import Foundation
import LensDatabase
import LensFoundation
import LensMCPServer
import ProxyEngine
import SQLiteData
import WorkspaceStoreClient

@MainActor
public enum SavedRequestRefresh {
  @MainActor
  public final class Result {
    public var refresh: ReplayRefresh?
    public var resent: ReplayRequest?

    public init() {
    }
  }

  public static func plan(for request: ReplayRequest, database: any DatabaseReader) async -> RefreshPlan? {
    guard case let .savedRequest(id) = request.source, request.rebuilt != nil else { return nil }
    let oauth2 = await oauth2(of: request, savedAs: id, database: database)
    return await WorkspaceStoreClient.refreshPlan(
      forSavedRequest: id,
      inCollection: nil,
      ofSpace: oauth2?.spaceID,
      environment: request.environmentID,
      auth: oauth2?.auth,
      database: database,
    )
  }

  private static func oauth2(
    of request: ReplayRequest,
    savedAs id: UUID,
    database: any DatabaseReader,
  ) async -> (auth: RequestAuth, spaceID: UUID)? {
    let read = try? await database.read { db -> (template: RepeatableRequest, spaceID: UUID)? in
      guard
        let saved = try SavedRequest.find(id).fetchOne(db),
        let collection = try SavedRequestCollection.find(saved.collectionId).fetchOne(db)
      else { return nil }
      let inherited = try RequestAuthStore.inheritance(inCollection: collection.id, ofSpace: collection.spaceId, db: db)
      return try (RepeatableRequest.saved(saved, db: db).inheriting(inherited), collection.spaceId)
    }
    guard let read = read ?? nil, let auth = read.template.auth, auth.kind == .oauth2 else { return nil }
    let values = await WorkspaceStoreClient.variableValues(
      inSpace: read.spaceID,
      environment: request.environmentID,
      database: database,
    )
    guard
      case let .header(name, value)? = auth.sent.mapFields({ RequestVariables.substitute($0, values: values) }).addition,
      request.headers.contains(where: { $0.0.caseInsensitiveCompare(name) == .orderedSame && $0.1 == value })
    else { return nil }
    return (auth, read.spaceID)
  }

  public static func sender(
    plan: RefreshPlan,
    inSpace spaceID: UUID,
    core: any CoreClient,
    database: any DatabaseReader,
    store: WorkspaceStoreClient,
    result: Result,
    base: @escaping @MainActor (ReplayRequest) async -> String?,
    approve: @escaping @MainActor (_ host: String, _ request: String) async -> Bool,
  ) -> @MainActor (ReplayRequest) async -> String? {
    sender(
      plan: plan,
      inSpace: spaceID,
      database: database,
      store: store,
      gate: .shared,
      result: result,
      base: base,
      sendRefresh: { refresh, appliesRules, id in
        await core.sendRequest(refresh, appliesRules: appliesRules, transactionID: id)
      },
      response: { await CapturedResponse.awaiting($0, from: core) },
      approve: approve,
    )
  }

  public static func sender(
    plan: RefreshPlan,
    inSpace spaceID: UUID,
    database: any DatabaseReader,
    store: WorkspaceStoreClient,
    gate: RefreshGate,
    result: Result,
    base: @escaping @MainActor (ReplayRequest) async -> String?,
    sendRefresh: @escaping @MainActor (RepeatableRequest, Bool, UUID) async -> String?,
    response: @escaping @MainActor (UUID) async -> CapturedResponse?,
    approve: @escaping @MainActor (_ host: String, _ request: String) async -> Bool,
  ) -> @MainActor (ReplayRequest) async -> String? {
    { request in
      if let failure = await base(request) {
        return failure
      }
      let run = await store.refresh(
        plan,
        after: request.transactionID,
        inSpace: spaceID,
        database: database,
        gate: gate,
        at: Date.now.timeIntervalSinceReferenceDate,
        newID: { UUID() },
        send: { refresh, id in await sendRefresh(refresh, request.appliesRules, id) },
        response: { await response($0) },
        approve: { refresh in
          guard let url = refresh.url else { return true }
          return await allows(url, method: refresh.method, after: request, approve: approve)
        },
      )
      guard let run else { return nil }
      var refresh = ReplayRefresh(
        requestID: plan.requestID,
        transactionID: run.transactionID,
        login: run.login.map { ReplayRefresh.Login(requestID: $0.requestID, transactionID: $0.transactionID) },
        resentTransactionID: nil,
        note: nil,
      )
      let last =
        if plan.requestID == nil {
          "OAuth 2.0 token request"
        } else {
          run.login == nil ? "refresh request" : "login request"
        }
      switch run.stop {
      case .notAllowed:
        refresh.note = "The \(last)'s host wasn't approved, so Lens didn't refresh."
      case .missing:
        refresh.note = "The \(last) is no longer in this Space."
      case let .failed(message):
        refresh.note = "The \(last) couldn't be used: \(run.englishFailure ?? message)"
      case .resent, .unchanged, nil:
        break
      }
      guard run.stop == nil, let again = await request.rebuilt?(), !isSame(again, request) else {
        if run.stop == nil {
          refresh.note = "The refresh changed nothing this request uses, so it wasn't sent again."
        }
        result.refresh = refresh
        return nil
      }
      guard await allows(again.url, method: again.method, after: request, approve: approve) else {
        refresh.note = "The request would now go to another host, which wasn't approved, so it wasn't sent again."
        result.refresh = refresh
        return nil
      }
      refresh.resentTransactionID = again.transactionID
      result.refresh = refresh
      result.resent = again
      return await base(again)
    }
  }

  private static func allows(
    _ url: URL,
    method: String,
    after request: ReplayRequest,
    approve: @MainActor (_ host: String, _ request: String) async -> Bool,
  ) async -> Bool {
    guard let host = url.host(), host.lowercased() != request.url.host()?.lowercased() else { return true }
    var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
    components?.query = nil
    return await approve(host, "\(method) \(components?.string ?? url.absoluteString)")
  }

  static func isSame(_ lhs: ReplayRequest, _ rhs: ReplayRequest) -> Bool {
    lhs.method == rhs.method && lhs.url == rhs.url && lhs.body == rhs.body
      && lhs.headers.count == rhs.headers.count
      && zip(lhs.headers, rhs.headers).allSatisfy { $0 == $1 }
  }
}
