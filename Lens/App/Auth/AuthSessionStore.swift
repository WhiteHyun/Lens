import Dependencies
import Foundation
import OSLog

@Observable
@MainActor
final class AuthSessionStore {
  private nonisolated static let logger: Logger = .init(
    subsystem: "com.whitehyun.Lens",
    category: "AuthSessionStore",
  )
  private static let accessTokenRefreshLeeway: TimeInterval = 60
  private static let maximumCallbackFingerprints = 32

  @ObservationIgnored @Dependency(\.authAPIClient) private var api
  @ObservationIgnored @Dependency(\.googleSignInClient) private var googleSignIn
  @ObservationIgnored @Dependency(\.authCredentialStore) private var credentialStore
  @ObservationIgnored @Dependency(\.authAccountCache) private var accountCache
  @ObservationIgnored @Dependency(\.date.now) private var now
  @ObservationIgnored @Dependency(\.uuid) private var uuid
  @ObservationIgnored private let rateLimitedRestoreRetryDelay: @Sendable (Int) async -> Void

  private(set) var state: AuthSessionState = .restoring
  private(set) var pendingAuthorizationCallback: AuthAuthorizationCallback?
  private(set) var hasPersistedSessionForRecovery = false
  private(set) var hasPendingSignOutCleanup = false
  private(set) var hasUnresolvedServerRevocation = false

  @ObservationIgnored private var currentSession: AuthSession?
  @ObservationIgnored private var invalidatedSessionIdentity: AuthIdentity?
  @ObservationIgnored private var lastValidatedAt: Date?
  @ObservationIgnored private var lifecycleGeneration = 0
  @ObservationIgnored private var authenticationGeneration = 0
  @ObservationIgnored private var hasStartedInitialRestore = false
  @ObservationIgnored private var restoreFlight: RestoreFlight?
  @ObservationIgnored private var refreshFlight: RefreshFlight?
  @ObservationIgnored private var signOutFlight: SignOutFlight?
  @ObservationIgnored private var authenticationTransitionInProgress = false
  @ObservationIgnored private var pendingAuthenticationRecoveryState: AuthSessionState?
  @ObservationIgnored private var rateLimitedRestoreRetryTask: Task<Void, Never>?
  @ObservationIgnored private var rateLimitedRestoreRetryAttempt = 0
  @ObservationIgnored private var rateLimitedRestoreRetryGeneration = 0
  @ObservationIgnored private var callbackFingerprints: [String] = []

  init(
    rateLimitedRestoreRetryDelay: @escaping @Sendable (Int) async -> Void = { attempt in
      let seconds = min(30 * (1 << min(attempt, 3)), 300)
      try? await Task.sleep(for: .seconds(seconds))
    }
  ) {
    self.rateLimitedRestoreRetryDelay = rateLimitedRestoreRetryDelay
  }

  var identity: AuthIdentity? {
    switch state {
    case let .authenticated(identity): identity
    case let .offline(offline): offline.identity
    default: nil
    }
  }

  func requestEmailOTP(_ email: String, createUser: Bool = true) async {
    guard let recoveryState = await beginAuthenticationTransition() else { return }
    pendingAuthenticationRecoveryState = stableAuthenticationRecoveryState(from: recoveryState)
    authenticationGeneration += 1
    let generation = authenticationGeneration
    let lifecycle = lifecycleGeneration
    state = .requestingEmailOTP
    do {
      if createUser {
        try await api.requestEmailOTP(email)
      } else {
        try await api.requestExistingUserEmailOTP(email)
      }
      try Task.checkCancellation()
      guard generation == authenticationGeneration, lifecycle == lifecycleGeneration else { return }
      state = .awaitingEmailOTP
    } catch is CancellationError {
      guard
        generation == authenticationGeneration,
        lifecycle == lifecycleGeneration,
        state == .requestingEmailOTP
      else { return }
      state = recoveryState
      authenticationTransitionInProgress = false
      pendingAuthenticationRecoveryState = nil
      return
    } catch {
      guard generation == authenticationGeneration, lifecycle == lifecycleGeneration else { return }
      state = authenticationFailureState(for: error, recoveryState: recoveryState)
      authenticationTransitionInProgress = false
      pendingAuthenticationRecoveryState = nil
    }
  }

  func verifyEmailOTP(
    email: String,
    code: String,
    expectedUserID: UUID? = nil,
  ) async -> AuthEmailOTPVerificationOutcome {
    guard let recoveryState = await beginAuthenticationTransition() else { return .failed }
    authenticationGeneration += 1
    let authGeneration = authenticationGeneration
    let lifecycle = lifecycleGeneration
    let previousIdentity = identity ?? currentSession?.identity
    state = .verifyingEmailOTP
    do {
      let session = try await api.verifyEmailOTP(email, code)
      try Task.checkCancellation()
      guard authGeneration == authenticationGeneration, lifecycle == lifecycleGeneration else { return .failed }
      guard expectedUserID == nil || session.identity.userID == expectedUserID else {
        try? await api.signOutCurrentSession(session.accessToken)
        guard authGeneration == authenticationGeneration, lifecycle == lifecycleGeneration else { return .failed }
        state = recoveryState
        authenticationTransitionInProgress = false
        pendingAuthenticationRecoveryState = nil
        return .accountMismatch
      }
      try await install(
        session,
        replacing: previousIdentity,
        generation: lifecycle,
        authenticationGeneration: authGeneration,
      )
      guard authGeneration == authenticationGeneration, lifecycle == lifecycleGeneration else { return .failed }
      authenticationTransitionInProgress = false
      pendingAuthenticationRecoveryState = nil
      return .authenticated
    } catch is CancellationError {
      guard
        authGeneration == authenticationGeneration,
        lifecycle == lifecycleGeneration,
        state == .verifyingEmailOTP
      else { return .failed }
      state = recoveryState
      authenticationTransitionInProgress = false
      pendingAuthenticationRecoveryState = nil
      return .failed
    } catch {
      guard authGeneration == authenticationGeneration, lifecycle == lifecycleGeneration else { return .failed }
      state = authenticationFailureState(for: error, recoveryState: recoveryState)
      authenticationTransitionInProgress = false
      pendingAuthenticationRecoveryState = nil
      return .failed
    }
  }

