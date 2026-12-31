import Dependencies
import DependenciesMacros
import Foundation

public struct LensAccount: Equatable, Sendable {
  public enum Status: Equatable, Sendable {
    case restoring
    case signedOut
    case confirmingIdentity
    case signedIn
    case offline
    case signInRequired
  }

  public var status: Status
  public var userID: UUID?
  public var profile: LensProfile?

  public init(status: Status = .restoring, userID: UUID? = nil, profile: LensProfile? = nil) {
    self.status = status
    self.userID = userID
    self.profile = profile
  }

  public var needsSignIn: Bool {
    status == .signedOut || status == .signInRequired
  }
}

public struct SignOutOutcome: Equatable, Sendable {
  public enum LocalCredentialRemoval: Equatable, Sendable {
    case removed
    case pendingCleanup
    case notRemoved
  }

  public enum ServerRevocation: Equatable, Sendable {
    case revoked
    case failed
    case notAttemptedWithoutAccessToken
    case notAttemptedLocalFailure
  }

  public var localCredentialRemoval: LocalCredentialRemoval
  public var serverRevocation: ServerRevocation

  public init(localCredentialRemoval: LocalCredentialRemoval, serverRevocation: ServerRevocation) {
    self.localCredentialRemoval = localCredentialRemoval
    self.serverRevocation = serverRevocation
  }
}

public enum AccountDeletion: Equatable, Sendable {
  case deleted(SignOutOutcome)
  case reauthenticationRequired
  case failed(String)
}

@DependencyClient
public struct LensAccountClient: Sendable {
  public var accounts: @Sendable () async -> AsyncStream<LensAccount> = { .finished }
  public var signOut: @MainActor @Sendable (_ everywhere: Bool) async -> SignOutOutcome = { _ in
    SignOutOutcome(localCredentialRemoval: .removed, serverRevocation: .revoked)
  }

  public var deleteAccount: @MainActor @Sendable () async -> AccountDeletion = { .failed("") }
  public var saveProfile: @MainActor @Sendable (LensProfile) async -> String? = { _ in "" }
}

extension LensAccountClient: TestDependencyKey {
  public static let testValue: LensAccountClient = .init()
}

extension DependencyValues {
  public var lensAccount: LensAccountClient {
    get { self[LensAccountClient.self] }
    set { self[LensAccountClient.self] = newValue }
  }
}
