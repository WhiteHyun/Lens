import ButtonsUI
import CustomDump
import Dependencies
import Foundation
import SwiftUI
import Testing
@testable import Lens

@MainActor
struct AuthSessionStoreTests {
  private let now: Date = .init(timeIntervalSinceReferenceDate: 1000)
  private let identity: AuthIdentity = .init(userID: authUUID(1), sessionID: authUUID(2))

  @Test
  func `cold restore rotates refresh token and authenticates matching session`() async {
    let persisted = PersistedAuthSession(
      refreshToken: "old-refresh",
      userID: identity.userID,
      sessionID: identity.sessionID,
      lastValidatedAt: now.addingTimeInterval(-300),
    )
    let credentials = AuthCredentialStoreBox(session: persisted)
    let refreshed = makeSession(accessToken: "new-access", refreshToken: "new-refresh")
    let accountCache = AuthAccountCacheBox()
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in refreshed },
        refreshSession: { token in
          #expect(token == "old-refresh")
          return refreshed
        },
        signOutCurrentSession: { _ in },
      ),
      credentials: credentials,
      accountCache: accountCache,
    )

    await store.restore()

    expectNoDifference(store.state, .authenticated(identity))
    expectNoDifference(
      credentials.session,
      PersistedAuthSession(
        refreshToken: "new-refresh",
        userID: identity.userID,
        sessionID: identity.sessionID,
        lastValidatedAt: now,
      ),
    )
    expectNoDifference(accountCache.events, [.refreshed(identity.userID)])
  }

  @Test
  func `concurrent cold restores share one refresh rotation`() async {
    let persisted = PersistedAuthSession(
      refreshToken: "old-refresh",
      userID: identity.userID,
      sessionID: identity.sessionID,
      lastValidatedAt: now.addingTimeInterval(-300),
    )
    let credentials = AuthCredentialStoreBox(session: persisted)
    let refreshProbe = AuthRefreshProbe()
    let refreshed = makeSession(accessToken: "new-access", refreshToken: "new-refresh")
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in refreshed },
        refreshSession: { token in
          try await refreshProbe.refresh(token: token)
        },
        signOutCurrentSession: { _ in },
      ),
      credentials: credentials,
    )

    async let firstRestore: Void = store.restore()
    async let secondRestore: Void = store.restore()
    await refreshProbe.waitUntilStarted()
    await Task.yield()

    #expect(await refreshProbe.requestCount == 1)
    await refreshProbe.succeed(with: refreshed)
    await firstRestore
    await secondRestore

    expectNoDifference(store.state, .authenticated(identity))
    #expect(credentials.session?.refreshToken == "new-refresh")
  }

  @Test
  func `preparing sign in waits for a cold refresh rotation`() async {
    let persisted = PersistedAuthSession(
      refreshToken: "old-refresh",
      userID: identity.userID,
      sessionID: identity.sessionID,
      lastValidatedAt: now.addingTimeInterval(-300),
    )
    let credentials = AuthCredentialStoreBox(session: persisted)
    let refreshProbe = AuthRefreshProbe()
    let refreshed = makeSession(accessToken: "new-access", refreshToken: "new-refresh")
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in refreshed },
        refreshSession: { token in try await refreshProbe.refresh(token: token) },
        signOutCurrentSession: { _ in },
      ),
      credentials: credentials,
    )

    let restore = Task { await store.restore() }
    await refreshProbe.waitUntilStarted()
    let prepare = Task { await store.prepareForSignIn() }
    await Task.yield()

    #expect(await refreshProbe.requestCount == 1)
    await refreshProbe.succeed(with: refreshed)
    await restore.value
    await prepare.value

    expectNoDifference(store.state, .authenticated(identity))
    #expect(credentials.session?.refreshToken == "new-refresh")
  }

  @Test
  func `cold restore runs once unless recovery explicitly retries it`() async {
    let lastValidatedAt = now.addingTimeInterval(-300)
    let persisted = PersistedAuthSession(
      refreshToken: "old-refresh",
      userID: identity.userID,
      sessionID: identity.sessionID,
      lastValidatedAt: lastValidatedAt,
    )
    let credentials = AuthCredentialStoreBox(session: persisted)
    let refreshed = makeSession(accessToken: "new-access", refreshToken: "new-refresh")
    let refreshProbe = AuthQueuedRefreshProbe(results: [
      .failure(.network),
      .success(refreshed),
    ])
    let accountCache = AuthAccountCacheBox()
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in refreshed },
        refreshSession: { token in try await refreshProbe.refresh(token: token) },
        signOutCurrentSession: { _ in },
      ),
      credentials: credentials,
      accountCache: accountCache,
    )

    await store.restore()
    await store.restore()

    #expect(await refreshProbe.requestCount == 1)
    expectNoDifference(
      store.state,
      .offline(OfflineAuthIdentity(identity: identity, lastValidatedAt: lastValidatedAt)),
    )

    await store.retryRestore()

    #expect(await refreshProbe.requestCount == 2)
    expectNoDifference(store.state, .authenticated(identity))
    #expect(credentials.session?.refreshToken == "new-refresh")
    expectNoDifference(
      accountCache.events,
      [.boundOffline(identity.userID), .refreshed(identity.userID)],
    )
  }

  @Test
  func `offline recovery keeps local access while refresh is in flight`() async {
    let lastValidatedAt = now.addingTimeInterval(-300)
    let persisted = PersistedAuthSession(
      refreshToken: "old-refresh",
      userID: identity.userID,
      sessionID: identity.sessionID,
      lastValidatedAt: lastValidatedAt,
    )
    let credentials = AuthCredentialStoreBox(session: persisted)
    let refreshed = makeSession(accessToken: "new-access", refreshToken: "new-refresh")
    let refreshProbe = AuthOfflineRecoveryRefreshProbe(refreshed: refreshed)
    let accountCache = AuthAccountCacheBox()
    accountCache.suspendNextRefresh()
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in refreshed },
        refreshSession: { token in try await refreshProbe.refresh(token: token) },
        signOutCurrentSession: { _ in },
      ),
      credentials: credentials,
      accountCache: accountCache,
    )

    await store.restore()
    let offlineState = AuthSessionState.offline(OfflineAuthIdentity(
      identity: identity,
      lastValidatedAt: lastValidatedAt,
    ))
    expectNoDifference(store.state, offlineState)

    let recovery = Task { await store.retryRestore() }
    await refreshProbe.waitUntilRecoveryStarted()

    expectNoDifference(store.state, offlineState)

    await refreshProbe.succeed()
    await accountCache.waitUntilRefreshStarted()
    expectNoDifference(store.state, .authenticated(identity))
    let recoveredAccessToken = try? await store.accessToken()
    expectNoDifference(recoveredAccessToken, "new-access")
    #expect(await refreshProbe.requestCount == 2)

    accountCache.finishRefresh()
    await recovery.value
    expectNoDifference(store.state, .authenticated(identity))
  }

  @Test
  func `a refresh nested in the recovery keeps the newer token`() async throws {
    let lastValidatedAt = now.addingTimeInterval(-300)
    let persisted = PersistedAuthSession(
      refreshToken: "old-refresh",
      userID: identity.userID,
      sessionID: identity.sessionID,
      lastValidatedAt: lastValidatedAt,
    )
    let credentials = AuthCredentialStoreBox(session: persisted)
    let recovered = makeSession(accessToken: "recovered-access", refreshToken: "recovered-refresh")
    let rotated = makeSession(accessToken: "rotated-access", refreshToken: "rotated-refresh")
    let refreshProbe = AuthQueuedRefreshProbe(results: [
      .failure(.network),
      .success(recovered),
      .success(rotated),
    ])
    let accountCache = AuthAccountCacheBox()
    accountCache.suspendNextRefresh()
    let storeBox = AuthSessionStoreBox()
    accountCache.runOnNextRefresh {
      guard let store = storeBox.value else { return }
      _ = try? await store.refreshAfterUnauthorized(rejectedAccessToken: recovered.accessToken)
    }
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in recovered },
        refreshSession: { token in try await refreshProbe.refresh(token: token) },
        signOutCurrentSession: { _ in },
      ),
      credentials: credentials,
      accountCache: accountCache,
    )
    storeBox.value = store

    await store.restore()
    let offlineState = AuthSessionState.offline(OfflineAuthIdentity(
      identity: identity,
      lastValidatedAt: lastValidatedAt,
    ))
    expectNoDifference(store.state, offlineState)

    let recovery = Task { await store.retryRestore() }
    await accountCache.waitUntilRefreshStarted()

    expectNoDifference(store.state, .authenticated(identity))
    let accessToken = try await store.accessToken()
    expectNoDifference(accessToken, rotated.accessToken)

    accountCache.finishRefresh()
    await recovery.value
    expectNoDifference(store.state, .authenticated(identity))
  }

  @Test
  func `nested revoked refresh cannot resurrect the outer recovered session`() async {
    let lastValidatedAt = now.addingTimeInterval(-300)
    let persisted = PersistedAuthSession(
      refreshToken: "old-refresh",
      userID: identity.userID,
      sessionID: identity.sessionID,
      lastValidatedAt: lastValidatedAt,
    )
    let credentials = AuthCredentialStoreBox(session: persisted)
    let recovered = makeSession(accessToken: "recovered-access", refreshToken: "recovered-refresh")
    let refreshProbe = AuthQueuedRefreshProbe(results: [
      .failure(.network),
      .success(recovered),
      .failure(.revoked),
    ])
    let accountCache = AuthAccountCacheBox()
    let storeBox = AuthSessionStoreBox()
    accountCache.runOnNextRefresh {
      guard let store = storeBox.value else { return }
      _ = try? await store.refreshAfterUnauthorized(rejectedAccessToken: recovered.accessToken)
    }
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in recovered },
        refreshSession: { token in try await refreshProbe.refresh(token: token) },
        signOutCurrentSession: { _ in },
      ),
      credentials: credentials,
      accountCache: accountCache,
    )
    storeBox.value = store

    await store.restore()
    await store.retryRestore()

    expectNoDifference(store.state, .failed(.revoked))
    #expect(credentials.session == nil)
  }

  @Test
  func `network failure restores offline identity without deleting refresh token`() async {
    let lastValidatedAt = now.addingTimeInterval(-600)
    let persisted = PersistedAuthSession(
      refreshToken: "offline-refresh",
      userID: identity.userID,
      sessionID: identity.sessionID,
      lastValidatedAt: lastValidatedAt,
    )
    let credentials = AuthCredentialStoreBox(session: persisted)
    let accountCache = AuthAccountCacheBox()
    let store = makeStore(
      api: failingAPI(.network),
      credentials: credentials,
      accountCache: accountCache,
    )

    await store.restore()

    expectNoDifference(
      store.state,
      .offline(OfflineAuthIdentity(identity: identity, lastValidatedAt: lastValidatedAt)),
    )
    expectNoDifference(credentials.session, persisted)
    expectNoDifference(accountCache.events, [.boundOffline(identity.userID)])
  }

  @Test
  func `offline sign out clears local credentials and account cache`() async {
    let persisted = PersistedAuthSession(
      refreshToken: "offline-refresh",
      userID: identity.userID,
      sessionID: identity.sessionID,
      lastValidatedAt: now.addingTimeInterval(-600),
    )
    let credentials = AuthCredentialStoreBox(session: persisted)
    let accountCache = AuthAccountCacheBox()
    let signOutProbe = AuthSignOutProbe()
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in throw AuthAPIError.network },
        refreshSession: { _ in throw AuthAPIError.network },
        signOutCurrentSession: { token in await signOutProbe.record(token) },
      ),
      credentials: credentials,
      accountCache: accountCache,
    )
    await store.restore()

    let outcome = await store.signOut()

    expectNoDifference(store.state, .signedOut)
    #expect(credentials.session == nil)
    expectNoDifference(
      outcome,
      AuthSignOutOutcome(
        scope: .currentDevice,
        localCredentialRemoval: .removed,
        serverRevocation: .notAttemptedWithoutAccessToken,
      ),
    )
    expectNoDifference(
      accountCache.events,
      [.boundOffline(identity.userID), .cleared(identity.userID)],
    )
    let signedOutTokens = await signOutProbe.tokens
    #expect(signedOutTokens.isEmpty)
  }

  @Test
  func `cold restore preserves a rotated refresh token when the system clock is behind`() async {
    let lastValidatedAt = now.addingTimeInterval(-600)
    let persisted = PersistedAuthSession(
      refreshToken: "old-refresh",
      userID: identity.userID,
      sessionID: identity.sessionID,
      lastValidatedAt: lastValidatedAt,
    )
    let credentials = AuthCredentialStoreBox(session: persisted)
    let skewedSession = makeSession(
      accessToken: "clock-skewed-access",
      refreshToken: "rotated-refresh",
    )
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in skewedSession },
        refreshSession: { _ in throw AuthRefreshClockSkewError(session: skewedSession) },
        signOutCurrentSession: { _ in },
      ),
      credentials: credentials,
    )

    await store.restore()

    expectNoDifference(store.state, .failed(.clockSkew))
    #expect(store.hasPersistedSessionForRecovery)
    expectNoDifference(
      credentials.session,
      PersistedAuthSession(
        refreshToken: "rotated-refresh",
        userID: identity.userID,
        sessionID: identity.sessionID,
        lastValidatedAt: lastValidatedAt,
      ),
    )
  }

  @Test
  func `signing out abandons a persisted session after an unrecoverable restore`() async {
    let persisted = PersistedAuthSession(
      refreshToken: "old-refresh",
      userID: identity.userID,
      sessionID: identity.sessionID,
      lastValidatedAt: now.addingTimeInterval(-600),
    )
    let credentials = AuthCredentialStoreBox(session: persisted)
    let unusedSession = makeSession(
      accessToken: "unused-access",
      refreshToken: "unused-refresh",
    )
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in unusedSession },
        refreshSession: { _ in throw AuthAPIError.configuration },
        signOutCurrentSession: { _ in },
      ),
      credentials: credentials,
    )

    await store.restore()
    expectNoDifference(store.state, .failed(.configuration))
    #expect(store.hasPersistedSessionForRecovery)

    let outcome = await store.signOut()

    expectNoDifference(store.state, .signedOut)
    expectNoDifference(outcome.serverRevocation, .notAttemptedWithoutAccessToken)
    #expect(!store.hasPersistedSessionForRecovery)
    #expect(credentials.session == nil)
    expectNoDifference(
      credentials.pendingSignOut?.pendingServerRevocations,
      [
        PendingAuthServerRevocation(
          scope: .currentDevice,
          userID: identity.userID,
          sessionID: identity.sessionID,
        )
      ],
    )
  }

  @Test
  func `the click that brings Lens back to the front doesn't sign out of a kept session`() async throws {
    let store = makeStore(
      api: failingAPI(.configuration),
      credentials: AuthCredentialStoreBox(session: PersistedAuthSession(
        refreshToken: "old-refresh",
        userID: identity.userID,
        sessionID: identity.sessionID,
        lastValidatedAt: now.addingTimeInterval(-600),
      )),
    )
    await store.restore()
    #expect(store.hasPersistedSessionForRecovery)

    let page = try await BackgroundPage(
      SignInSheet(reason: .share)
        .environment(store)
        .environment(AccountStore(client: .preview))
        .buttonsIgnoreActivatingClick(),
      size: CGSize(width: 440, height: 300),
    )
    #expect(try !page.takesActivatingClick("Use another account"))
  }

  @Test
  func `sign out after an invalidated cold restore journals the deleted session identity`() async {
    let persisted = PersistedAuthSession(
      refreshToken: "revoked-refresh",
      userID: identity.userID,
      sessionID: identity.sessionID,
      lastValidatedAt: now.addingTimeInterval(-600),
    )
    let credentials = AuthCredentialStoreBox(session: persisted)
    let unusedSession = makeSession(
      accessToken: "unused-access",
      refreshToken: "unused-refresh",
    )
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in unusedSession },
        refreshSession: { _ in throw AuthAPIError.invalidSession },
        signOutCurrentSession: { _ in },
      ),
      credentials: credentials,
    )

    await store.restore()
    expectNoDifference(store.state, .failed(.invalidSession))
    #expect(credentials.session == nil)

    let outcome = await store.signOut()

    expectNoDifference(outcome.serverRevocation, .notAttemptedWithoutAccessToken)
    expectNoDifference(
      credentials.pendingSignOut?.pendingServerRevocations,
      [
        PendingAuthServerRevocation(
          scope: .currentDevice,
          userID: identity.userID,
          sessionID: identity.sessionID,
        )
      ],
    )
  }

  @Test
  func `rate-limited cold restore preserves offline access for a delayed retry`() async {
    let persisted = PersistedAuthSession(
      refreshToken: "rate-limited-refresh",
      userID: identity.userID,
      sessionID: identity.sessionID,
      lastValidatedAt: now.addingTimeInterval(-60),
    )
    let credentials = AuthCredentialStoreBox(session: persisted)
    let store = makeStore(
      api: failingAPI(.rateLimited),
      credentials: credentials,
    )

    await store.restore()

    expectNoDifference(
      store.state,
      .offline(OfflineAuthIdentity(
        identity: identity,
        lastValidatedAt: persisted.lastValidatedAt,
        failure: .rateLimited,
      )),
    )
    expectNoDifference(credentials.session, persisted)
    #expect(store.hasPersistedSessionForRecovery)
  }

  @Test
  func `revoked restore deletes credentials and account cache`() async {
    let persisted = PersistedAuthSession(
      refreshToken: "revoked-refresh",
      userID: identity.userID,
      sessionID: identity.sessionID,
      lastValidatedAt: now.addingTimeInterval(-60),
    )
    let credentials = AuthCredentialStoreBox(session: persisted)
    let accountCache = AuthAccountCacheBox()
    let store = makeStore(
      api: failingAPI(.revoked),
      credentials: credentials,
      accountCache: accountCache,
    )

    await store.restore()

    expectNoDifference(store.state, .failed(.revoked))
    #expect(!store.hasPersistedSessionForRecovery)
    #expect(credentials.session == nil)
    expectNoDifference(accountCache.clearedUserIDs, [identity.userID])
  }

  @Test
  func `concurrent unauthorized responses share one refresh rotation`() async throws {
    let credentials = AuthCredentialStoreBox()
    let refreshProbe = AuthRefreshProbe()
    let original = makeSession(accessToken: "old-access", refreshToken: "old-refresh")
    let refreshed = makeSession(accessToken: "rotated-access", refreshToken: "rotated-refresh")
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in original },
        refreshSession: { token in
          try await refreshProbe.refresh(token: token)
        },
        signOutCurrentSession: { _ in },
      ),
      credentials: credentials,
    )
    await store.acceptProviderSession(original)

    async let first = store.refreshAfterUnauthorized(rejectedAccessToken: original.accessToken)
    async let second = store.refreshAfterUnauthorized(rejectedAccessToken: original.accessToken)
    await refreshProbe.waitUntilStarted()
    await refreshProbe.succeed(with: refreshed)

    let refreshedTokens = try await (first, second)
    let tokens = [refreshedTokens.0, refreshedTokens.1]
    expectNoDifference(tokens, ["rotated-access", "rotated-access"])
    #expect(await refreshProbe.requestCount == 1)
    let receivedTokens = await refreshProbe.receivedTokens
    expectNoDifference(receivedTokens, ["old-refresh"])
    #expect(credentials.session?.refreshToken == "rotated-refresh")
  }

  @Test
  func `access token refresh does not reenter account cache bootstrap`() async throws {
    let credentials = AuthCredentialStoreBox()
    let accountCache = AuthAccountCacheBox()
    let original = makeSession(accessToken: "old-access", refreshToken: "old-refresh")
    let refreshed = makeSession(accessToken: "new-access", refreshToken: "new-refresh")
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in original },
        refreshSession: { _ in refreshed },
        signOutCurrentSession: { _ in },
      ),
      credentials: credentials,
      accountCache: accountCache,
    )
    await store.acceptProviderSession(original)

    _ = try await store.refreshAfterUnauthorized(rejectedAccessToken: original.accessToken)

    expectNoDifference(
      accountCache.events,
      [.cleared(nil), .refreshed(identity.userID)],
    )
    expectNoDifference(store.state, .authenticated(identity))
  }

  @Test
  func `delayed unauthorized response reuses an already rotated access token`() async throws {
    let credentials = AuthCredentialStoreBox()
    let original = makeSession(accessToken: "old-access", refreshToken: "old-refresh")
    let refreshed = makeSession(accessToken: "rotated-access", refreshToken: "rotated-refresh")
    let refreshProbe = AuthQueuedRefreshProbe(results: [.success(refreshed)])
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in original },
        refreshSession: { token in try await refreshProbe.refresh(token: token) },
        signOutCurrentSession: { _ in },
      ),
      credentials: credentials,
    )
    await store.acceptProviderSession(original)

    let firstAccessToken = try await store.refreshAfterUnauthorized(rejectedAccessToken: original.accessToken)
    let delayedAccessToken = try await store.refreshAfterUnauthorized(rejectedAccessToken: original.accessToken)

    expectNoDifference(firstAccessToken, "rotated-access")
    expectNoDifference(delayedAccessToken, "rotated-access")
    #expect(await refreshProbe.requestCount == 1)
    let receivedTokens = await refreshProbe.receivedTokens
    expectNoDifference(receivedTokens, ["old-refresh"])
    #expect(credentials.session?.refreshToken == "rotated-refresh")
  }

  @Test
  func `unauthorized response for the current access token performs a new rotation`() async throws {
    let credentials = AuthCredentialStoreBox()
    let original = makeSession(accessToken: "old-access", refreshToken: "old-refresh")
    let firstRefresh = makeSession(accessToken: "first-access", refreshToken: "first-refresh")
    let secondRefresh = makeSession(accessToken: "second-access", refreshToken: "second-refresh")
    let refreshProbe = AuthQueuedRefreshProbe(results: [.success(firstRefresh), .success(secondRefresh)])
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in original },
        refreshSession: { token in try await refreshProbe.refresh(token: token) },
        signOutCurrentSession: { _ in },
      ),
      credentials: credentials,
    )
    await store.acceptProviderSession(original)

    let firstAccessToken = try await store.refreshAfterUnauthorized(rejectedAccessToken: original.accessToken)
    let secondAccessToken = try await store.refreshAfterUnauthorized(rejectedAccessToken: firstRefresh.accessToken)

    expectNoDifference(firstAccessToken, "first-access")
    expectNoDifference(secondAccessToken, "second-access")
    #expect(await refreshProbe.requestCount == 2)
    let receivedTokens = await refreshProbe.receivedTokens
    expectNoDifference(receivedTokens, ["old-refresh", "first-refresh"])
    #expect(credentials.session?.refreshToken == "second-refresh")
  }

  @Test
  func `transient refresh failure retains material for automatic recovery`() async throws {
    let credentials = AuthCredentialStoreBox()
    let accountCache = AuthAccountCacheBox()
    let original = makeSession(accessToken: "old-access", refreshToken: "old-refresh")
    let refreshed = makeSession(accessToken: "new-access", refreshToken: "new-refresh")
    let refreshProbe = AuthQueuedRefreshProbe(results: [
      .failure(.network),
      .success(refreshed),
    ])
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in original },
        refreshSession: { token in try await refreshProbe.refresh(token: token) },
        signOutCurrentSession: { _ in },
      ),
      credentials: credentials,
      accountCache: accountCache,
    )
    await store.acceptProviderSession(original)

    await #expect(throws: AuthAPIError.self) {
      try await store.refreshAfterUnauthorized(rejectedAccessToken: original.accessToken)
    }

    expectNoDifference(
      store.state,
      .offline(OfflineAuthIdentity(identity: identity, lastValidatedAt: now)),
    )
    #expect(credentials.session?.refreshToken == "old-refresh")
    expectNoDifference(
      accountCache.events,
      [.cleared(nil), .refreshed(identity.userID), .boundOffline(identity.userID)],
    )

    let recoveredAccessToken = try await store.accessToken()

    expectNoDifference(recoveredAccessToken, "new-access")
    expectNoDifference(store.state, .authenticated(identity))
    expectNoDifference(
      accountCache.events,
      [
        .cleared(nil),
        .refreshed(identity.userID),
        .boundOffline(identity.userID),
        .refreshed(identity.userID),
      ],
    )
    #expect(credentials.session?.refreshToken == "new-refresh")
    #expect(await refreshProbe.requestCount == 2)
    let receivedTokens = await refreshProbe.receivedTokens
    expectNoDifference(receivedTokens, ["old-refresh", "old-refresh"])
  }

  @Test
  func `rate limited refresh backs off before automatic recovery`() async throws {
    let credentials = AuthCredentialStoreBox()
    let accountCache = AuthAccountCacheBox()
    let retryDelay = AuthRateLimitRetryDelayProbe()
    let original = makeSession(accessToken: "old-access", refreshToken: "old-refresh")
    let refreshed = makeSession(accessToken: "new-access", refreshToken: "new-refresh")
    let refreshProbe = AuthQueuedRefreshProbe(results: [
      .failure(.rateLimited),
      .success(refreshed),
    ])
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in original },
        refreshSession: { token in try await refreshProbe.refresh(token: token) },
        signOutCurrentSession: { _ in },
      ),
      credentials: credentials,
      accountCache: accountCache,
      rateLimitedRestoreRetryDelay: { attempt in
        await retryDelay.delay(attempt: attempt)
      },
    )
    await store.acceptProviderSession(original)

    await #expect(throws: AuthAPIError.self) {
      try await store.refreshAfterUnauthorized(rejectedAccessToken: original.accessToken)
    }

    expectNoDifference(
      store.state,
      .offline(OfflineAuthIdentity(
        identity: identity,
        lastValidatedAt: now,
        failure: .rateLimited,
      )),
    )
    #expect(credentials.session?.refreshToken == "old-refresh")
    await retryDelay.waitUntilScheduled()
    let retryAttempts = await retryDelay.attempts
    expectNoDifference(retryAttempts, [0])
    #expect(await refreshProbe.requestCount == 1)
    do {
      _ = try await store.accessToken()
      Issue.record("A rate-limited token request should fail until the delayed retry runs.")
    } catch let error as AuthAPIError {
      expectNoDifference(error, .rateLimited)
    } catch {
      Issue.record("Unexpected token error: \(error)")
    }
    #expect(await refreshProbe.requestCount == 1)

    accountCache.suspendNextRefresh()
    await retryDelay.resume()
    await accountCache.waitUntilRefreshStarted()
    #expect(await refreshProbe.requestCount == 2)
    let recoveryCompletion = Task { await store.retryRestore() }
    accountCache.finishRefresh()
    await recoveryCompletion.value

    expectNoDifference(store.state, .authenticated(identity))
    #expect(credentials.session?.refreshToken == "new-refresh")
    #expect(await refreshProbe.requestCount == 2)
  }

  @Test
  func `cancelled refresh waiter does not cancel the shared rotation`() async throws {
    let credentials = AuthCredentialStoreBox()
    let refreshProbe = AuthRefreshProbe()
    let original = makeSession(accessToken: "old-access", refreshToken: "old-refresh")
    let refreshed = makeSession(accessToken: "rotated-access", refreshToken: "rotated-refresh")
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in original },
        refreshSession: { token in
          try await refreshProbe.refresh(token: token)
        },
        signOutCurrentSession: { _ in },
      ),
      credentials: credentials,
    )
    await store.acceptProviderSession(original)

    let cancelledWaiter = Task {
      try await store.refreshAfterUnauthorized(rejectedAccessToken: original.accessToken)
    }
    await refreshProbe.waitUntilStarted()
    let continuingWaiter = Task {
      try await store.refreshAfterUnauthorized(rejectedAccessToken: original.accessToken)
    }
    cancelledWaiter.cancel()
    await refreshProbe.succeed(with: refreshed)

    await #expect(throws: CancellationError.self) {
      try await cancelledWaiter.value
    }
    let continuingToken = try await continuingWaiter.value
    expectNoDifference(continuingToken, "rotated-access")
    #expect(await refreshProbe.requestCount == 1)
    #expect(credentials.session?.refreshToken == "rotated-refresh")
  }

  @Test
  func `completed refresh persists after its only waiter is cancelled`() async throws {
    let credentials = AuthCredentialStoreBox()
    let refreshProbe = AuthRefreshProbe()
    let original = makeSession(accessToken: "old-access", refreshToken: "old-refresh")
    let refreshed = makeSession(accessToken: "rotated-access", refreshToken: "rotated-refresh")
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in original },
        refreshSession: { token in
          try await refreshProbe.refresh(token: token)
        },
        signOutCurrentSession: { _ in },
      ),
      credentials: credentials,
    )
    await store.acceptProviderSession(original)

    let onlyWaiter = Task {
      try await store.refreshAfterUnauthorized(rejectedAccessToken: original.accessToken)
    }
    await refreshProbe.waitUntilStarted()
    onlyWaiter.cancel()
    await refreshProbe.succeed(with: refreshed)

    await #expect(throws: CancellationError.self) {
      try await onlyWaiter.value
    }
    #expect(credentials.session?.refreshToken == "rotated-refresh")
    #expect(await refreshProbe.requestCount == 1)
    expectNoDifference(store.state, .authenticated(identity))
    let accessToken = try await store.accessToken()
    expectNoDifference(accessToken, "rotated-access")
  }

  @Test
  func `account switch reconciles an in-flight refresh before replacing the previous account`() async {
    let credentials = AuthCredentialStoreBox()
    let refreshProbe = AuthRefreshProbe()
    let previousSession = makeSession(accessToken: "old-access", refreshToken: "old-refresh")
    let refreshedPreviousSession = makeSession(
      accessToken: "stale-access",
      refreshToken: "stale-refresh",
    )
    let nextIdentity = AuthIdentity(userID: authUUID(3), sessionID: authUUID(4))
    let nextSession = makeSession(
      accessToken: "next-access",
      refreshToken: "next-refresh",
      identity: nextIdentity,
    )
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in nextSession },
        refreshSession: { token in
          try await refreshProbe.refresh(token: token)
        },
        signOutCurrentSession: { _ in },
      ),
      credentials: credentials,
    )
    await store.acceptProviderSession(previousSession)

    let oldRefresh = Task {
      try await store.refreshAfterUnauthorized(rejectedAccessToken: previousSession.accessToken)
    }
    await refreshProbe.waitUntilStarted()
    let accountSwitch = Task { await store.acceptProviderSession(nextSession) }
    await Task.yield()
    await refreshProbe.succeed(with: refreshedPreviousSession)
    await accountSwitch.value

    _ = try? await oldRefresh.value
    #expect(await refreshProbe.requestCount == 1)
    expectNoDifference(store.state, .authenticated(nextIdentity))
    expectNoDifference(store.identity, nextIdentity)
    expectNoDifference(
      credentials.session,
      PersistedAuthSession(
        refreshToken: "next-refresh",
        userID: nextIdentity.userID,
        sessionID: nextIdentity.sessionID,
        lastValidatedAt: now,
      ),
    )
  }

  @Test
  func `newer account install keeps its credentials when an older cache clear resumes`() async {
    let credentials = AuthCredentialStoreBox()
    let accountCache = AuthAccountCacheBox()
    let previousSession = makeSession(accessToken: "old-access", refreshToken: "old-refresh")
    let firstIdentity = AuthIdentity(userID: authUUID(3), sessionID: authUUID(4))
    let firstSession = makeSession(
      accessToken: "first-access",
      refreshToken: "first-refresh",
      identity: firstIdentity,
    )
    let newestIdentity = AuthIdentity(userID: authUUID(5), sessionID: authUUID(6))
    let newestSession = makeSession(
      accessToken: "newest-access",
      refreshToken: "newest-refresh",
      identity: newestIdentity,
    )
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in firstSession },
        refreshSession: { _ in previousSession },
        signOutCurrentSession: { _ in },
      ),
      credentials: credentials,
      accountCache: accountCache,
    )
    await store.acceptProviderSession(previousSession)
    accountCache.runOnNextClear(for: identity.userID) { [weak store] in
      await store?.acceptProviderSession(newestSession)
    }

    await store.acceptProviderSession(firstSession)

    expectNoDifference(store.state, .authenticated(newestIdentity))
    expectNoDifference(
      credentials.session,
      PersistedAuthSession(
        refreshToken: "newest-refresh",
        userID: newestIdentity.userID,
        sessionID: newestIdentity.sessionID,
        lastValidatedAt: now,
      ),
    )
  }

  @Test
  func `same user reauthentication revokes the superseded session`() async {
    let credentials = AuthCredentialStoreBox()
    let signOutProbe = AuthSignOutProbe()
    let previousSession = makeSession(accessToken: "old-access", refreshToken: "old-refresh")
    let nextIdentity = AuthIdentity(userID: identity.userID, sessionID: authUUID(3))
    let nextSession = makeSession(
      accessToken: "new-access",
      refreshToken: "new-refresh",
      identity: nextIdentity,
    )
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in nextSession },
        refreshSession: { _ in previousSession },
        signOutCurrentSession: { token in await signOutProbe.record(token) },
      ),
      credentials: credentials,
    )
    await store.acceptProviderSession(previousSession)

    await store.acceptProviderSession(nextSession)

    expectNoDifference(store.state, .authenticated(nextIdentity))
    let signedOutTokens = await signOutProbe.tokens
    expectNoDifference(signedOutTokens, ["old-access"])
    #expect(credentials.session?.refreshToken == "new-refresh")
  }

  @Test
  func `cancelled account switch during prior logout preserves the previous session`() async throws {
    let credentials = AuthCredentialStoreBox()
    let accountCache = AuthAccountCacheBox()
    let logoutProbe = AuthOperationCancellationProbe()
    let previousSession = makeSession(accessToken: "old-access", refreshToken: "old-refresh")
    let nextIdentity = AuthIdentity(userID: authUUID(3), sessionID: authUUID(4))
    let nextSession = makeSession(
      accessToken: "next-access",
      refreshToken: "next-refresh",
      identity: nextIdentity,
    )
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in nextSession },
        refreshSession: { _ in previousSession },
        signOutCurrentSession: { _ in try await logoutProbe.suspend() },
      ),
      credentials: credentials,
      accountCache: accountCache,
    )
    await store.acceptProviderSession(previousSession)

    let accountSwitch = Task { await store.acceptProviderSession(nextSession) }
    await logoutProbe.waitUntilStarted()
    accountSwitch.cancel()
    await accountSwitch.value

    expectNoDifference(store.state, .authenticated(identity))
    let accessToken = try await store.accessToken()
    expectNoDifference(accessToken, "old-access")
    #expect(credentials.session?.refreshToken == "old-refresh")
    expectNoDifference(
      accountCache.events,
      [.cleared(nil), .refreshed(identity.userID)],
    )
  }

  @Test
  func `account switch completes when cancellation follows successful prior logout`() async {
    let credentials = AuthCredentialStoreBox()
    let previousSession = makeSession(accessToken: "old-access", refreshToken: "old-refresh")
    let nextIdentity = AuthIdentity(userID: authUUID(3), sessionID: authUUID(4))
    let nextSession = makeSession(
      accessToken: "next-access",
      refreshToken: "next-refresh",
      identity: nextIdentity,
    )
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in nextSession },
        refreshSession: { _ in previousSession },
        signOutCurrentSession: { _ in
          withUnsafeCurrentTask { task in
            task?.cancel()
          }
        },
      ),
      credentials: credentials,
    )
    await store.acceptProviderSession(previousSession)

    let accountSwitch = Task { await store.acceptProviderSession(nextSession) }
    await accountSwitch.value

    expectNoDifference(store.state, .authenticated(nextIdentity))
    #expect(credentials.session?.refreshToken == "next-refresh")
  }

  @Test
  func `failed OTP attempt reconciles an in-flight refresh before restoring the session`() async throws {
    let credentials = AuthCredentialStoreBox()
    let refreshProbe = AuthRefreshProbe()
    let otpProbe = AuthEmailOTPProbe()
    let original = makeSession(accessToken: "old-access", refreshToken: "old-refresh")
    let refreshed = makeSession(accessToken: "rotated-access", refreshToken: "rotated-refresh")
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in try await otpProbe.request() },
        verifyEmailOTP: { _, _ in original },
        refreshSession: { token in
          try await refreshProbe.refresh(token: token)
        },
        signOutCurrentSession: { _ in },
      ),
      credentials: credentials,
    )
    await store.acceptProviderSession(original)

    let refresh = Task {
      try await store.refreshAfterUnauthorized(rejectedAccessToken: original.accessToken)
    }
    await refreshProbe.waitUntilStarted()
    let otpRequest = Task { await store.requestEmailOTP("developer@example.com") }
    await Task.yield()

    #expect(await otpProbe.requestCount == 0)
    await refreshProbe.succeed(with: refreshed)
    await #expect(throws: CancellationError.self) {
      try await refresh.value
    }
    await otpProbe.waitUntilStarted()
    await otpProbe.fail(with: .network)
    await otpRequest.value

    expectNoDifference(store.state, .authenticated(identity))
    #expect(credentials.session?.refreshToken == "rotated-refresh")
    let recoveredAccessToken = try await store.accessToken()
    expectNoDifference(recoveredAccessToken, "rotated-access")
  }

  @Test
  func `failed OTP attempt reconciles a cold restore before restoring the session`() async throws {
    let persisted = PersistedAuthSession(
      refreshToken: "old-refresh",
      userID: identity.userID,
      sessionID: identity.sessionID,
      lastValidatedAt: now.addingTimeInterval(-300),
    )
    let credentials = AuthCredentialStoreBox(session: persisted)
    let refreshProbe = AuthRefreshProbe()
    let otpProbe = AuthEmailOTPProbe()
    let refreshed = makeSession(accessToken: "rotated-access", refreshToken: "rotated-refresh")
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in try await otpProbe.request() },
        verifyEmailOTP: { _, _ in refreshed },
        refreshSession: { token in try await refreshProbe.refresh(token: token) },
        signOutCurrentSession: { _ in },
      ),
      credentials: credentials,
    )

    let restore = Task { await store.restore() }
    await refreshProbe.waitUntilStarted()
    let otpRequest = Task { await store.requestEmailOTP("developer@example.com") }
    await Task.yield()

    #expect(await otpProbe.requestCount == 0)
    await refreshProbe.succeed(with: refreshed)
    await restore.value
    await otpProbe.waitUntilStarted()
    await otpProbe.fail(with: .network)
    await otpRequest.value

    expectNoDifference(store.state, .authenticated(identity))
    #expect(credentials.session?.refreshToken == "rotated-refresh")
    let recoveredAccessToken = try await store.accessToken()
    expectNoDifference(recoveredAccessToken, "rotated-access")
  }

  @Test
  func `sign out supersedes an authentication transition waiting for refresh`() async {
    let credentials = AuthCredentialStoreBox()
    let refreshProbe = AuthRefreshProbe()
    let previousSession = makeSession(accessToken: "old-access", refreshToken: "old-refresh")
    let refreshedSession = makeSession(accessToken: "rotated-access", refreshToken: "rotated-refresh")
    let nextIdentity = AuthIdentity(userID: authUUID(3), sessionID: authUUID(4))
    let nextSession = makeSession(
      accessToken: "next-access",
      refreshToken: "next-refresh",
      identity: nextIdentity,
    )
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in nextSession },
        refreshSession: { token in try await refreshProbe.refresh(token: token) },
        signOutCurrentSession: { _ in },
      ),
      credentials: credentials,
    )
    await store.acceptProviderSession(previousSession)

    let refresh = Task {
      try await store.refreshAfterUnauthorized(rejectedAccessToken: previousSession.accessToken)
    }
    await refreshProbe.waitUntilStarted()
    let accountSwitch = Task { await store.acceptProviderSession(nextSession) }
    await Task.yield()
    await store.signOut()
    await refreshProbe.succeed(with: refreshedSession)
    _ = try? await refresh.value
    await accountSwitch.value

    expectNoDifference(store.state, .signedOut)
    #expect(credentials.session == nil)
  }

  @Test
  func `cancelled email OTP request restores signed-out state`() async {
    let requestProbe = AuthOperationCancellationProbe()
    let session = makeSession(accessToken: "access", refreshToken: "refresh")
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in try await requestProbe.suspend() },
        verifyEmailOTP: { _, _ in session },
        refreshSession: { _ in session },
        signOutCurrentSession: { _ in },
      ),
      credentials: AuthCredentialStoreBox(),
    )
    await store.prepareForSignIn()

    let request = Task {
      await store.requestEmailOTP("developer@example.com")
    }
    await requestProbe.waitUntilStarted()
    expectNoDifference(store.state, .requestingEmailOTP)
    request.cancel()
    await request.value

    expectNoDifference(store.state, .signedOut)
  }

  @Test
  func `cancelled email OTP verification restores awaiting state`() async {
    let verificationProbe = AuthOperationCancellationProbe()
    let session = makeSession(accessToken: "access", refreshToken: "refresh")
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in
          try await verificationProbe.suspend()
          return session
        },
        refreshSession: { _ in session },
        signOutCurrentSession: { _ in },
      ),
      credentials: AuthCredentialStoreBox(),
    )
    await store.prepareForSignIn()
    await store.requestEmailOTP("developer@example.com")

    let verification = Task {
      await store.verifyEmailOTP(email: "developer@example.com", code: "123456")
    }
    await verificationProbe.waitUntilStarted()
    expectNoDifference(store.state, .verifyingEmailOTP)
    verification.cancel()
    _ = await verification.value

    expectNoDifference(store.state, .awaitingEmailOTP)
  }

  @Test(arguments: [nil, AuthAPIError.network])
  func `a sign-in that is given up leaves nobody signed in and nothing to repair`(failure: AuthAPIError?) async {
    let session = makeSession(accessToken: "access", refreshToken: "refresh")
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in
          if let failure {
            throw failure
          }
        },
        verifyEmailOTP: { _, _ in session },
        refreshSession: { _ in session },
        signOutCurrentSession: { _ in },
      ),
      credentials: AuthCredentialStoreBox(),
    )
    await store.restore()
    await store.requestEmailOTP("developer@example.com")
    expectNoDifference(store.state, failure == nil ? .awaitingEmailOTP : .failed(.network))

    store.cancelAuthentication()

    expectNoDifference(store.state, .signedOut)
  }

  @Test
  func `cancelling reauthentication restores the authenticated session`() async throws {
    let session = makeSession(accessToken: "old-access", refreshToken: "old-refresh")
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in session },
        refreshSession: { _ in session },
        signOutCurrentSession: { _ in },
      ),
      credentials: AuthCredentialStoreBox(),
    )
    await store.acceptProviderSession(session)
    await store.requestEmailOTP("developer@example.com")
    expectNoDifference(store.state, .awaitingEmailOTP)

    store.cancelAuthentication()

    expectNoDifference(store.state, .authenticated(identity))
    let accessToken = try await store.accessToken()
    expectNoDifference(accessToken, "old-access")
  }

  @Test
  func `reauthentication rejects another account before replacing local credentials`() async throws {
    let original = makeSession(accessToken: "old-access", refreshToken: "old-refresh")
    let otherIdentity = AuthIdentity(userID: authUUID(3), sessionID: authUUID(4))
    let other = makeSession(
      accessToken: "other-access",
      refreshToken: "other-refresh",
      identity: otherIdentity,
    )
    let credentials = AuthCredentialStoreBox()
    let signOutProbe = AuthSignOutProbe()
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in other },
        refreshSession: { _ in original },
        signOutCurrentSession: { token in await signOutProbe.record(token) },
      ),
      credentials: credentials,
    )
    await store.acceptProviderSession(original)
    await store.requestEmailOTP("other@example.com")

    let outcome = await store.verifyEmailOTP(
      email: "other@example.com",
      code: "123456",
      expectedUserID: identity.userID,
    )

    expectNoDifference(outcome, .accountMismatch)
    expectNoDifference(store.state, .authenticated(identity))
    let accessToken = try await store.accessToken()
    let signedOutTokens = await signOutProbe.tokens
    expectNoDifference(accessToken, "old-access")
    expectNoDifference(credentials.session?.refreshToken, "old-refresh")
    expectNoDifference(signedOutTokens, ["other-access"])
  }

  @Test
  func `failed email OTP request restores the authenticated session`() async throws {
    let session = makeSession(accessToken: "old-access", refreshToken: "old-refresh")
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in throw AuthAPIError.network },
        verifyEmailOTP: { _, _ in session },
        refreshSession: { _ in session },
        signOutCurrentSession: { _ in },
      ),
      credentials: AuthCredentialStoreBox(),
    )
    await store.acceptProviderSession(session)

    await store.requestEmailOTP("developer@example.com")

    expectNoDifference(store.state, .authenticated(identity))
    expectNoDifference(store.identity, identity)
    let accessToken = try await store.accessToken()
    expectNoDifference(accessToken, "old-access")
  }

  @Test
  func `failed email OTP verification restores the authenticated session`() async throws {
    let session = makeSession(accessToken: "old-access", refreshToken: "old-refresh")
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in throw AuthAPIError.invalidOTP },
        refreshSession: { _ in session },
        signOutCurrentSession: { _ in },
      ),
      credentials: AuthCredentialStoreBox(),
    )
    await store.acceptProviderSession(session)
    await store.requestEmailOTP("developer@example.com")

    _ = await store.verifyEmailOTP(email: "developer@example.com", code: "123456")

    expectNoDifference(store.state, .authenticated(identity))
    expectNoDifference(store.identity, identity)
    let accessToken = try await store.accessToken()
    expectNoDifference(accessToken, "old-access")
  }

  @Test
  func `failed email OTP verification restores the offline identity from before the OTP request`() async {
    let lastValidatedAt = now.addingTimeInterval(-600)
    let persisted = PersistedAuthSession(
      refreshToken: "offline-refresh",
      userID: identity.userID,
      sessionID: identity.sessionID,
      lastValidatedAt: lastValidatedAt,
    )
    let credentials = AuthCredentialStoreBox(session: persisted)
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in throw AuthAPIError.invalidOTP },
        refreshSession: { _ in throw AuthAPIError.network },
        signOutCurrentSession: { _ in },
      ),
      credentials: credentials,
    )
    await store.restore()

    await store.requestEmailOTP("developer@example.com")
    expectNoDifference(store.state, .awaitingEmailOTP)
    _ = await store.verifyEmailOTP(email: "developer@example.com", code: "expired")

    expectNoDifference(
      store.state,
      .offline(OfflineAuthIdentity(identity: identity, lastValidatedAt: lastValidatedAt)),
    )
    expectNoDifference(credentials.session, persisted)
    #expect(store.identity == identity)
  }

  @Test
  func `failed email OTP request preserves warm offline recovery`() async throws {
    let original = makeSession(accessToken: "old-access", refreshToken: "old-refresh")
    let refreshed = makeSession(accessToken: "new-access", refreshToken: "new-refresh")
    let refreshProbe = AuthQueuedRefreshProbe(results: [
      .failure(.network),
      .success(refreshed),
    ])
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in throw AuthAPIError.network },
        verifyEmailOTP: { _, _ in original },
        refreshSession: { token in try await refreshProbe.refresh(token: token) },
        signOutCurrentSession: { _ in },
      ),
      credentials: AuthCredentialStoreBox(),
    )
    await store.acceptProviderSession(original)
    _ = try? await store.refreshAfterUnauthorized(rejectedAccessToken: original.accessToken)

    await store.requestEmailOTP("developer@example.com")

    expectNoDifference(
      store.state,
      .offline(OfflineAuthIdentity(identity: identity, lastValidatedAt: now)),
    )
    let accessToken = try await store.accessToken()
    expectNoDifference(accessToken, "new-access")
    #expect(await refreshProbe.requestCount == 2)
  }

  @Test
  func `successful account change refreshes caches after installing the new session`() async {
    let credentials = AuthCredentialStoreBox()
    let accountCache = AuthAccountCacheBox()
    let session = makeSession(accessToken: "access", refreshToken: "refresh")
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in session },
        refreshSession: { _ in session },
        signOutCurrentSession: { _ in },
      ),
      credentials: credentials,
      accountCache: accountCache,
    )

    await store.acceptProviderSession(session)

    expectNoDifference(
      accountCache.events,
      [.cleared(nil), .refreshed(identity.userID)],
    )
    expectNoDifference(store.state, .authenticated(identity))
  }

  @Test
  func `failed account switch clears the previous account cache`() async {
    let credentials = AuthCredentialStoreBox()
    let accountCache = AuthAccountCacheBox()
    let previousSession = makeSession(accessToken: "old-access", refreshToken: "old-refresh")
    let nextIdentity = AuthIdentity(userID: authUUID(3), sessionID: authUUID(4))
    let nextSession = makeSession(
      accessToken: "new-access",
      refreshToken: "new-refresh",
      identity: nextIdentity,
    )
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in nextSession },
        refreshSession: { _ in previousSession },
        signOutCurrentSession: { _ in },
      ),
      credentials: credentials,
      accountCache: accountCache,
    )
    await store.acceptProviderSession(previousSession)
    credentials.setFailsSave(true)

    await store.acceptProviderSession(nextSession)

    expectNoDifference(store.state, .failed(.keychain))
    #expect(credentials.session == nil)
    expectNoDifference(
      accountCache.events,
      [.cleared(nil), .refreshed(identity.userID), .cleared(identity.userID)],
    )
  }

  @Test
  func `refresh persistence failure fails closed instead of exposing authenticated state`() async {
    let credentials = AuthCredentialStoreBox()
    let signOutProbe = AuthSignOutProbe()
    let original = makeSession(accessToken: "old-access", refreshToken: "old-refresh")
    let refreshed = makeSession(accessToken: "new-access", refreshToken: "new-refresh")
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in original },
        refreshSession: { _ in refreshed },
        signOutCurrentSession: { token in
          await signOutProbe.record(token)
        },
      ),
      credentials: credentials,
    )
    await store.acceptProviderSession(original)
    credentials.setFailsSave(true)

    await #expect(throws: AuthCredentialStoreError.self) {
      try await store.refreshAfterUnauthorized(rejectedAccessToken: original.accessToken)
    }

    expectNoDifference(store.state, .failed(.keychain))
    #expect(credentials.session == nil)
    let signedOutTokens = await signOutProbe.tokens
    expectNoDifference(signedOutTokens, ["new-access"])
  }

  @Test
  func `sign out clears local state before current device server logout`() async {
    let credentials = AuthCredentialStoreBox()
    let accountCache = AuthAccountCacheBox()
    let signOutProbe = AuthSignOutProbe()
    let session = makeSession(accessToken: "logout-access", refreshToken: "logout-refresh")
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in session },
        refreshSession: { _ in session },
        signOutCurrentSession: { token in
          await signOutProbe.record(token)
        },
      ),
      credentials: credentials,
      accountCache: accountCache,
    )
    await store.acceptProviderSession(session)

    let outcome = await store.signOut()

    expectNoDifference(store.state, .signedOut)
    #expect(credentials.session == nil)
    #expect(outcome.isComplete)
    expectNoDifference(accountCache.clearedUserIDs, [nil, identity.userID])
    let signedOutTokens = await signOutProbe.tokens
    expectNoDifference(signedOutTokens, ["logout-access"])
  }

  @Test
  func `sign out everywhere clears local state and requests global revocation`() async {
    let credentials = AuthCredentialStoreBox()
    let accountCache = AuthAccountCacheBox()
    let globalSignOutProbe = AuthSignOutProbe()
    let session = makeSession(accessToken: "global-access", refreshToken: "global-refresh")
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in session },
        refreshSession: { _ in session },
        signOutCurrentSession: { _ in },
        signOutAllSessions: { token in
          await globalSignOutProbe.record(token)
        },
      ),
      credentials: credentials,
      accountCache: accountCache,
    )
    await store.acceptProviderSession(session)

    let outcome = await store.signOutEverywhere()

    expectNoDifference(store.state, .signedOut)
    #expect(credentials.session == nil)
    expectNoDifference(outcome.scope, .allDevices)
    expectNoDifference(outcome.serverRevocation, .revoked)
    expectNoDifference(accountCache.clearedUserIDs, [nil, identity.userID])
    let signedOutTokens = await globalSignOutProbe.tokens
    expectNoDifference(signedOutTokens, ["global-access"])
  }

  @Test
  func `a successful final journal checkpoint clears an intermediate save failure`() async {
    let credentials = AuthCredentialStoreBox()
    let session = makeSession(accessToken: "logout-access", refreshToken: "logout-refresh")
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in session },
        refreshSession: { _ in session },
        signOutCurrentSession: { _ in },
      ),
      credentials: credentials,
    )
    await store.acceptProviderSession(session)
    credentials.setPendingSignOutSaveFailureAttempts([2])

    let outcome = await store.signOut()

    expectNoDifference(store.state, .signedOut)
    expectNoDifference(outcome.localCredentialRemoval, .removed)
    #expect(outcome.isComplete)
    #expect(!store.hasPendingSignOutCleanup)
    #expect(!credentials.hasPendingSignOut)
  }

  @Test
  func `sign out retries its journal after fallback credential deletion`() async {
    let credentials = AuthCredentialStoreBox()
    let session = makeSession(accessToken: "logout-access", refreshToken: "logout-refresh")
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in session },
        refreshSession: { _ in session },
        signOutCurrentSession: { _ in throw AuthAPIError.network },
      ),
      credentials: credentials,
    )
    await store.acceptProviderSession(session)
    credentials.setPendingSignOutSaveFailureAttempts([1])

    let outcome = await store.signOut()

    expectNoDifference(store.state, .signedOut)
    expectNoDifference(outcome.localCredentialRemoval, .removed)
    expectNoDifference(outcome.serverRevocation, .failed)
    #expect(credentials.session == nil)
    #expect(credentials.pendingSignOut?.localCredentialRemovalPending == false)
    #expect(credentials.pendingSignOut?.accountCacheClearPending == false)
    #expect(credentials.pendingSignOut?.serverRevocationPending == true)
  }

  @Test
  func `sign out preserves an unreadable prior revocation journal`() async {
    let credentials = AuthCredentialStoreBox()
    let session = makeSession(accessToken: "logout-access", refreshToken: "logout-refresh")
    let priorJournal = PendingAuthSignOut(
      scope: .allDevices,
      userID: authUUID(3),
      localCredentialRemovalPending: false,
      accountCacheClearPending: false,
      serverRevocationPending: true,
    )
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in session },
        refreshSession: { _ in session },
        signOutCurrentSession: { _ in },
      ),
      credentials: credentials,
    )
    await store.acceptProviderSession(session)
    credentials.setPendingSignOut(priorJournal)
    credentials.setFailsPendingSignOutLoad(true)

    let outcome = await store.signOut()

    expectNoDifference(store.state, .failed(.keychain))
    expectNoDifference(outcome.localCredentialRemoval, .pendingCleanup)
    #expect(credentials.session == nil)
    expectNoDifference(credentials.pendingSignOut, priorJournal)
  }

  @Test
  func `failed Keychain deletion fences the old session across relaunch until cleanup succeeds`() async {
    let credentials = AuthCredentialStoreBox()
    let accountCache = AuthAccountCacheBox()
    let refreshProbe = AuthQueuedRefreshProbe(results: [.success(
      makeSession(accessToken: "restored-access", refreshToken: "restored-refresh")
    )])
    let session = makeSession(accessToken: "logout-access", refreshToken: "logout-refresh")
    let api = AuthAPIClient(
      requestEmailOTP: { _ in },
      verifyEmailOTP: { _, _ in session },
      refreshSession: { token in try await refreshProbe.refresh(token: token) },
      signOutCurrentSession: { _ in },
    )
    let store = makeStore(api: api, credentials: credentials, accountCache: accountCache)
    await store.acceptProviderSession(session)
    credentials.setFailsDelete(true)

    let outcome = await store.signOut()

    expectNoDifference(store.state, .failed(.keychain))
    expectNoDifference(outcome.localCredentialRemoval, .pendingCleanup)
    #expect(store.hasPendingSignOutCleanup)
    #expect(credentials.hasPendingDeletion)
    #expect(credentials.session?.refreshToken == "logout-refresh")
    expectNoDifference(accountCache.clearedUserIDs, [nil, identity.userID])

    let relaunchedStore = makeStore(api: api, credentials: credentials, accountCache: accountCache)
    await relaunchedStore.restore()

    expectNoDifference(relaunchedStore.state, .failed(.keychain))
    #expect(relaunchedStore.hasPendingSignOutCleanup)
    #expect(await refreshProbe.requestCount == 0)

    credentials.setFailsDelete(false)
    #expect(await relaunchedStore.retryPendingSignOutCleanup())
    expectNoDifference(relaunchedStore.state, .signedOut)
    #expect(!relaunchedStore.hasPendingSignOutCleanup)
    #expect(!credentials.hasPendingDeletion)
    #expect(credentials.session == nil)
  }

  @Test
  func `server revocation failure is reported after local sign out succeeds`() async {
    let credentials = AuthCredentialStoreBox()
    let session = makeSession(accessToken: "logout-access", refreshToken: "logout-refresh")
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in session },
        refreshSession: { _ in session },
        signOutCurrentSession: { _ in throw AuthAPIError.network },
      ),
      credentials: credentials,
    )
    await store.acceptProviderSession(session)

    let outcome = await store.signOut()

    expectNoDifference(store.state, .signedOut)
    expectNoDifference(outcome.localCredentialRemoval, .removed)
    expectNoDifference(outcome.serverRevocation, .failed)
    #expect(!outcome.isComplete)
    #expect(credentials.session == nil)
    #expect(!credentials.hasPendingDeletion)
  }

  @Test
  func `server revocation failure remains visible after relaunch without restoring old credentials`() async {
    let credentials = AuthCredentialStoreBox()
    let refreshProbe = AuthQueuedRefreshProbe(results: [.success(
      makeSession(accessToken: "restored-access", refreshToken: "restored-refresh")
    )])
    let session = makeSession(accessToken: "logout-access", refreshToken: "logout-refresh")
    let api = AuthAPIClient(
      requestEmailOTP: { _ in },
      verifyEmailOTP: { _, _ in session },
      refreshSession: { token in try await refreshProbe.refresh(token: token) },
      signOutCurrentSession: { _ in throw AuthAPIError.network },
    )
    let store = makeStore(api: api, credentials: credentials)
    await store.acceptProviderSession(session)

    _ = await store.signOut()

    let relaunchedStore = makeStore(api: api, credentials: credentials)
    await relaunchedStore.restore()

    expectNoDifference(relaunchedStore.state, .signedOut)
    #expect(relaunchedStore.hasUnresolvedServerRevocation)
    #expect(!relaunchedStore.hasPendingSignOutCleanup)
    #expect(await refreshProbe.requestCount == 0)
  }

  @Test
  func `sign out during reauthentication journals the active session identity`() async {
    let requestProbe = AuthOperationCancellationProbe()
    let credentials = AuthCredentialStoreBox()
    let session = makeSession(accessToken: "active-access", refreshToken: "active-refresh")
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in try await requestProbe.suspend() },
        verifyEmailOTP: { _, _ in session },
        refreshSession: { _ in session },
        signOutCurrentSession: { _ in throw AuthAPIError.network },
      ),
      credentials: credentials,
    )
    await store.acceptProviderSession(session)
    let reauthentication = Task { await store.requestEmailOTP("developer@example.com") }
    await requestProbe.waitUntilStarted()
    expectNoDifference(store.state, .requestingEmailOTP)

    let outcome = await store.signOut()
    reauthentication.cancel()
    await reauthentication.value

    expectNoDifference(outcome.serverRevocation, .failed)
    expectNoDifference(
      credentials.pendingSignOut?.pendingServerRevocations,
      [
        PendingAuthServerRevocation(
          scope: .currentDevice,
          userID: identity.userID,
          sessionID: identity.sessionID,
        )
      ],
    )
  }

  @Test
  func `a new session escalates an unresolved device revocation to the whole account`() async {
    let credentials = AuthCredentialStoreBox()
    let currentSignOut = AuthSignOutProbe()
    let globalSignOut = AuthSignOutProbe()
    let firstSession = makeSession(accessToken: "first-access", refreshToken: "first-refresh")
    let replacementIdentity = AuthIdentity(
      userID: identity.userID,
      sessionID: authUUID(4),
    )
    let replacementSession = makeSession(
      accessToken: "replacement-access",
      refreshToken: "replacement-refresh",
      identity: replacementIdentity,
    )
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in replacementSession },
        refreshSession: { _ in replacementSession },
        signOutCurrentSession: { token in
          await currentSignOut.record(token)
          throw AuthAPIError.network
        },
        signOutAllSessions: { token in await globalSignOut.record(token) },
      ),
      credentials: credentials,
    )
    await store.acceptProviderSession(firstSession)
    let firstOutcome = await store.signOut()
    expectNoDifference(firstOutcome.serverRevocation, .failed)

    await store.acceptProviderSession(replacementSession)
    let replacementOutcome = await store.signOut()

    expectNoDifference(replacementOutcome.scope, .allDevices)
    expectNoDifference(replacementOutcome.serverRevocation, .revoked)
    let currentTokens = await currentSignOut.tokens
    let globalTokens = await globalSignOut.tokens
    expectNoDifference(currentTokens, ["first-access"])
    expectNoDifference(globalTokens, ["replacement-access"])
    #expect(!credentials.hasPendingSignOut)
    #expect(!store.hasUnresolvedServerRevocation)
  }

  @Test
  func `account deletion success performs only local sign out cleanup`() async {
    let credentials = AuthCredentialStoreBox()
    let signOutProbe = AuthSignOutProbe()
    let session = makeSession(accessToken: "deleted-access", refreshToken: "deleted-refresh")
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in session },
        refreshSession: { _ in session },
        signOutCurrentSession: { token in
          await signOutProbe.record(token)
        },
      ),
      credentials: credentials,
    )
    await store.acceptProviderSession(session)

    let outcome = await store.signOutAfterAccountDeletion()

    #expect(outcome.isComplete)
    #expect(!store.hasUnresolvedServerRevocation)
    #expect(credentials.session == nil)
    let signedOutTokens = await signOutProbe.tokens
    expectNoDifference(signedOutTokens, [])
  }

  @Test
  func `sign out stays authenticated when journal and Keychain boundaries both fail`() async {
    let credentials = AuthCredentialStoreBox()
    let session = makeSession(accessToken: "active-access", refreshToken: "active-refresh")
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in session },
        refreshSession: { _ in session },
        signOutCurrentSession: { _ in },
      ),
      credentials: credentials,
    )
    await store.acceptProviderSession(session)
    credentials.setFailsSave(true)
    credentials.setFailsDelete(true)

    let outcome = await store.signOut()

    expectNoDifference(store.state, .authenticated(identity))
    expectNoDifference(outcome.localCredentialRemoval, .notRemoved)
    expectNoDifference(outcome.serverRevocation, .notAttemptedLocalFailure)
    #expect(credentials.session?.refreshToken == "active-refresh")
  }

  @Test
  func `pending global revocation is retained across a later ordinary sign out`() async {
    let credentials = AuthCredentialStoreBox()
    let globalSignOut = AuthFailOnceSignOutProbe()
    let firstSession = makeSession(accessToken: "first-access", refreshToken: "first-refresh")
    let secondSession = makeSession(accessToken: "second-access", refreshToken: "second-refresh")
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in secondSession },
        refreshSession: { _ in secondSession },
        signOutCurrentSession: { _ in },
        signOutAllSessions: { token in
          try await globalSignOut.signOut(token)
        },
      ),
      credentials: credentials,
    )
    await store.acceptProviderSession(firstSession)
    let firstOutcome = await store.signOutEverywhere()
    expectNoDifference(firstOutcome.serverRevocation, .failed)

    await store.acceptProviderSession(secondSession)
    let secondOutcome = await store.signOut()

    expectNoDifference(secondOutcome.scope, .allDevices)
    expectNoDifference(secondOutcome.serverRevocation, .revoked)
    let globallySignedOutTokens = await globalSignOut.recordedTokens()
    expectNoDifference(globallySignedOutTokens, ["first-access", "second-access"])
    #expect(!store.hasUnresolvedServerRevocation)
  }

  @Test
  func `pending global revocation is not applied with another accounts token`() async {
    let credentials = AuthCredentialStoreBox()
    let currentSignOut = AuthSignOutProbe()
    let globalSignOut = AuthSignOutProbe()
    let otherIdentity = AuthIdentity(userID: authUUID(3), sessionID: authUUID(4))
    let otherSession = makeSession(
      accessToken: "other-access",
      refreshToken: "other-refresh",
      identity: otherIdentity,
    )
    credentials.setPendingSignOut(PendingAuthSignOut(
      scope: .allDevices,
      userID: identity.userID,
      localCredentialRemovalPending: false,
      accountCacheClearPending: false,
      serverRevocationPending: true,
    ))
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in otherSession },
        refreshSession: { _ in otherSession },
        signOutCurrentSession: { token in await currentSignOut.record(token) },
        signOutAllSessions: { token in await globalSignOut.record(token) },
      ),
      credentials: credentials,
    )
    await store.acceptProviderSession(otherSession)

    let outcome = await store.signOut()

    expectNoDifference(outcome.scope, .currentDevice)
    let currentTokens = await currentSignOut.tokens
    let globalTokens = await globalSignOut.tokens
    expectNoDifference(currentTokens, ["other-access"])
    expectNoDifference(globalTokens, [])
    expectNoDifference(
      credentials.pendingSignOut?.pendingServerRevocations,
      [PendingAuthServerRevocation(scope: .allDevices, userID: identity.userID)],
    )
    #expect(store.hasUnresolvedServerRevocation)
  }

  @Test
  func `concurrent global sign out upgrades the active local transaction`() async {
    let credentials = AuthCredentialStoreBox()
    let currentSignOut = AuthSignOutSuspensionProbe()
    let globalSignOut = AuthSignOutProbe()
    let session = makeSession(accessToken: "active-access", refreshToken: "active-refresh")
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in session },
        refreshSession: { _ in session },
        signOutCurrentSession: { token in await currentSignOut.signOut(token) },
        signOutAllSessions: { token in await globalSignOut.record(token) },
      ),
      credentials: credentials,
    )
    await store.acceptProviderSession(session)

    let currentTask = Task { await store.signOut() }
    await currentSignOut.waitUntilStarted()
    let globalTask = Task { await store.signOutEverywhere() }
    await Task.yield()
    await currentSignOut.resume()
    let currentOutcome = await currentTask.value
    let globalOutcome = await globalTask.value

    expectNoDifference(currentOutcome.scope, .allDevices)
    expectNoDifference(globalOutcome.scope, .allDevices)
    let currentTokens = await currentSignOut.recordedTokens()
    let globalTokens = await globalSignOut.tokens
    expectNoDifference(currentTokens, ["active-access"])
    expectNoDifference(globalTokens, ["active-access"])
    #expect(!credentials.hasPendingSignOut)
    #expect(!store.hasUnresolvedServerRevocation)
  }

  @Test
  func `authentication waits for an active sign out transaction`() async {
    let credentials = AuthCredentialStoreBox()
    let currentSignOut = AuthSignOutSuspensionProbe()
    let original = makeSession(accessToken: "original-access", refreshToken: "original-refresh")
    let replacementIdentity = AuthIdentity(userID: authUUID(3), sessionID: authUUID(4))
    let replacement = makeSession(
      accessToken: "replacement-access",
      refreshToken: "replacement-refresh",
      identity: replacementIdentity,
    )
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in replacement },
        refreshSession: { _ in replacement },
        signOutCurrentSession: { token in await currentSignOut.signOut(token) },
      ),
      credentials: credentials,
    )
    await store.acceptProviderSession(original)

    let signOutTask = Task { await store.signOut() }
    await currentSignOut.waitUntilStarted()
    let authenticationTask = Task { await store.acceptProviderSession(replacement) }
    await Task.yield()

    #expect(credentials.session == nil)
    await currentSignOut.resume()
    _ = await signOutTask.value
    await authenticationTask.value

    expectNoDifference(credentials.session?.identity, replacementIdentity)
  }

  @Test
  func `failed global revocations remain durable for both accounts`() async {
    let credentials = AuthCredentialStoreBox()
    let otherIdentity = AuthIdentity(userID: authUUID(3), sessionID: authUUID(4))
    let otherSession = makeSession(
      accessToken: "other-access",
      refreshToken: "other-refresh",
      identity: otherIdentity,
    )
    credentials.setPendingSignOut(PendingAuthSignOut(
      scope: .allDevices,
      userID: identity.userID,
      localCredentialRemovalPending: false,
      accountCacheClearPending: false,
      serverRevocationPending: true,
    ))
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in otherSession },
        refreshSession: { _ in otherSession },
        signOutCurrentSession: { _ in throw AuthAPIError.network },
        signOutAllSessions: { _ in throw AuthAPIError.network },
      ),
      credentials: credentials,
    )
    await store.acceptProviderSession(otherSession)

    let outcome = await store.signOutEverywhere()

    expectNoDifference(outcome.serverRevocation, .failed)
    expectNoDifference(
      credentials.pendingSignOut?.pendingServerRevocations,
      [
        PendingAuthServerRevocation(
          scope: .allDevices,
          userID: otherIdentity.userID,
          sessionID: otherIdentity.sessionID,
        ),
        PendingAuthServerRevocation(scope: .allDevices, userID: identity.userID),
      ],
    )
    #expect(store.hasUnresolvedServerRevocation)
  }

  @Test
  func `journal clear failure is reported as pending cleanup`() async {
    let credentials = AuthCredentialStoreBox()
    let session = makeSession(accessToken: "active-access", refreshToken: "active-refresh")
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in session },
        refreshSession: { _ in session },
        signOutCurrentSession: { _ in },
      ),
      credentials: credentials,
    )
    await store.acceptProviderSession(session)
    credentials.setFailsPendingSignOutClear(true)

    let outcome = await store.signOut()

    expectNoDifference(outcome.localCredentialRemoval, .pendingCleanup)
    expectNoDifference(outcome.serverRevocation, .revoked)
    #expect(!outcome.isComplete)
    #expect(store.hasPendingSignOutCleanup)
    #expect(credentials.hasPendingSignOut)
  }

  @Test
  func `retry local cleanup completes a cache-only transaction`() async {
    let credentials = AuthCredentialStoreBox()
    let accountCache = AuthAccountCacheBox()
    credentials.setPendingSignOut(PendingAuthSignOut(
      scope: .currentDevice,
      userID: identity.userID,
      localCredentialRemovalPending: false,
      accountCacheClearPending: true,
      serverRevocationPending: false,
    ))
    let store = makeStore(
      api: .unavailable,
      credentials: credentials,
      accountCache: accountCache,
    )

    #expect(await store.retryPendingSignOutCleanup())

    expectNoDifference(accountCache.clearedUserIDs, [identity.userID])
    #expect(!credentials.hasPendingSignOut)
  }

  @Test
  func `retry keeps the journal when credential deletion still fails`() async {
    let persisted = PersistedAuthSession(
      refreshToken: "old-refresh",
      userID: identity.userID,
      sessionID: identity.sessionID,
      lastValidatedAt: now,
    )
    let credentials = AuthCredentialStoreBox(session: persisted)
    credentials.setPendingSignOut(PendingAuthSignOut(
      scope: .currentDevice,
      userID: identity.userID,
      localCredentialRemovalPending: true,
      accountCacheClearPending: true,
      serverRevocationPending: false,
    ))
    credentials.setFailsDelete(true)
    let store = makeStore(api: .unavailable, credentials: credentials)

    #expect(await !(store.retryPendingSignOutCleanup()))

    #expect(credentials.session == persisted)
    #expect(credentials.hasPendingSignOut)
    #expect(store.hasPendingSignOutCleanup)
    expectNoDifference(store.state, .failed(.keychain))
  }

  @Test
  func `corrupt sign out journal clears credentials instead of restoring them`() async {
    let persisted = PersistedAuthSession(
      refreshToken: "old-refresh",
      userID: identity.userID,
      sessionID: identity.sessionID,
      lastValidatedAt: now,
    )
    let credentials = AuthCredentialStoreBox(session: persisted)
    let accountCache = AuthAccountCacheBox()
    let refreshProbe = AuthQueuedRefreshProbe(results: [.success(
      makeSession(accessToken: "restored-access", refreshToken: "restored-refresh")
    )])
    let verifiedSession = makeSession(
      accessToken: "verified-access",
      refreshToken: "verified-refresh",
    )
    credentials.setFailsPendingSignOutLoad(true)
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in verifiedSession },
        refreshSession: { token in try await refreshProbe.refresh(token: token) },
        signOutCurrentSession: { _ in },
      ),
      credentials: credentials,
      accountCache: accountCache,
    )

    await store.restore()

    expectNoDifference(store.state, .signedOut)
    #expect(credentials.session == nil)
    #expect(await refreshProbe.requestCount == 0)
    expectNoDifference(accountCache.clearedUserIDs, [nil])
  }

  @Test
  func `corrupt sign out journal remains when credential deletion fails`() async {
    let persisted = PersistedAuthSession(
      refreshToken: "old-refresh",
      userID: identity.userID,
      sessionID: identity.sessionID,
      lastValidatedAt: now,
    )
    let credentials = AuthCredentialStoreBox(session: persisted)
    credentials.setPendingSignOut(PendingAuthSignOut(
      scope: .currentDevice,
      userID: identity.userID,
      localCredentialRemovalPending: true,
      accountCacheClearPending: true,
      serverRevocationPending: false,
    ))
    credentials.setFailsPendingSignOutLoad(true)
    credentials.setFailsDelete(true)
    let store = makeStore(api: .unavailable, credentials: credentials)

    await store.restore()

    #expect(credentials.session == persisted)
    #expect(credentials.hasPendingSignOut)
    #expect(store.hasPendingSignOutCleanup)
    expectNoDifference(store.state, .failed(.keychain))
  }

  @Test
  func `authorization callback accepts exact origin once and rejects fragments`() async throws {
    let store = makeStore(api: .unavailable, credentials: AuthCredentialStoreBox())
    let callbackURL = try #require(URL(string: "lens://auth/callback?code=opaque-code&state=csrf"))

    await store.restore()

    expectNoDifference(store.receiveAuthorizationCallback(callbackURL), .accepted)
    let reorderedCallbackURL = try #require(URL(
      string: "lens://auth/callback?state=csrf&code=opaque-code&delivery=application"
    ))
    expectNoDifference(store.receiveAuthorizationCallback(reorderedCallbackURL), .duplicate)
    expectNoDifference(
      store.consumeAuthorizationCallback()?.payload,
      .authorizationCode(code: "opaque-code", state: "csrf"),
    )

    let fragmentURL = try #require(URL(string: "lens://auth/callback#access_token=secret"))
    expectNoDifference(
      store.receiveAuthorizationCallback(fragmentURL),
      .rejected(.fragmentNotAllowed),
    )
    expectNoDifference(
      AuthAuthorizationCallback.diagnosticShape(of: fragmentURL),
      "query=none, fragment=access_token",
    )
    expectNoDifference(store.state, .failed(.invalidCallback))

    let mixedURL = try #require(URL(
      string: "lens://auth/callback?code=secret-code&state=secret-state#refresh_token=secret&custom=secret"
    ))
    expectNoDifference(
      AuthAuthorizationCallback.diagnosticShape(of: mixedURL),
      "query=code,state, fragment=other,refresh_token",
    )

    let duplicateURL = try #require(URL(string: "lens://auth/callback?code&code=second"))
    expectNoDifference(
      store.receiveAuthorizationCallback(duplicateURL),
      .rejected(.duplicateParameter),
    )
  }

  @Test
  func `malformed callback preserves an active email OTP flow`() async throws {
    let session = makeSession(accessToken: "access", refreshToken: "refresh")
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in session },
        refreshSession: { _ in session },
        signOutCurrentSession: { _ in },
      ),
      credentials: AuthCredentialStoreBox(),
    )
    await store.prepareForSignIn()
    await store.requestEmailOTP("developer@example.com")
    let malformedURL = try #require(URL(string: "lens://untrusted/callback?code=opaque-code"))

    expectNoDifference(
      store.receiveAuthorizationCallback(malformedURL),
      .rejected(.unexpectedOrigin),
    )
    expectNoDifference(store.state, .awaitingEmailOTP)

    _ = await store.verifyEmailOTP(email: "developer@example.com", code: "123456")
    expectNoDifference(store.state, .authenticated(identity))
  }

  @Test
  func `malformed callback preserves an authenticated session`() async throws {
    let credentials = AuthCredentialStoreBox()
    let session = makeSession(accessToken: "access", refreshToken: "refresh")
    let store = makeStore(api: .unavailable, credentials: credentials)
    await store.acceptProviderSession(session)
    let malformedURL = try #require(URL(string: "lens://untrusted/callback?code=opaque-code"))

    expectNoDifference(
      store.receiveAuthorizationCallback(malformedURL),
      .rejected(.unexpectedOrigin),
    )
    expectNoDifference(store.state, .authenticated(identity))
    expectNoDifference(store.identity, identity)
  }

  @Test
  func `credential comparison uses the serialized keychain representation`() throws {
    let fractional = PersistedAuthSession(
      refreshToken: "refresh",
      userID: identity.userID,
      sessionID: identity.sessionID,
      lastValidatedAt: Date(timeIntervalSince1970: 1000.75),
    )
    let keychainRoundTrip = try PersistedAuthSessionCodec.decode(
      PersistedAuthSessionCodec.encode(fractional)
    )

    #expect(PersistedAuthSessionCodec.hasSameSerializedRepresentation(fractional, keychainRoundTrip))
  }

  @Test
  func `credential namespace isolates Supabase origins`() throws {
    let productionURL = try #require(URL(string: "https://project.supabase.co"))
    let developmentURL = try #require(URL(string: "http://localhost:54321"))

    let production = AuthCredentialStoreNamespace.supabase(
      bundleIdentifier: "com.whitehyun.Lens",
      baseURL: productionURL,
    )
    let development = AuthCredentialStoreNamespace.supabase(
      bundleIdentifier: "com.whitehyun.Lens",
      baseURL: developmentURL,
    )

    #expect(production.service == development.service)
    #expect(production.account != development.account)
  }

  @Test
  func `sign out journal distinguishes read failures from corrupt JSON`() throws {
    let directoryURL = FileManager.default.temporaryDirectory
      .appending(path: UUID().uuidString, directoryHint: .isDirectory)
    let fileURL = directoryURL.appending(path: "pending-sign-out.json")
    try FileManager.default.createDirectory(at: fileURL, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directoryURL) }
    let journal = AuthSignOutJournal(directoryURL: directoryURL, fileURL: fileURL)

    let readError = #expect(throws: AuthCredentialStoreError.self) {
      try journal.load()
    }

    #expect(readError == .unavailable)

    try FileManager.default.removeItem(at: fileURL)
    try Data("not-json".utf8).write(to: fileURL)

    let decodeError = #expect(throws: AuthCredentialStoreError.self) {
      try journal.load()
    }

    #expect(decodeError == .invalidData)
  }

  @Test
  func `Google sign in validates state exchanges code and installs the real session`() async {
    let credentials = AuthCredentialStoreBox()
    let session = makeSession(accessToken: "google-access", refreshToken: "google-refresh")
    let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in session },
        googleOAuthAuthorizationURL: { challenge, state in
          #expect(challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
          #expect(state == "csrf-state")
          return try #require(URL(string: "https://project.supabase.co/auth/v1/authorize"))
        },
        exchangeGoogleAuthorizationCode: { code, receivedVerifier in
          #expect(code == "one-time-code")
          #expect(receivedVerifier == verifier)
          return session
        },
        refreshSession: { _ in session },
        signOutCurrentSession: { _ in },
      ),
      googleSignIn: GoogleSignInClient(
        authorize: { _ in
          try #require(URL(string: "lens://auth/callback?code=one-time-code&state=csrf-state#"))
        },
        generateCodeVerifier: { verifier },
        generateState: { "csrf-state" },
      ),
      credentials: credentials,
    )
    await store.restore()

    let outcome = await store.signInWithGoogle()

    expectNoDifference(outcome, .authenticated)
    expectNoDifference(store.state, .authenticated(identity))
    #expect(credentials.session?.refreshToken == "google-refresh")
  }

  @Test
  func `Google sign in accepts a state-less callback when PKCE exchange succeeds`() async {
    let credentials = AuthCredentialStoreBox()
    let session = makeSession(accessToken: "google-access", refreshToken: "google-refresh")
    let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in session },
        googleOAuthAuthorizationURL: { _, _ in
          try #require(URL(string: "https://project.supabase.co/auth/v1/authorize"))
        },
        exchangeGoogleAuthorizationCode: { code, receivedVerifier in
          #expect(code == "one-time-code")
          #expect(receivedVerifier == verifier)
          return session
        },
        refreshSession: { _ in session },
        signOutCurrentSession: { _ in },
      ),
      googleSignIn: GoogleSignInClient(
        authorize: { _ in
          try #require(URL(string: "lens://auth/callback?code=one-time-code"))
        },
        generateCodeVerifier: { verifier },
        generateState: { "csrf-state" },
      ),
      credentials: credentials,
    )
    await store.restore()

    let outcome = await store.signInWithGoogle()

    expectNoDifference(outcome, .authenticated)
    expectNoDifference(store.state, .authenticated(identity))
    #expect(credentials.session?.refreshToken == "google-refresh")
  }

  @Test
  func `Google sign in rejects mismatched state without exchanging the code`() async {
    let credentials = AuthCredentialStoreBox()
    let session = makeSession(accessToken: "google-access", refreshToken: "google-refresh")
    let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in session },
        googleOAuthAuthorizationURL: { _, _ in
          try #require(URL(string: "https://project.supabase.co/auth/v1/authorize"))
        },
        exchangeGoogleAuthorizationCode: { _, _ in
          Issue.record("A callback with mismatched state must not be exchanged")
          return session
        },
        refreshSession: { _ in session },
        signOutCurrentSession: { _ in },
      ),
      googleSignIn: GoogleSignInClient(
        authorize: { _ in
          try #require(URL(string: "lens://auth/callback?code=one-time-code&state=attacker"))
        },
        generateCodeVerifier: { verifier },
        generateState: { "expected-state" },
      ),
      credentials: credentials,
    )
    await store.restore()

    let outcome = await store.signInWithGoogle()

    expectNoDifference(outcome, .failed)
    expectNoDifference(store.state, .failed(.invalidSession))
    #expect(credentials.session == nil)
  }

  @Test
  func `Google browser cancellation preserves signed out state`() async {
    let session = makeSession(accessToken: "google-access", refreshToken: "google-refresh")
    let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in session },
        googleOAuthAuthorizationURL: { _, _ in
          try #require(URL(string: "https://project.supabase.co/auth/v1/authorize"))
        },
        refreshSession: { _ in session },
        signOutCurrentSession: { _ in },
      ),
      googleSignIn: GoogleSignInClient(
        authorize: { _ in throw GoogleSignInError.cancelled },
        generateCodeVerifier: { verifier },
        generateState: { "csrf-state" },
      ),
      credentials: AuthCredentialStoreBox(),
    )
    await store.restore()

    let outcome = await store.signInWithGoogle()

    expectNoDifference(outcome, .cancelled)
    expectNoDifference(store.state, .signedOut)
  }

  @Test
  func `Google consent denial accepts only Supabase mirrored error callback`() async throws {
    let session = makeSession(accessToken: "google-access", refreshToken: "google-refresh")
    let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
    let callback = try #require(URL(
      string: """
        lens://auth/callback?state=csrf-state&error=access_denied&error_description=User%20denied\
        #error=access_denied&error_description=User%20denied&sb=
        """
    ))
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in session },
        googleOAuthAuthorizationURL: { _, _ in
          try #require(URL(string: "https://project.supabase.co/auth/v1/authorize"))
        },
        exchangeGoogleAuthorizationCode: { _, _ in
          Issue.record("A provider denial must not be exchanged")
          return session
        },
        refreshSession: { _ in session },
        signOutCurrentSession: { _ in },
      ),
      googleSignIn: GoogleSignInClient(
        authorize: { _ in callback },
        generateCodeVerifier: { verifier },
        generateState: { "csrf-state" },
      ),
      credentials: AuthCredentialStoreBox(),
    )
    await store.restore()

    let outcome = await store.signInWithGoogle()

    expectNoDifference(outcome, .cancelled)
    expectNoDifference(store.state, .signedOut)
  }

  @Test
  func `Google provider error validates state and maps identity conflict`() async throws {
    let session = makeSession(accessToken: "google-access", refreshToken: "google-refresh")
    let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
    let callback = try #require(URL(
      string: """
        lens://auth/callback?state=csrf-state&error=server_error&error_code=identity_already_exists\
        #error=server_error&error_code=identity_already_exists&sb=
        """
    ))
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in session },
        googleOAuthAuthorizationURL: { _, _ in
          try #require(URL(string: "https://project.supabase.co/auth/v1/authorize"))
        },
        refreshSession: { _ in session },
        signOutCurrentSession: { _ in },
      ),
      googleSignIn: GoogleSignInClient(
        authorize: { _ in callback },
        generateCodeVerifier: { verifier },
        generateState: { "csrf-state" },
      ),
      credentials: AuthCredentialStoreBox(),
    )
    await store.restore()

    let outcome = await store.signInWithGoogle()

    expectNoDifference(outcome, .failed)
    expectNoDifference(store.state, .failed(.accountConflict))
  }

  @Test
  func `Google provider error with mismatched state is rejected`() async throws {
    let session = makeSession(accessToken: "google-access", refreshToken: "google-refresh")
    let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
    let callback = try #require(URL(
      string: """
        lens://auth/callback?state=attacker&error=access_denied\
        #error=access_denied&sb=
        """
    ))
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in session },
        googleOAuthAuthorizationURL: { _, _ in
          try #require(URL(string: "https://project.supabase.co/auth/v1/authorize"))
        },
        refreshSession: { _ in session },
        signOutCurrentSession: { _ in },
      ),
      googleSignIn: GoogleSignInClient(
        authorize: { _ in callback },
        generateCodeVerifier: { verifier },
        generateState: { "csrf-state" },
      ),
      credentials: AuthCredentialStoreBox(),
    )
    await store.restore()

    let outcome = await store.signInWithGoogle()

    expectNoDifference(outcome, .failed)
    expectNoDifference(store.state, .failed(.invalidSession))
  }

  @Test
  func `Google sign in rejects a callback from another origin`() async {
    let session = makeSession(accessToken: "google-access", refreshToken: "google-refresh")
    let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in session },
        googleOAuthAuthorizationURL: { _, _ in
          try #require(URL(string: "https://project.supabase.co/auth/v1/authorize"))
        },
        exchangeGoogleAuthorizationCode: { _, _ in
          Issue.record("An invalid callback origin must not be exchanged")
          return session
        },
        refreshSession: { _ in session },
        signOutCurrentSession: { _ in },
      ),
      googleSignIn: GoogleSignInClient(
        authorize: { _ in
          try #require(URL(string: "attacker://auth/callback?code=one-time-code&state=csrf-state"))
        },
        generateCodeVerifier: { verifier },
        generateState: { "csrf-state" },
      ),
      credentials: AuthCredentialStoreBox(),
    )
    await store.restore()

    let outcome = await store.signInWithGoogle()

    expectNoDifference(outcome, .failed)
    expectNoDifference(store.state, .failed(.invalidSession))
  }

  @Test
  func `expired Google authorization code is an invalid session`() async {
    let session = makeSession(accessToken: "google-access", refreshToken: "google-refresh")
    let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in session },
        googleOAuthAuthorizationURL: { _, _ in
          try #require(URL(string: "https://project.supabase.co/auth/v1/authorize"))
        },
        exchangeGoogleAuthorizationCode: { _, _ in throw AuthAPIError.rejected },
        refreshSession: { _ in session },
        signOutCurrentSession: { _ in },
      ),
      googleSignIn: GoogleSignInClient(
        authorize: { _ in
          try #require(URL(string: "lens://auth/callback?code=expired-code&state=csrf-state"))
        },
        generateCodeVerifier: { verifier },
        generateState: { "csrf-state" },
      ),
      credentials: AuthCredentialStoreBox(),
    )
    await store.restore()

    let outcome = await store.signInWithGoogle()

    expectNoDifference(outcome, .failed)
    expectNoDifference(store.state, .failed(.invalidSession))
  }

  @Test
  func `Google callback code cannot be consumed twice`() async throws {
    let credentials = AuthCredentialStoreBox()
    let session = makeSession(accessToken: "google-access", refreshToken: "google-refresh")
    let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
    let callback = try #require(URL(string: "lens://auth/callback?code=one-time-code&state=csrf-state"))
    let store = makeStore(
      api: AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in session },
        googleOAuthAuthorizationURL: { _, _ in
          try #require(URL(string: "https://project.supabase.co/auth/v1/authorize"))
        },
        exchangeGoogleAuthorizationCode: { _, _ in session },
        refreshSession: { _ in session },
        signOutCurrentSession: { _ in },
      ),
      googleSignIn: GoogleSignInClient(
        authorize: { _ in callback },
        generateCodeVerifier: { verifier },
        generateState: { "csrf-state" },
      ),
      credentials: credentials,
    )
    await store.restore()
    let initialOutcome = await store.signInWithGoogle()
    expectNoDifference(initialOutcome, .authenticated)

    let replayOutcome = await store.signInWithGoogle()

    expectNoDifference(replayOutcome, .failed)
    expectNoDifference(store.state, .authenticated(identity))
  }

  private func makeStore(
    api: AuthAPIClient,
    googleSignIn: GoogleSignInClient = .unavailable,
    credentials: AuthCredentialStoreBox,
    accountCache: AuthAccountCacheBox = .init(),
    rateLimitedRestoreRetryDelay: @escaping @Sendable (Int) async -> Void = { _ in
      try? await Task.sleep(for: .seconds(60))
    },
  ) -> AuthSessionStore {
    withDependencies {
      $0.authAPIClient = api
      $0.googleSignInClient = googleSignIn
      $0.authCredentialStore = credentials.client
      $0.authAccountCache = accountCache.client
      $0.date.now = now
      $0.uuid = .incrementing
    } operation: {
      AuthSessionStore(rateLimitedRestoreRetryDelay: rateLimitedRestoreRetryDelay)
    }
  }

  private func makeSession(
    accessToken: String,
    refreshToken: String,
    identity: AuthIdentity? = nil,
  ) -> AuthSession {
    AuthSession(
      accessToken: accessToken,
      refreshToken: refreshToken,
      identity: identity ?? self.identity,
      expiresAt: now.addingTimeInterval(3600),
    )
  }

  private func failingAPI(_ error: AuthAPIError) -> AuthAPIClient {
    AuthAPIClient(
      requestEmailOTP: { _ in throw error },
      verifyEmailOTP: { _, _ in throw error },
      refreshSession: { _ in throw error },
      signOutCurrentSession: { _ in throw error },
    )
  }
}