  func signInWithGoogle() async -> AuthProviderSignInOutcome {
    guard let recoveryState = await beginAuthenticationTransition() else { return .failed }
    Self.logger.notice("Google sign-in started")
    pendingAuthenticationRecoveryState = stableAuthenticationRecoveryState(from: recoveryState)
    authenticationGeneration += 1
    let authGeneration = authenticationGeneration
    let lifecycle = lifecycleGeneration
    let previousIdentity = identity ?? currentSession?.identity

    do {
      let codeVerifier = try googleSignIn.generateCodeVerifier()
      let codeChallenge = try GoogleOAuthPKCE.challenge(for: codeVerifier)
      let expectedState = try googleSignIn.generateState()
      let authorizationURL = try api.googleOAuthAuthorizationURL(codeChallenge, expectedState)
      let callbackURL = try await googleSignIn.authorize(authorizationURL)
      let diagnosticShape = AuthAuthorizationCallback.diagnosticShape(of: callbackURL)
      Self.logger.notice("Google authorization returned: \(diagnosticShape, privacy: .public)")
      try Task.checkCancellation()
      guard authGeneration == authenticationGeneration, lifecycle == lifecycleGeneration else {
        return .failed
      }

      let callback = try validatedGoogleCallback(callbackURL)
      let authorizationCode: String
      switch callback.payload {
      case let .authorizationCode(code, state):
        try validateGoogleCallbackState(state, expectedState: expectedState)
        authorizationCode = code

      case let .providerError(error, errorCode, state):
        try validateGoogleCallbackState(state, expectedState: expectedState)
        if let errorCode, Self.providerAccountConflictCodes.contains(errorCode) {
          throw AuthAPIError.accountConflict
        }
        if error == "access_denied", errorCode == nil {
          throw GoogleSignInError.cancelled
        }
        throw GoogleSignInError.providerRejected
      }

      Self.logger.notice("Google callback validated; starting PKCE exchange")
      let session = try await api.exchangeGoogleAuthorizationCode(authorizationCode, codeVerifier)
      Self.logger.notice("Google PKCE exchange completed; installing session")
      try Task.checkCancellation()
      guard authGeneration == authenticationGeneration, lifecycle == lifecycleGeneration else {
        try? await api.signOutCurrentSession(session.accessToken)
        return .failed
      }

      try await install(
        session,
        replacing: previousIdentity,
        generation: lifecycle,
        authenticationGeneration: authGeneration,
      )
      guard authGeneration == authenticationGeneration, lifecycle == lifecycleGeneration else {
        return .failed
      }
      authenticationTransitionInProgress = false
      pendingAuthenticationRecoveryState = nil
      Self.logger.notice("Google sign-in completed")
      return .authenticated
    } catch GoogleSignInError.cancelled {
      Self.logger.notice("Google sign-in returned cancelled")
      guard authGeneration == authenticationGeneration, lifecycle == lifecycleGeneration else {
        return .failed
      }
      state = recoveryState
      authenticationTransitionInProgress = false
      pendingAuthenticationRecoveryState = nil
      return .cancelled
    } catch is CancellationError {
      Self.logger.notice("Google sign-in task was cancelled")
      guard authGeneration == authenticationGeneration, lifecycle == lifecycleGeneration else {
        return .failed
      }
      state = recoveryState
      authenticationTransitionInProgress = false
      pendingAuthenticationRecoveryState = nil
      return .cancelled
    } catch {
      guard authGeneration == authenticationGeneration, lifecycle == lifecycleGeneration else {
        return .failed
      }
      let mappedError: any Error =
        switch error {
        case GoogleSignInError.invalidCallback, GoogleSignInError.invalidPKCE, GoogleSignInError.invalidState,
             GoogleSignInError.providerRejected:
          AuthAPIError.invalidSession
        case AuthAPIError.rejected:
          AuthAPIError.invalidSession
        default:
          error
        }
      let diagnosticFailure = failure(for: mappedError).rawValue
      Self.logger.error("Google sign-in failed: \(diagnosticFailure, privacy: .public)")
      state = authenticationFailureState(for: mappedError, recoveryState: recoveryState)
      authenticationTransitionInProgress = false
      pendingAuthenticationRecoveryState = nil
      return .failed
    }
  }

  func acceptProviderSession(_ session: AuthSession) async {
    guard let recoveryState = await beginAuthenticationTransition() else { return }
    authenticationGeneration += 1
    let authGeneration = authenticationGeneration
    let lifecycle = lifecycleGeneration
    let previousIdentity = identity ?? currentSession?.identity
    do {
      try await install(
        session,
        replacing: previousIdentity,
        generation: lifecycle,
        authenticationGeneration: authGeneration,
      )
      guard authGeneration == authenticationGeneration, lifecycle == lifecycleGeneration else { return }
      authenticationTransitionInProgress = false
      pendingAuthenticationRecoveryState = nil
    } catch is CancellationError {
      guard authGeneration == authenticationGeneration, lifecycle == lifecycleGeneration else { return }
      authenticationTransitionInProgress = false
      pendingAuthenticationRecoveryState = nil
      return
    } catch {
      guard authGeneration == authenticationGeneration, lifecycle == lifecycleGeneration else { return }
      state = authenticationFailureState(for: error, recoveryState: recoveryState)
      authenticationTransitionInProgress = false
      pendingAuthenticationRecoveryState = nil
    }
  }

  func restore() async {
    if hasStartedInitialRestore {
      if let restoreFlight {
        await restoreFlight.task.value
      }
      return
    }
    hasStartedInitialRestore = true
    await startRestore()
  }

