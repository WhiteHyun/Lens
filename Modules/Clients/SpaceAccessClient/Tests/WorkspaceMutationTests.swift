import Foundation
import LensFoundation
import SpaceAccessClient
import Testing

@MainActor
struct WorkspaceMutationTests {
  private let spaceID: UUID = .init()

  @Test
  func `a viewer can't change a Space and Lens asks for fresh access`() {
    var refreshed = [UUID]()
    let client = SpaceAccessClient(access: { _ in .viewer }, requestRefresh: { refreshed.append($0) })
    #expect(client.mutationError(in: spaceID) == .readOnly)
    #expect(refreshed == [spaceID])
  }

  @Test
  func `an editor can change a Space without a refresh`() {
    var refreshed = [UUID]()
    let client = SpaceAccessClient(access: { _ in .editor }, requestRefresh: { refreshed.append($0) })
    #expect(client.mutationError(in: spaceID) == nil)
    #expect(client.useError(in: spaceID) == nil)
    #expect(refreshed.isEmpty)
  }

  @Test
  func `only an unavailable Space blocks reading and sending`() {
    let viewer = SpaceAccessClient(access: { _ in .viewer }, requestRefresh: { _ in })
    let unavailable = SpaceAccessClient(access: { _ in .unavailable }, requestRefresh: { _ in })
    #expect(viewer.useError(in: spaceID) == nil)
    #expect(unavailable.useError(in: spaceID) == .unavailable)
  }

  @Test
  func `a personal Space's write settles at once`() async {
    #expect(await SpaceAccessClient.personal.commit(in: spaceID) == .committed)
  }

  @Test
  func `a shared write that lost permission is rejected`() async {
    let client = SpaceAccessClient(
      access: { _ in .editor },
      requestRefresh: { _ in },
      workspaceMutationSettlement: { _ in .synchronized(.viewer) },
    )
    let commit = await client.commit(in: spaceID)
    #expect(commit == .rejected(.readOnly))
    #expect(commit.message == WorkspaceMutationError.readOnly.localizedDescription)
  }

  @Test
  func `a shared write that hasn't synchronized is pending`() async {
    let client = SpaceAccessClient(
      access: { _ in .owner },
      requestRefresh: { _ in },
      workspaceMutationSettlement: { _ in .pending("iCloud is offline.") },
    )
    #expect(await client.commit(in: spaceID) == .pending(
      "The change was saved on this Mac but has not synchronized yet. iCloud is offline."
    ))
  }
}
