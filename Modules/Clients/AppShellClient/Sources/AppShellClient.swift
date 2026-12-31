import Dependencies
import DependenciesMacros
import Foundation
import LensDatabase
import LensFoundation

@DependencyClient
public struct AppShellClient: Sendable {
  public var openSession: @MainActor @Sendable (_ run: CaptureRunSummary) -> Void
  public var editSessionDetails: @MainActor @Sendable (_ run: CaptureRunSummary) -> Void
  public var sessionDeleted: @MainActor @Sendable (_ id: UUID) -> Void
  public var saveCapture: @MainActor @Sendable () -> Void
  public var showTraffic: @MainActor @Sendable () -> Void
  public var beginRecording: @MainActor @Sendable () -> Void
  public var stopRecording: @MainActor @Sendable () async -> Void
  public var repeatIsHidden: @MainActor @Sendable (_ transactionID: UUID) -> Void
  public var repeatFailed: @MainActor @Sendable (_ reason: String) -> Void
  public var copyCURL: @MainActor @Sendable (_ request: RepeatableRequest, _ notSet: [String]) -> Void
  public var savedRequestSent: @MainActor @Sendable (
    _ name: String,
    _ statusCode: Int?,
    _ transactionID: UUID,
  ) -> Void
  public var importRefused: @MainActor @Sendable () -> Void
  public var importHadProblems: @MainActor @Sendable (_ title: String) -> Void
  public var requestsImported: @MainActor @Sendable (_ count: Int, _ collectionName: String) -> Void
  public var environmentImported: @MainActor @Sendable (_ name: String) -> Void
  public var showRequestWindow: @MainActor @Sendable () -> Void
  public var closeRequestWindow: @MainActor @Sendable () -> Void
}

extension AppShellClient: TestDependencyKey {
  public static let testValue: AppShellClient = .init()
}

extension DependencyValues {
  public var appShell: AppShellClient {
    get { self[AppShellClient.self] }
    set { self[AppShellClient.self] = newValue }
  }
}