  private func startRestore() async {
    await waitForSignOutFlight()
    if let restoreFlight {
      await restoreFlight.task.value
      return
    }

    let preservesOfflineAccess = state.canUseOfflineLocalData
    lifecycleGeneration += 1
    authenticationGeneration += 1
    let generation = lifecycleGeneration
    refreshFlight?.task.cancel()
    refreshFlight = nil
    cancelRateLimitedRestoreRetry(resetAttempt: false)
    authenticationTransitionInProgress = false
    pendingAuthenticationRecoveryState = nil
    hasPersistedSessionForRecovery = false
    currentSession = nil
    lastValidatedAt = nil
    if !preservesOfflineAccess {
      state = .restoring
    }

    let id = uuid()
    let task = Task { @MainActor [weak self] in
      guard let self else { return }
      await performRestore(generation: generation)
    }
    restoreFlight = RestoreFlight(id: id, task: task)
    await task.value
    if restoreFlight?.id == id {
      restoreFlight = nil
    }
  }

  private func performRestore(generation: Int) async {
    guard generation == lifecycleGeneration else { return }

    let storedPendingSignOut: PendingAuthSignOut?
    do {
      storedPendingSignOut = try credentialStore.loadPendingSignOut()
    } catch AuthCredentialStoreError.invalidData {
      guard generation == lifecycleGeneration else { return }
      do {
        try credentialStore.delete()
      } catch {
        hasPendingSignOutCleanup = true
        state = .failed(.keychain)
        return
      }
      await accountCache.clear(nil)
      guard generation == lifecycleGeneration else { return }
      do {
        try credentialStore.clearPendingSignOut()
        hasPendingSignOutCleanup = false
      } catch {
        hasPendingSignOutCleanup = true
        state = .failed(.keychain)
        return
      }
      hasUnresolvedServerRevocation = false
      state = .signedOut
      return
    } catch {
      guard generation == lifecycleGeneration else { return }
      state = .failed(.keychain)
      return
    }

    if var pendingSignOut = storedPendingSignOut {
      hasPendingSignOutCleanup = pendingSignOut.hasPendingLocalCleanup
      hasUnresolvedServerRevocation = pendingSignOut.hasPendingServerRevocation

      if pendingSignOut.localCredentialRemovalPending {
        do {
          try credentialStore.delete()
          pendingSignOut.localCredentialRemovalPending = false
          try credentialStore.savePendingSignOut(pendingSignOut)
        } catch {
          guard generation == lifecycleGeneration else { return }
          state = .failed(.keychain)
          return
        }
      }

      if pendingSignOut.accountCacheClearPending {
        await accountCache.clear(pendingSignOut.userID)
        guard generation == lifecycleGeneration else { return }
        pendingSignOut.accountCacheClearPending = false
        do {
          try credentialStore.savePendingSignOut(pendingSignOut)
        } catch {
          hasPendingSignOutCleanup = true
          state = .failed(.keychain)
          return
        }
      }

      hasPendingSignOutCleanup = false
      if pendingSignOut.isComplete {
        do {
          try credentialStore.clearPendingSignOut()
        } catch {
          hasPendingSignOutCleanup = true
          state = .failed(.keychain)
          return
        }
        hasUnresolvedServerRevocation = false
        state = .signedOut
        return
      }
      if pendingSignOut.hasPendingServerRevocation {
        hasUnresolvedServerRevocation = true
      }
    } else {
      hasPendingSignOutCleanup = false
      hasUnresolvedServerRevocation = false
    }

    let persisted: PersistedAuthSession
    do {
      guard let loaded = try credentialStore.load() else {
        guard generation == lifecycleGeneration else { return }
        state = .signedOut
        return
      }
      persisted = loaded
      hasPersistedSessionForRecovery = true
    } catch {
      guard generation == lifecycleGeneration else { return }
      state = .failed(.keychain)
      return
    }

    do {
      let session = try await api.refreshSession(persisted.refreshToken)
      guard generation == lifecycleGeneration else { return }
      guard session.identity == persisted.identity else {
        await invalidatePersistedSession(
          identity: persisted.identity,
          failure: .invalidSession,
          generation: generation,
        )
        return
      }
      try await install(session, replacing: persisted.identity, generation: generation)
    } catch let error as AuthRefreshClockSkewError {
      await preserveClockSkewedRefresh(
        error.session,
        expectedIdentity: persisted.identity,
        lastValidatedAt: persisted.lastValidatedAt,
        generation: generation,
      )
    } catch is CancellationError {
      return
    } catch {
      guard generation == lifecycleGeneration else { return }
      let failure = failure(for: error)
      switch failure {
      case .network, .rateLimited:
        lastValidatedAt = persisted.lastValidatedAt
        accountCache.bindOffline(persisted.userID)
        guard generation == lifecycleGeneration else { return }
        state = .offline(OfflineAuthIdentity(
          identity: persisted.identity,
          lastValidatedAt: persisted.lastValidatedAt,
          failure: failure,
        ))
        if failure == .rateLimited {
          scheduleRateLimitedRestoreRetry()
        } else {
          cancelRateLimitedRestoreRetry(resetAttempt: true)
        }

      case .expired, .invalidCredentials, .invalidSession, .revoked:
        await invalidatePersistedSession(
          identity: persisted.identity,
          failure: failure,
          generation: generation,
        )

      default:
        state = .failed(failure)
      }
    }
  }

  func accessToken() async throws -> String {
    if
      !state.canUseOfflineLocalData,
      let currentSession,
      currentSession.hasUsableAccessToken(at: now, refreshLeeway: Self.accessTokenRefreshLeeway) {
      return currentSession.accessToken
    }
    return try await refreshAccessToken()
  }

  func refreshAfterUnauthorized(rejectedAccessToken: String) async throws -> String {
    try Task.checkCancellation()
    if let refreshFlight {
      return try await finishRefresh(refreshFlight)
    }
    if
      !state.canUseOfflineLocalData,
      let currentSession,
      currentSession.accessToken != rejectedAccessToken,
      currentSession.hasUsableAccessToken(at: now, refreshLeeway: Self.accessTokenRefreshLeeway) {
      return currentSession.accessToken
    }
    return try await refreshAccessToken()
  }