@MainActor
private final class AuthSessionStoreBox {
  var value: AuthSessionStore?
}

// swiftlint:disable:next no_unchecked_sendable -- Lock protects all state; dependency closures require Sendable.
private final class AuthCredentialStoreBox: @unchecked Sendable {
  private let lock: NSLock = .init()
  private var storedSession: PersistedAuthSession?
  private var failsSave = false
  private var failsDelete = false
  private var failsPendingSignOutLoad = false
  private var failsPendingSignOutClear = false
  private var pendingSignOutValue: PendingAuthSignOut?
  private var pendingSignOutSaveAttempt = 0
  private var pendingSignOutSaveFailureAttempts: Set<Int> = []

  init(session: PersistedAuthSession? = nil) {
    storedSession = session
  }

  var session: PersistedAuthSession? {
    lock.withLock { storedSession }
  }

  var hasPendingDeletion: Bool {
    lock.withLock { pendingSignOutValue?.localCredentialRemovalPending == true }
  }

  var hasPendingSignOut: Bool {
    lock.withLock { pendingSignOutValue != nil }
  }

  var pendingSignOut: PendingAuthSignOut? {
    lock.withLock { pendingSignOutValue }
  }

  func setFailsSave(_ value: Bool) {
    lock.withLock { failsSave = value }
  }

