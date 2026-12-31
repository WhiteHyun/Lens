import Foundation
import LensAccountClient

extension AppState {
  func refreshProfile(with client: TeamSpaceClient? = nil) async {
    guard let user = teamUserID, let client = client ?? profileClient(for: user) else { return }
    guard let read: LensProfile = try? await client.call("profile"), user == teamUserID else { return }
    profile = read
  }

  func saveProfile(_ profile: LensProfile, with client: TeamSpaceClient? = nil) async throws {
    guard let user = teamUserID, let client = client ?? profileClient(for: user) else {
      throw TeamSpaceClient.Failure.unavailable
    }
    let saved: LensProfile = try await client.call("profile_save", payload: profile.cleaned)
    guard user == teamUserID else { throw CancellationError() }
    self.profile = saved
    teamWorkspace?.model.showOwnName(saved)
  }

  private func profileClient(for user: UUID) -> TeamSpaceClient? {
    authSessionStore.map { TeamSpaceClient(user: user, session: $0) }
  }
}