  private func refreshAccessToken() async throws -> String {
    try Task.checkCancellation()
    guard !authenticationTransitionInProgress else { throw CancellationError() }
    if let flight = refreshFlight {
      return try await finishRefresh(flight)
    }
    if
      case let .offline(offline) = state,
      offline.failure == .rateLimited {
      throw AuthAPIError.rateLimited
    }
    cancelRateLimitedRestoreRetry(resetAttempt: false)
    guard let currentSession else {
      if case .offline = state {
        throw AuthAPIError.network
      }
      throw AuthAPIError.invalidSession
    }

    let id = uuid()
    let generation = lifecycleGeneration
    let expectedIdentity = currentSession.identity
    let refreshToken = currentSession.refreshToken
    let task = Task { @MainActor [weak self, api] in
      guard let self else { throw CancellationError() }
      return try await performRefresh(
        id: id,
        generation: generation,
        expectedIdentity: expectedIdentity,
        refreshToken: refreshToken,
        api: api,
      )
    }
    let flight = RefreshFlight(
      id: id,
      generation: generation,
      task: task,
    )
    refreshFlight = flight
    return try await finishRefresh(flight)
  }

  private func finishRefresh(_ flight: RefreshFlight) async throws -> String {
    try Task.checkCancellation()
    let accessToken = try await flight.task.value
    try Task.checkCancellation()
    guard flight.generation == lifecycleGeneration else { throw CancellationError() }
    return accessToken
  }

  private func performRefresh(
    id: UUID,
    generation: Int,
    expectedIdentity: AuthIdentity,
    refreshToken: String,
    api: AuthAPIClient,
  ) async throws -> String {
    do {
      let refreshedSession = try await api.refreshSession(refreshToken)
      try Task.checkCancellation()
      guard generation == lifecycleGeneration, refreshFlight?.id == id else { throw CancellationError() }
      guard refreshedSession.identity == expectedIdentity else {
        refreshFlight = nil
        await invalidatePersistedSession(
          identity: expectedIdentity,
          failure: .invalidSession,
          generation: generation,
        )
        throw AuthAPIError.invalidSession
      }

      try await install(
        refreshedSession,
        replacing: expectedIdentity,
        generation: generation,
        refreshAccountCacheAfterInstall: state.canUseOfflineLocalData,
      )
      try Task.checkCancellation()
      guard
        generation == lifecycleGeneration,
        refreshFlight?.id == id,
        let currentSession,
        currentSession.identity == expectedIdentity
      else { throw CancellationError() }
      refreshFlight = nil
      return currentSession.accessToken
    } catch let error as AuthRefreshClockSkewError {
      guard generation == lifecycleGeneration, refreshFlight?.id == id else { throw CancellationError() }
      refreshFlight = nil
      await preserveClockSkewedRefresh(
        error.session,
        expectedIdentity: expectedIdentity,
        lastValidatedAt: lastValidatedAt ?? now,
        generation: generation,
      )
      guard generation == lifecycleGeneration else { throw CancellationError() }
      switch state {
      case .failed(.invalidSession):
        throw AuthAPIError.invalidSession
      case .failed(.keychain):
        throw AuthCredentialStoreError.unavailable
      default:
        throw AuthAPIError.clockSkew
      }
    } catch is CancellationError {
      if refreshFlight?.id == id {
        refreshFlight = nil
      }
      throw CancellationError()
    } catch {
      guard generation == lifecycleGeneration else { throw CancellationError() }
      if refreshFlight?.id == id {
        refreshFlight = nil
        let failure = failure(for: error)
        switch failure {
        case .expired, .invalidCredentials, .invalidSession, .revoked:
          await invalidatePersistedSession(
            identity: expectedIdentity,
            failure: failure,
            generation: generation,
          )

        case .network, .rateLimited:
          let validatedAt = lastValidatedAt ?? now
          state = .restoring
          accountCache.bindOffline(expectedIdentity.userID)
          guard generation == lifecycleGeneration else { throw CancellationError() }
          state = .offline(OfflineAuthIdentity(
            identity: expectedIdentity,
            lastValidatedAt: validatedAt,
            failure: failure,
          ))
          if failure == .rateLimited {
            scheduleRateLimitedRestoreRetry()
          } else {
            cancelRateLimitedRestoreRetry(resetAttempt: true)
          }

        default:
          currentSession = nil
          state = .failed(failure)
        }
      }
      throw error
    }
  }

  @discardableResult
  func signOut() async -> AuthSignOutOutcome {
    await startSignOut(allSessions: false)
  }

  @discardableResult
  func signOutEverywhere() async -> AuthSignOutOutcome {
    await startSignOut(allSessions: true)
  }

  @discardableResult
  func signOutAfterAccountDeletion() async -> AuthSignOutOutcome {
    await startSignOut(allSessions: false, serverRevocationRequired: false)
  }