  func setFailsDelete(_ value: Bool) {
    lock.withLock { failsDelete = value }
  }

  func setFailsPendingSignOutLoad(_ value: Bool) {
    lock.withLock { failsPendingSignOutLoad = value }
  }

  func setFailsPendingSignOutClear(_ value: Bool) {
    lock.withLock { failsPendingSignOutClear = value }
  }

  func setPendingSignOutSaveFailureAttempts(_ attempts: Set<Int>) {
    lock.withLock {
      pendingSignOutSaveAttempt = 0
      pendingSignOutSaveFailureAttempts = attempts
    }
  }

  func setPendingSignOut(_ value: PendingAuthSignOut?) {
    lock.withLock { pendingSignOutValue = value }
  }

  var client: AuthCredentialStoreClient {
    AuthCredentialStoreClient(
      load: { [self] in lock.withLock { storedSession } },
      save: { [self] session in
        try lock.withLock {
          if failsSave {
            throw AuthCredentialStoreError.unavailable
          }
          storedSession = session
        }
      },
      delete: { [self] in
        try lock.withLock {
          if failsDelete {
            throw AuthCredentialStoreError.unavailable
          }
          storedSession = nil
        }
      },
      loadPendingSignOut: { [self] in
        try lock.withLock {
          if failsPendingSignOutLoad {
            throw AuthCredentialStoreError.invalidData
          }
          return pendingSignOutValue
        }
      },
      savePendingSignOut: { [self] transaction in
        try lock.withLock {
          pendingSignOutSaveAttempt += 1
          if failsSave || pendingSignOutSaveFailureAttempts.contains(pendingSignOutSaveAttempt) {
            throw AuthCredentialStoreError.unavailable
          }
          pendingSignOutValue = transaction
        }
      },
      clearPendingSignOut: { [self] in
        try lock.withLock {
          if failsPendingSignOutClear {
            throw AuthCredentialStoreError.unavailable
          }
          pendingSignOutValue = nil
        }
      },
    )
  }
}

