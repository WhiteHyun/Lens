import AppShellClient
import ComposableArchitecture
import EnvironmentsFeature
import Foundation
import LensDatabase
import LensFoundation
import OAuthTokenFeature
import ProxyEngine
import RequestSenderClient
import SessionsFeature
import SpaceAccessClient
import Testing
import WorkspaceStoreClient
@testable import AppFeature
@testable import CollectionsFeature
@testable import RequestWindowFeature

@MainActor
struct FeatureUsesTests {
  private let request: RepeatableRequest = .init(
    id: UUID(1),
    source: .new,
    name: "Orders",
    method: "GET",
    urlString: "https://example.com/orders",
  )

  @Test(arguments: [nil, "Start Lens’s proxy before sending requests."])
  func `a request sent from a tab of Collections counts, also one that failed`(failure: String?) async {
    let uses = LockIsolated<[FeatureUse]>([])
    let store = TestStore(initialState: AppFeature.State()) {
      AppFeature(recordUse: { use in uses.withValue { $0.append(use) } })
    } withDependencies: {
      $0.continuousClock = TestClock()
      $0.date.now = Date(timeIntervalSinceReferenceDate: 0)
      $0.defaultAppStorage = UserDefaults(suiteName: "FeatureUsesTests.\(UUID().uuidString)")!
      $0.defaultInMemoryStorage = InMemoryStorage()
      $0.requestSender.send = { _, _, _ in failure }
      $0.spaceAccess = .personal
      $0.uuid = .incrementing
    }
    store.exhaustivity = .off

    await store.send(.collectionsRequest(.open(request)))
    await store.send(.collectionsRequest(.editor(.sendButtonTapped)))
    await store.finish()

    #expect(uses.value == [.collectionSent])
  }

  @Test
  func `a request sent from the list counts`() {
    #expect(AppFeature.Action.collections(.sendFinished(failure: nil)).featureUses == [.collectionSent])
    #expect(AppFeature.Action.collections(.sendFinished(failure: "Refused.")).featureUses == [.collectionSent])
  }

  @Test
  func `a request sent again after a 401 counts, wherever it was sent from`() {
    let resent = report(.resent)
    #expect(inTab(finished(resent)).featureUses == [.collectionSent, .requestResent])
    #expect(AppFeature.Action.requestWindow(.editor(finished(resent))).featureUses == [.requestResent])
    #expect(
      AppFeature.Action.collections(.sendFinished(failure: nil, refresh: resent)).featureUses
        == [.collectionSent, .requestResent]
    )
  }

  @Test(arguments: [RefreshReport.Outcome.unchanged, .notAllowed, .missing, .failed("Refused.")])
  func `a 401 that sent nothing again is only a send`(outcome: RefreshReport.Outcome) {
    #expect(inTab(finished(report(outcome))).featureUses == [.collectionSent])
    #expect(AppFeature.Action.requestWindow(.editor(finished(report(outcome)))).featureUses.isEmpty)
  }

  @Test
  func `an environment counts when it is picked, not when it is there already`() {
    for place in environmentPlaces {
      #expect(place(.binding(.set(\.selectedID, UUID(2)))).featureUses == [.environmentSelected])
      #expect(place(.writeFinished(.created, in: Space.defaultID, failure: nil)).featureUses == [.environmentSelected])

      #expect(place(.loaded(.init(environments: [], selectedID: UUID(2)))).featureUses.isEmpty)
      #expect(place(.binding(.set(\.asksBeforeSending, true))).featureUses.isEmpty)
      #expect(place(.writeFinished(.saved, in: Space.defaultID, failure: nil)).featureUses.isEmpty)
      #expect(place(.writeFinished(.created, in: Space.defaultID, failure: "Couldn't save.")).featureUses.isEmpty)
    }
  }

  @Test
  func `a token counts once it is there`() {
    let received = OAuthToken.Action.finished(transactionID: UUID(3), failure: nil)
    let failed = OAuthToken.Action.finished(transactionID: UUID(3), failure: "invalid_client")
    for place in tokenPlaces {
      #expect(place(received).featureUses == [.oauthTokenReceived])
      #expect(place(failed).featureUses.isEmpty)
      #expect(place(.cancelButtonTapped).featureUses.isEmpty)
    }
  }

  @Test
  func `a HAR file counts once it is a session`() {
    let summary = HARImportSummary(runID: UUID(4), requestCount: 3, skippedCount: 0)
    #expect(AppFeature.Action.sessions(.importFinished(summary)).featureUses == [.harImported])
    #expect(AppFeature.Action.sessions(.importFailed("Not a HAR file.")).featureUses.isEmpty)
    #expect(AppFeature.Action.sessions(.importButtonTapped).featureUses.isEmpty)
  }

  private var environmentPlaces: [(EnvironmentMenu.Action) -> AppFeature.Action] {
    [
      { .collections(.environments($0)) },
      { .collectionsRequest(.environments($0)) },
      { .requestWindow(.environments($0)) },
    ]
  }

  private var tokenPlaces: [(OAuthToken.Action) -> AppFeature.Action] {
    [
      { .collections(.oauthToken($0)) },
      { inTab(.oauthToken($0)) },
      { .requestWindow(.editor(.oauthToken($0))) },
    ]
  }

  private func inTab(_ action: RequestEditor.Action) -> AppFeature.Action {
    .collectionsRequest(.tabs(.element(id: UUID(1), action: .editor(action))))
  }

  private func finished(_ report: RefreshReport) -> RequestEditor.Action {
    .refreshFinished(first: UUID(5), sent: RefreshedSend(transactionID: UUID(6), refresh: report))
  }

  private func report(_ outcome: RefreshReport.Outcome) -> RefreshReport {
    RefreshReport(
      requestID: UUID(7),
      requestName: "Refresh",
      firstTransactionID: UUID(5),
      refreshTransactionID: UUID(8),
      outcome: outcome,
    )
  }
}
