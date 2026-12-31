import Foundation
import LensFoundation
import SpaceAccessClient
import SpacesFeature
import Testing
@testable import Lens

@MainActor
struct AppStateMuteHostsTests {
  @Test
  func `freshly created AppState has no muted hosts`() {
    let state = AppState()
    #expect(state.mutedHosts.isEmpty)
  }

  @Test
  func `toggleMute inserts an unmuted host`() {
    let state = AppState()
    state.toggleMute(host: "example.com")
    #expect(state.mutedHosts == ["example.com"])
  }

  @Test
  func `toggleMute removes an already-muted host`() {
    let state = AppState()
    state.toggleMute(host: "example.com")
    state.toggleMute(host: "example.com")
    #expect(state.mutedHosts.isEmpty)
  }

  @Test
  func `toggleMute is independent across hosts`() {
    let state = AppState()
    state.toggleMute(host: "a.com")
    state.toggleMute(host: "b.com")
    #expect(state.mutedHosts == ["a.com", "b.com"])
    state.toggleMute(host: "a.com")
    #expect(state.mutedHosts == ["b.com"])
  }

  @Test
  func `mute lookup normalizes case whitespace and trailing dots`() {
    let state = AppState()
    state.toggleMute(host: " API.Example.COM. ")

    #expect(state.isHostMuted("api.example.com"))
    #expect(state.isHostMuted("API.EXAMPLE.COM."))
    #expect(state.mutedHosts == ["api.example.com"])
  }

  @Test
  func `account recovery barrier rejects muted host changes`() {
    var refreshes = [UUID]()
    let state = AppState(
      mutedHosts: ["existing.example.com"],
      spaceAccess: SpaceAccessClient(
        access: { _ in .personal },
        workspaceMutationsAllowed: { false },
        requestRefresh: { refreshes.append($0) },
      ),
    )

    state.toggleMute(host: "new.example.com")
    state.clearMutedHosts()

    #expect(state.mutedHosts == ["existing.example.com"])
    #expect(state.workspaceMutationNotice == .spaceUnavailable)
    #expect(refreshes == [Space.defaultID, Space.defaultID])
  }
}