  private func startSignOut(
    allSessions: Bool,
    serverRevocationRequired: Bool = true,
    fallbackContext: SignOutContext? = nil,
  ) async -> AuthSignOutOutcome {
    if let signOutFlight {
      let activeIdentity = identity ?? currentSession?.identity
      if
        let activeIdentity,
        activeIdentity.userID != signOutFlight.request.userID ||
        activeIdentity.sessionID != signOutFlight.request.sessionID {
        _ = await signOutFlight.task.value
        if self.signOutFlight?.id == signOutFlight.id {
          self.signOutFlight = nil
        }
        return await startSignOut(
          allSessions: allSessions,
          serverRevocationRequired: serverRevocationRequired,
        )
      }
      if let completedOutcome = signOutFlight.request.completedOutcome {
        if
          allSessions,
          serverRevocationRequired,
          completedOutcome.scope != .allDevices {
          self.signOutFlight = nil
          return await startSignOut(
            allSessions: true,
            serverRevocationRequired: true,
            fallbackContext: signOutFlight.request.context,
          )
        }
        return completedOutcome
      }
      if allSessions, serverRevocationRequired {
        signOutFlight.request.allSessions = true
        if signOutFlight.request.journalEstablished {
          do {
            if
              var pendingSignOut = try credentialStore.loadPendingSignOut(),
              pendingSignOut.userID == signOutFlight.request.userID {
              pendingSignOut.scope = .allDevices
              try credentialStore.savePendingSignOut(pendingSignOut)
            }
          } catch {
          }
        }
      }
      return await signOutFlight.task.value
    }

    let persistedIdentity = (try? credentialStore.load())?.identity
    let requestIdentity = identity
      ?? currentSession?.identity
      ?? persistedIdentity
      ?? invalidatedSessionIdentity
    let request = SignOutRequest(
      allSessions: allSessions,
      serverRevocationRequired: serverRevocationRequired,
      context: SignOutContext(
        userID: requestIdentity?.userID ?? fallbackContext?.userID,
        sessionID: requestIdentity?.sessionID ?? fallbackContext?.sessionID,
        accessToken: currentSession?.accessToken ?? fallbackContext?.accessToken,
      ),
    )
    let id = uuid()
    let task = Task { @MainActor [weak self, request] in
      guard let self else {
        return AuthSignOutOutcome(
          scope: request.allSessions ? .allDevices : .currentDevice,
          localCredentialRemoval: .notRemoved,
          serverRevocation: .notAttemptedLocalFailure,
        )
      }
      let outcome = await performSignOut(request: request)
      request.completedOutcome = outcome
      return outcome
    }
    signOutFlight = SignOutFlight(id: id, request: request, task: task)
    let outcome = await task.value
    if signOutFlight?.id == id {
      signOutFlight = nil
    }
    return outcome
  }

  private func performSignOut(request: SignOutRequest) async -> AuthSignOutOutcome {
    let accessToken = request.context.accessToken
    let userID = request.userID
    let previousPendingSignOut: PendingAuthSignOut?
    let previousJournalWasReadable: Bool
    do {
      previousPendingSignOut = try credentialStore.loadPendingSignOut()
      previousJournalWasReadable = true
    } catch {
      previousPendingSignOut = nil
      previousJournalWasReadable = false
    }
    let previousRevocations = previousPendingSignOut?.pendingServerRevocations ?? []
    let previousCurrentRevocation = previousRevocations.first { $0.userID == userID }
    let effectiveAllSessions = request.serverRevocationRequired && (
      request.allSessions ||
        previousCurrentRevocation?.scope == .allDevices ||
        (
          previousCurrentRevocation?.scope == .currentDevice &&
            previousCurrentRevocation?.sessionID != request.sessionID
        )
    )
    var pendingSignOut = PendingAuthSignOut(
      scope: effectiveAllSessions ? .allDevices : .currentDevice,
      userID: userID,
      sessionID: request.sessionID,
      localCredentialRemovalPending: true,
      accountCacheClearPending: true,
      serverRevocationPending: request.serverRevocationRequired,
      deferredServerRevocations: previousRevocations.filter { $0.userID != userID },
    )
    var journalIsDurable = false
    var credentialsRemovedBeforeTransition = false
    do {
      guard previousJournalWasReadable else {
        throw AuthCredentialStoreError.unavailable
      }
      try credentialStore.savePendingSignOut(pendingSignOut)
      journalIsDurable = true
      request.journalEstablished = true
      clearInvalidatedSessionIdentity(ifMatching: request.context)
    } catch {
      do {
        try credentialStore.delete()
        credentialsRemovedBeforeTransition = true
        clearInvalidatedSessionIdentity(ifMatching: request.context)
      } catch {
        return AuthSignOutOutcome(
          scope: effectiveAllSessions ? .allDevices : .currentDevice,
          localCredentialRemoval: .notRemoved,
          serverRevocation: .notAttemptedLocalFailure,
        )
      }
    }

    hasPendingSignOutCleanup = true
    hasUnresolvedServerRevocation = pendingSignOut.hasPendingServerRevocation
    lifecycleGeneration += 1
    authenticationGeneration += 1

    restoreFlight?.task.cancel()
    restoreFlight = nil
    refreshFlight?.task.cancel()
    refreshFlight = nil
    cancelRateLimitedRestoreRetry(resetAttempt: true)
    authenticationTransitionInProgress = false
    pendingAuthenticationRecoveryState = nil
    currentSession = nil
    lastValidatedAt = nil
    pendingAuthorizationCallback = nil
    hasPersistedSessionForRecovery = false
    state = .signedOut

    var localCredentialRemoval: AuthSignOutOutcome.LocalCredentialRemoval
    do {
      if !credentialsRemovedBeforeTransition {
        try credentialStore.delete()
      }
      pendingSignOut.localCredentialRemovalPending = false
      if previousJournalWasReadable {
        if request.allSessions {
          pendingSignOut.scope = .allDevices
        }
        try credentialStore.savePendingSignOut(pendingSignOut)
        journalIsDurable = true
        request.journalEstablished = true
      }
      localCredentialRemoval = .removed
    } catch {
      state = .failed(.keychain)
      localCredentialRemoval = .pendingCleanup
    }
    await accountCache.clear(userID)
    pendingSignOut.accountCacheClearPending = false
    if journalIsDurable {
      do {
        if request.allSessions {
          pendingSignOut.scope = .allDevices
        }
        try credentialStore.savePendingSignOut(pendingSignOut)
      } catch {
        state = .failed(.keychain)
      }
    }
    hasPendingSignOutCleanup = pendingSignOut.localCredentialRemovalPending

    let serverRevocation: AuthSignOutOutcome.ServerRevocation
    if !request.serverRevocationRequired {
      serverRevocation = .revoked
      pendingSignOut.serverRevocationPending = false
    } else if let accessToken {
      do {
        if request.allSessions || effectiveAllSessions {
          try await api.signOutAllSessions(accessToken)
        } else {
          try await api.signOutCurrentSession(accessToken)
          if request.allSessions {
            pendingSignOut.scope = .allDevices
            if journalIsDurable {
              try credentialStore.savePendingSignOut(pendingSignOut)
            }
            try await api.signOutAllSessions(accessToken)
          }
        }
        serverRevocation = .revoked
        pendingSignOut.serverRevocationPending = false
      } catch {
        serverRevocation = .failed
      }
    } else {
      serverRevocation = .notAttemptedWithoutAccessToken
    }

    var finalJournalStateIsDurable = false
    if previousJournalWasReadable {
      do {
        if request.allSessions {
          pendingSignOut.scope = .allDevices
        }
        if pendingSignOut.isComplete {
          try credentialStore.clearPendingSignOut()
        } else {
          try credentialStore.savePendingSignOut(pendingSignOut)
        }
        finalJournalStateIsDurable = true
      } catch {
        state = .failed(.keychain)
      }
    }
    if !finalJournalStateIsDurable {
      localCredentialRemoval = .pendingCleanup
      hasPendingSignOutCleanup = true
      state = .failed(.keychain)
    } else {
      localCredentialRemoval = pendingSignOut.localCredentialRemovalPending ? .pendingCleanup : .removed
      hasPendingSignOutCleanup = pendingSignOut.hasPendingLocalCleanup
      if !hasPendingSignOutCleanup, state == .failed(.keychain) {
        state = .signedOut
      }
    }
    hasUnresolvedServerRevocation = pendingSignOut.hasPendingServerRevocation
    return AuthSignOutOutcome(
      scope: request.allSessions || effectiveAllSessions ? .allDevices : .currentDevice,
      localCredentialRemoval: localCredentialRemoval,
      serverRevocation: serverRevocation,
    )
  }