@MainActor
private final class AuthAccountCacheBox {
  enum Event: Equatable {
    case cleared(UUID?)
    case refreshed(UUID)
    case boundOffline(UUID)
  }

  private(set) var events: [Event] = []
  private var actionUserID: UUID?
  private var nextClearAction: (@MainActor @Sendable () async -> Void)?
  private var shouldSuspendNextRefresh = false
  private var nextRefreshAction: (@MainActor @Sendable () async -> Void)?
  private var refreshContinuation: CheckedContinuation<Void, Never>?
  private var refreshStartedContinuation: CheckedContinuation<Void, Never>?

  var clearedUserIDs: [UUID?] {
    events.reduce(into: []) { userIDs, event in
      if case let .cleared(userID) = event {
        userIDs.append(userID)
      }
    }
  }

  var client: AuthAccountCacheClient {
    AuthAccountCacheClient(
      clear: { [weak self] userID in
        await self?.clear(userID)
      },
      refresh: { [weak self] userID in
        await self?.refresh(userID)
      },
      bindOffline: { [weak self] userID in
        self?.events.append(.boundOffline(userID))
      },
    )
  }

  func runOnNextClear(
    for userID: UUID,
    action: @escaping @MainActor @Sendable () async -> Void,
  ) {
    actionUserID = userID
    nextClearAction = action
  }

