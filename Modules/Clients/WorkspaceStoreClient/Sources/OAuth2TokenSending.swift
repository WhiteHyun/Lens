import Foundation
import LensFoundation
import ProxyEngine
import SQLiteData

struct TokenRequestFailure: LocalizedError, Equatable {
  let errorDescription: String?
}

extension WorkspaceStoreClient {
  public func getToken(
    _ setting: RequestAuth.OAuth2,
    transactionID: UUID,
    inSpace spaceID: UUID,
    database: any DatabaseReader,
    at time: () -> Double,
    newID: () -> UUID,
    random: (Int) -> Data,
    logIn: (OAuth2Authorization) async throws -> String,
    send: (RepeatableRequest, UUID) async -> String?,
    response: (UUID) async -> CapturedResponse?,
  ) async throws {
    let environmentID = await Self.selectedEnvironment(inSpace: spaceID, database: database)
    let values = await Self.variableValues(inSpace: spaceID, environment: environmentID, database: database)
    let exchange: OAuth2Token.Exchange
    switch setting.grant {
    case .clientCredentials:
      exchange = .clientCredentials
    case .authorizationCode:
      let login = try OAuth2Authorization(setting, values: values, random: random)
      exchange = try await .code(login.code(from: logIn(login)), of: login)
    }
    try await keepToken(
      of: setting,
      with: exchange,
      by: OAuth2Token.request(setting, exchange: exchange, values: values, id: newID()),
      replacing: values,
      transactionID: transactionID,
      inSpace: spaceID,
      environment: environmentID,
      at: time(),
      newID: newID,
      send: send,
      response: response,
    )
  }

  func keepToken(
    of setting: RequestAuth.OAuth2,
    with exchange: OAuth2Token.Exchange,
    by request: RepeatableRequest,
    replacing values: [String: String],
    transactionID: UUID,
    inSpace spaceID: UUID?,
    environment environmentID: UUID?,
    at time: Double,
    newID: () -> UUID,
    send: (RepeatableRequest, UUID) async -> String?,
    response: (UUID) async -> CapturedResponse?,
  ) async throws {
    if let failure = await send(request, transactionID) {
      throw TokenRequestFailure(errorDescription: failure)
    }
    var found = try await OAuth2Token.values(for: setting, exchange: exchange, from: response(transactionID))
    if case .code = exchange, found[setting.refreshTokenName] == nil, values[setting.refreshTokenName]?.isEmpty == false {
      found[setting.refreshTokenName] = ""
    }
    try await writeCaptured(
      VariableSend.Outcome(failure: nil, found: found),
      from: OAuth2Token.requestName,
      inSpace: spaceID,
      environment: environmentID,
      at: time,
      newID: newID,
    )
  }
}