  @discardableResult
  func retryPendingSignOutCleanup() async -> Bool {
    let storedPendingSignOut: PendingAuthSignOut?
    do {
      storedPendingSignOut = try credentialStore.loadPendingSignOut()
    } catch AuthCredentialStoreError.invalidData {
      do {
        try credentialStore.delete()
      } catch {
        hasPendingSignOutCleanup = true
        state = .failed(.keychain)
        return false
      }
      await accountCache.clear(nil)
      do {
        try credentialStore.clearPendingSignOut()
      } catch {
        hasPendingSignOutCleanup = true
        state = .failed(.keychain)
        return false
      }
      hasPendingSignOutCleanup = false
      hasUnresolvedServerRevocation = false
      state = .signedOut
      return true
    } catch {
      hasPendingSignOutCleanup = true
      state = .failed(.keychain)
      return false
    }

    guard var pendingSignOut = storedPendingSignOut else {
      hasPendingSignOutCleanup = false
      return true
    }
    do {
      if pendingSignOut.localCredentialRemovalPending {
        try credentialStore.delete()
        pendingSignOut.localCredentialRemovalPending = false
        try credentialStore.savePendingSignOut(pendingSignOut)
      }
      if pendingSignOut.accountCacheClearPending {
        await accountCache.clear(pendingSignOut.userID)
        pendingSignOut.accountCacheClearPending = false
        try credentialStore.savePendingSignOut(pendingSignOut)
      }
      if pendingSignOut.isComplete {
        try credentialStore.clearPendingSignOut()
      }
      hasPendingSignOutCleanup = false
      hasUnresolvedServerRevocation = pendingSignOut.hasPendingServerRevocation
      state = .signedOut
      return true
    } catch {
      hasPendingSignOutCleanup = true
      hasUnresolvedServerRevocation = pendingSignOut.hasPendingServerRevocation
      state = .failed(.keychain)
      return false
    }
  }

  func retryRestore() async {
    await startRestore()
  }

  private func scheduleRateLimitedRestoreRetry() {
    rateLimitedRestoreRetryTask?.cancel()
    rateLimitedRestoreRetryGeneration += 1
    let generation = rateLimitedRestoreRetryGeneration
    let attempt = rateLimitedRestoreRetryAttempt
    rateLimitedRestoreRetryAttempt += 1
    let delay = rateLimitedRestoreRetryDelay
    rateLimitedRestoreRetryTask = Task { @MainActor [weak self] in
      await delay(attempt)
      guard !Task.isCancelled, let self else { return }
      guard generation == rateLimitedRestoreRetryGeneration else { return }
      guard
        case let .offline(offline) = state,
        offline.failure == .rateLimited
      else { return }

      rateLimitedRestoreRetryTask = nil
      await retryRestore()
    }
  }

  private func cancelRateLimitedRestoreRetry(resetAttempt: Bool) {
    rateLimitedRestoreRetryGeneration += 1
    rateLimitedRestoreRetryTask?.cancel()
    rateLimitedRestoreRetryTask = nil
    if resetAttempt {
      rateLimitedRestoreRetryAttempt = 0
    }
  }

  func prepareForSignIn() async {
    guard !state.isAuthenticated else { return }
    guard await retryPendingSignOutCleanup() else { return }
    guard await reconcileSessionRotations() else { return }
    guard !state.isAuthenticated else { return }
    invalidateAuthenticationOperations()
    authenticationGeneration += 1
    authenticationTransitionInProgress = false
    pendingAuthenticationRecoveryState = nil
    hasPersistedSessionForRecovery = false
    state = .signedOut
  }

  func cancelAuthentication() {
    let recoveryState = authenticationRecoveryState
    authenticationGeneration += 1
    authenticationTransitionInProgress = false
    pendingAuthenticationRecoveryState = nil
    state =
      switch recoveryState {
      case .awaitingEmailOTP: .signedOut
      case .failed where !hasPersistedSessionForRecovery && !hasPendingSignOutCleanup: .signedOut
      default: recoveryState
      }
  }

  private func beginAuthenticationTransition() async -> AuthSessionState? {
    await waitForSignOutFlight()
    guard !Task.isCancelled else { return nil }
    guard await retryPendingSignOutCleanup() else { return nil }
    guard await reconcileSessionRotations() else { return nil }
    let recoveryState = authenticationRecoveryState
    invalidateAuthenticationOperations()
    authenticationTransitionInProgress = true
    return recoveryState
  }

  private func reconcileSessionRotations() async -> Bool {
    let generation = lifecycleGeneration
    if let restoreFlight {
      await restoreFlight.task.value
    }
    guard generation == lifecycleGeneration, !Task.isCancelled else { return false }
    if let refreshFlight {
      _ = try? await refreshFlight.task.value
    }
    return generation == lifecycleGeneration && !Task.isCancelled
  }