  func suspendNextRefresh() {
    shouldSuspendNextRefresh = true
  }

  func runOnNextRefresh(action: @escaping @MainActor @Sendable () async -> Void) {
    nextRefreshAction = action
  }

  func waitUntilRefreshStarted() async {
    guard refreshContinuation == nil else { return }
    await withCheckedContinuation { continuation in
      refreshStartedContinuation = continuation
    }
  }

  func finishRefresh() {
    refreshContinuation?.resume()
    refreshContinuation = nil
  }

  private func clear(_ userID: UUID?) async {
    events.append(.cleared(userID))
    guard userID == actionUserID, let action = nextClearAction else { return }
    actionUserID = nil
    nextClearAction = nil
    await action()
  }

  private func refresh(_ userID: UUID) async {
    events.append(.refreshed(userID))
    if let action = nextRefreshAction {
      nextRefreshAction = nil
      await action()
    }
    guard shouldSuspendNextRefresh else { return }
    shouldSuspendNextRefresh = false
    refreshStartedContinuation?.resume()
    refreshStartedContinuation = nil
    await withCheckedContinuation { continuation in
      refreshContinuation = continuation
    }
  }
}

private actor AuthRefreshProbe {
  private(set) var requestCount = 0
  private(set) var receivedTokens: [String] = []
  private var continuation: CheckedContinuation<AuthSession, any Error>?
  private var startedContinuation: CheckedContinuation<Void, Never>?

  func refresh(token: String) async throws -> AuthSession {
    requestCount += 1
    receivedTokens.append(token)
    startedContinuation?.resume()
    startedContinuation = nil
    return try await withCheckedThrowingContinuation { continuation in
      self.continuation = continuation
    }
  }

  func waitUntilStarted() async {
    guard requestCount == 0 else { return }
    await withCheckedContinuation { continuation in
      startedContinuation = continuation
    }
  }

  func succeed(with session: AuthSession) {
    continuation?.resume(returning: session)
    continuation = nil
  }
}