  private func waitForSignOutFlight() async {
    guard let signOutFlight else { return }
    _ = await signOutFlight.task.value
    if self.signOutFlight?.id == signOutFlight.id {
      self.signOutFlight = nil
    }
  }

  private func invalidateAuthenticationOperations() {
    lifecycleGeneration += 1
    restoreFlight?.task.cancel()
    restoreFlight = nil
    refreshFlight?.task.cancel()
    refreshFlight = nil
    cancelRateLimitedRestoreRetry(resetAttempt: true)
  }

  private var authenticationRecoveryState: AuthSessionState {
    if let pendingAuthenticationRecoveryState {
      return pendingAuthenticationRecoveryState
    }
    switch state {
    case .authenticated, .offline:
      return state
    default:
      break
    }
    if let currentSession {
      return .authenticated(currentSession.identity)
    }

    switch state {
    case .restoring, .requestingEmailOTP, .verifyingEmailOTP:
      return .signedOut

    default:
      return state
    }
  }

  private func stableAuthenticationRecoveryState(from state: AuthSessionState) -> AuthSessionState? {
    switch state {
    case .authenticated, .offline:
      state
    default:
      nil
    }
  }

  private func authenticationFailureState(
    for error: any Error,
    recoveryState: AuthSessionState,
  ) -> AuthSessionState {
    guard !(error is AuthCredentialStoreError) else { return .failed(.keychain) }
    switch recoveryState {
    case .authenticated, .offline:
      return recoveryState
    default:
      return .failed(failure(for: error))
    }
  }

  @discardableResult
  func receiveAuthorizationCallback(_ url: URL) -> AuthCallbackDisposition {
    let callback: AuthAuthorizationCallback
    do {
      callback = try AuthAuthorizationCallback(url: url)
    } catch let error as AuthCallbackError {
      recordInvalidCallbackIfUnauthenticated()
      return .rejected(error)
    } catch {
      recordInvalidCallbackIfUnauthenticated()
      return .rejected(.malformedURL)
    }

    guard !callbackFingerprints.contains(callback.fingerprint) else {
      return .duplicate
    }
    callbackFingerprints.append(callback.fingerprint)
    if callbackFingerprints.count > Self.maximumCallbackFingerprints {
      callbackFingerprints.removeFirst(callbackFingerprints.count - Self.maximumCallbackFingerprints)
    }
    pendingAuthorizationCallback = callback
    return .accepted
  }

  private func recordInvalidCallbackIfUnauthenticated() {
    guard case .signedOut = state else { return }
    state = .failed(.invalidCallback)
  }

  func consumeAuthorizationCallback() -> AuthAuthorizationCallback? {
    defer { pendingAuthorizationCallback = nil }
    return pendingAuthorizationCallback
  }

  private func validatedGoogleCallback(_ url: URL) throws -> AuthAuthorizationCallback {
    let expected: AuthAuthorizationCallback
    do {
      expected = try AuthAuthorizationCallback(url: url)
    } catch let error as AuthCallbackError {
      let diagnosticShape = AuthAuthorizationCallback.diagnosticShape(of: url)
      Self.logger.error(
        "Rejected Google callback before token exchange: \(String(describing: error), privacy: .public); \(diagnosticShape, privacy: .public)"
      )
      throw GoogleSignInError.invalidCallback
    } catch {
      Self.logger.error("Rejected Google callback before token exchange: malformed URL")
      throw GoogleSignInError.invalidCallback
    }
    switch receiveAuthorizationCallback(url) {
    case .accepted:
      break

    case .duplicate:
      guard pendingAuthorizationCallback?.fingerprint == expected.fingerprint else {
        Self.logger.error("Rejected Google callback before token exchange: unexpected duplicate")
        throw GoogleSignInError.invalidCallback
      }

    case let .rejected(error):
      Self.logger.error(
        "Rejected Google callback before token exchange: \(String(describing: error), privacy: .public)"
      )
      throw GoogleSignInError.invalidCallback
    }
    guard
      let callback = consumeAuthorizationCallback(),
      callback.fingerprint == expected.fingerprint
    else {
      Self.logger.error("Rejected Google callback before token exchange: callback delivery mismatch")
      throw GoogleSignInError.invalidCallback
    }
    return callback
  }

  private func validateGoogleCallbackState(
    _ callbackState: String?,
    expectedState: String,
  ) throws {
    guard let callbackState else {
      Self.logger.notice("Google callback omitted optional application state; continuing with PKCE validation")
      return
    }
    guard callbackState == expectedState else {
      Self.logger.error("Rejected Google callback before token exchange: state mismatch")
      throw GoogleSignInError.invalidState
    }
  }

  private static let providerAccountConflictCodes = [
    "email_exists",
    "identity_already_exists",
    "user_already_exists",
  ]