private actor AuthQueuedRefreshProbe {
  private var results: [Result<AuthSession, AuthAPIError>]
  private(set) var requestCount = 0
  private(set) var receivedTokens: [String] = []

  init(results: [Result<AuthSession, AuthAPIError>]) {
    self.results = results
  }

  func refresh(token: String) throws -> AuthSession {
    requestCount += 1
    receivedTokens.append(token)
    guard !results.isEmpty else { throw AuthAPIError.invalidSession }
    return try results.removeFirst().get()
  }
}

private actor AuthRateLimitRetryDelayProbe {
  private(set) var attempts: [Int] = []
  private var scheduledContinuation: CheckedContinuation<Void, Never>?
  private var delayContinuation: CheckedContinuation<Void, Never>?

  func delay(attempt: Int) async {
    attempts.append(attempt)
    scheduledContinuation?.resume()
    scheduledContinuation = nil
    await withCheckedContinuation { continuation in
      delayContinuation = continuation
    }
  }

  func waitUntilScheduled() async {
    guard attempts.isEmpty else { return }
    await withCheckedContinuation { continuation in
      scheduledContinuation = continuation
    }
  }

  func resume() {
    delayContinuation?.resume()
    delayContinuation = nil
  }
}

private actor AuthOfflineRecoveryRefreshProbe {
  private let refreshed: AuthSession
  private(set) var requestCount = 0
  private var recoveryContinuation: CheckedContinuation<AuthSession, any Error>?
  private var recoveryStartedContinuation: CheckedContinuation<Void, Never>?

  init(refreshed: AuthSession) {
    self.refreshed = refreshed
  }

  func refresh(token _: String) async throws -> AuthSession {
    requestCount += 1
    if requestCount == 1 {
      throw AuthAPIError.network
    }
    recoveryStartedContinuation?.resume()
    recoveryStartedContinuation = nil
    return try await withCheckedThrowingContinuation { continuation in
      recoveryContinuation = continuation
    }
  }

  func waitUntilRecoveryStarted() async {
    guard recoveryContinuation == nil else { return }
    await withCheckedContinuation { continuation in
      recoveryStartedContinuation = continuation
    }
  }

  func succeed() {
    recoveryContinuation?.resume(returning: refreshed)
    recoveryContinuation = nil
  }
}

private actor AuthOperationCancellationProbe {
  private var didStart = false
  private var startedContinuation: CheckedContinuation<Void, Never>?

  func suspend() async throws {
    didStart = true
    startedContinuation?.resume()
    startedContinuation = nil
    try await Task.sleep(for: .seconds(60))
  }

  func waitUntilStarted() async {
    guard !didStart else { return }
    await withCheckedContinuation { continuation in
      startedContinuation = continuation
    }
  }
}

private actor AuthEmailOTPProbe {
  private(set) var requestCount = 0
  private var continuation: CheckedContinuation<Void, any Error>?
  private var startedContinuation: CheckedContinuation<Void, Never>?

  func request() async throws {
    requestCount += 1
    startedContinuation?.resume()
    startedContinuation = nil
    try await withCheckedThrowingContinuation { continuation in
      self.continuation = continuation
    }
  }

  func waitUntilStarted() async {
    guard requestCount == 0 else { return }
    await withCheckedContinuation { continuation in
      startedContinuation = continuation
    }
  }

  func fail(with error: AuthAPIError) {
    continuation?.resume(throwing: error)
    continuation = nil
  }
}

private actor AuthSignOutProbe {
  private(set) var tokens: [String] = []

  func record(_ token: String) {
    tokens.append(token)
  }
}

private actor AuthSignOutSuspensionProbe {
  private var tokens: [String] = []
  private var continuation: CheckedContinuation<Void, Never>?
  private var startedContinuation: CheckedContinuation<Void, Never>?

  func signOut(_ token: String) async {
    tokens.append(token)
    startedContinuation?.resume()
    startedContinuation = nil
    await withCheckedContinuation { continuation in
      self.continuation = continuation
    }
  }

  func waitUntilStarted() async {
    guard continuation == nil else { return }
    await withCheckedContinuation { continuation in
      startedContinuation = continuation
    }
  }

  func resume() {
    continuation?.resume()
    continuation = nil
  }

  func recordedTokens() -> [String] {
    tokens
  }
}

private actor AuthFailOnceSignOutProbe {
  private var tokens: [String] = []

  func signOut(_ token: String) throws {
    tokens.append(token)
    if tokens.count == 1 {
      throw AuthAPIError.network
    }
  }

  func recordedTokens() -> [String] {
    tokens
  }
}

private func authUUID(_ value: UInt8) -> UUID {
  UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, value))
}