  private func install(
    _ session: AuthSession,
    replacing previousIdentity: AuthIdentity?,
    generation: Int,
    authenticationGeneration expectedAuthenticationGeneration: Int? = nil,
    refreshAccountCacheAfterInstall: Bool = true,
  ) async throws {
    guard generation == lifecycleGeneration else { throw CancellationError() }
    if let expectedAuthenticationGeneration {
      guard expectedAuthenticationGeneration == authenticationGeneration else { throw CancellationError() }
    }
    guard
      !session.accessToken.isEmpty,
      !session.refreshToken.isEmpty,
      session.expiresAt > now
    else { throw AuthAPIError.invalidSession }

    let accountChanged = previousIdentity?.userID != session.identity.userID
    let sessionChanged = previousIdentity?.sessionID != session.identity.sessionID
    let recoveringFromOffline = state.canUseOfflineLocalData
    let shouldRefreshAccountCache =
      refreshAccountCacheAfterInstall && (accountChanged || currentSession == nil || recoveringFromOffline)
    if sessionChanged {
      if let previousAccessToken = currentSession?.accessToken {
        do {
          try await api.signOutCurrentSession(previousAccessToken)
        } catch is CancellationError {
          throw CancellationError()
        } catch {
        }
        guard generation == lifecycleGeneration else { throw CancellationError() }
        if let expectedAuthenticationGeneration {
          guard expectedAuthenticationGeneration == authenticationGeneration else { throw CancellationError() }
        }
      }
    }

    let validatedAt = now
    let persisted = PersistedAuthSession(
      refreshToken: session.refreshToken,
      userID: session.identity.userID,
      sessionID: session.identity.sessionID,
      lastValidatedAt: validatedAt,
    )
    do {
      try credentialStore.save(persisted)
      hasPendingSignOutCleanup = false
    } catch {
      try? credentialStore.delete()
      currentSession = nil
      lastValidatedAt = nil
      hasPersistedSessionForRecovery = false
      await accountCache.clear(previousIdentity?.userID ?? session.identity.userID)
      try? await api.signOutCurrentSession(session.accessToken)
      throw AuthCredentialStoreError.unavailable
    }

    if accountChanged {
      await accountCache.clear(previousIdentity?.userID)
    }
    guard generation == lifecycleGeneration else {
      deletePersistedSession(ifMatching: persisted)
      throw CancellationError()
    }
    currentSession = session
    invalidatedSessionIdentity = nil
    lastValidatedAt = validatedAt
    hasPersistedSessionForRecovery = false
    cancelRateLimitedRestoreRetry(resetAttempt: true)
    if recoveringFromOffline {
      state = .authenticated(session.identity)
    }
    if shouldRefreshAccountCache {
      await accountCache.refresh(session.identity.userID)
    }
    guard generation == lifecycleGeneration else { throw CancellationError() }
    guard currentSession?.identity == session.identity else { throw CancellationError() }
    state = .authenticated(session.identity)
  }

  private func preserveClockSkewedRefresh(
    _ session: AuthSession,
    expectedIdentity: AuthIdentity,
    lastValidatedAt: Date,
    generation: Int,
  ) async {
    guard generation == lifecycleGeneration else { return }
    guard session.identity == expectedIdentity else {
      await invalidatePersistedSession(
        identity: expectedIdentity,
        failure: .invalidSession,
        generation: generation,
      )
      return
    }

    let persisted = PersistedAuthSession(
      refreshToken: session.refreshToken,
      userID: session.identity.userID,
      sessionID: session.identity.sessionID,
      lastValidatedAt: lastValidatedAt,
    )
    do {
      try credentialStore.save(persisted)
    } catch {
      try? credentialStore.delete()
      currentSession = nil
      self.lastValidatedAt = nil
      hasPersistedSessionForRecovery = false
      await accountCache.clear(session.identity.userID)
      try? await api.signOutCurrentSession(session.accessToken)
      guard generation == lifecycleGeneration else { return }
      state = .failed(.keychain)
      return
    }

    guard generation == lifecycleGeneration else {
      deletePersistedSession(ifMatching: persisted)
      return
    }
    currentSession = nil
    self.lastValidatedAt = lastValidatedAt
    hasPersistedSessionForRecovery = true
    state = .failed(.clockSkew)
  }

  private func deletePersistedSession(ifMatching expected: PersistedAuthSession) {
    guard
      let stored = try? credentialStore.load(),
      PersistedAuthSessionCodec.hasSameSerializedRepresentation(stored, expected)
    else { return }
    try? credentialStore.delete()
  }

  private func invalidatePersistedSession(
    identity: AuthIdentity,
    failure: AuthSessionFailure,
    generation: Int,
  ) async {
    guard generation == lifecycleGeneration else { return }
    invalidatedSessionIdentity = identity
    currentSession = nil
    lastValidatedAt = nil
    hasPersistedSessionForRecovery = false
    cancelRateLimitedRestoreRetry(resetAttempt: true)
    do {
      try credentialStore.delete()
      state = .failed(failure)
    } catch {
      state = .failed(.keychain)
    }
    await accountCache.clear(identity.userID)
  }

  private func clearInvalidatedSessionIdentity(ifMatching context: SignOutContext) {
    guard
      invalidatedSessionIdentity?.userID == context.userID,
      invalidatedSessionIdentity?.sessionID == context.sessionID
    else { return }
    invalidatedSessionIdentity = nil
  }

  private func failure(for error: any Error) -> AuthSessionFailure {
    if error is AuthCredentialStoreError {
      return .keychain
    }
    if error is AuthRefreshClockSkewError {
      return .clockSkew
    }
    guard let error = error as? AuthAPIError else { return .network }
    switch error {
    case .accountConflict: return .accountConflict
    case .clockSkew: return .clockSkew
    case .configuration: return .configuration
    case .expired: return .expired
    case .invalidEmail, .invalidOTP: return .invalidCredentials
    case .invalidSession: return .invalidSession
    case .network: return .network
    case .rateLimited: return .rateLimited
    case .rejected: return .invalidCredentials
    case .revoked: return .revoked
    }
  }
}

private nonisolated struct RestoreFlight {
  let id: UUID
  let task: Task<Void, Never>
}

private nonisolated struct RefreshFlight {
  let id: UUID
  let generation: Int
  let task: Task<String, any Error>
}

private nonisolated struct SignOutContext {
  let userID: UUID?
  let sessionID: UUID?
  let accessToken: String?
}

private final class SignOutRequest {
  var allSessions: Bool
  var completedOutcome: AuthSignOutOutcome?
  var journalEstablished = false
  let serverRevocationRequired: Bool
  let context: SignOutContext

  var userID: UUID? {
    context.userID
  }

  var sessionID: UUID? {
    context.sessionID
  }

  init(
    allSessions: Bool,
    serverRevocationRequired: Bool,
    context: SignOutContext,
  ) {
    self.allSessions = allSessions
    self.serverRevocationRequired = serverRevocationRequired
    self.context = context
  }
}

private struct SignOutFlight {
  let id: UUID
  let request: SignOutRequest
  let task: Task<AuthSignOutOutcome, Never>
}
