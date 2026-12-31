import Foundation
import LensFoundation
import LensPersistence
import Testing
@testable import Lens

@MainActor
struct MutedHostPersistenceTests {
  @Test
  func `round trip preserves host set`() {
    let manager = PersistenceManager.inMemory()
    let hosts: Set = ["api.example.com", "tracking.io", "ads.sentry.dev"]

    manager.saveMutedHosts(hosts, forSpace: Space.defaultID)
    let restored = manager.loadMutedHosts(forSpace: Space.defaultID)

    #expect(restored == hosts)
  }

  @Test
  func `empty set loads as empty set`() {
    let manager = PersistenceManager.inMemory()
    #expect(manager.loadMutedHosts(forSpace: Space.defaultID).isEmpty)
  }

  @Test
  func `save replaces previous set`() {
    let manager = PersistenceManager.inMemory()
    manager.saveMutedHosts(["a.com", "b.com", "c.com"], forSpace: Space.defaultID)
    manager.saveMutedHosts(["d.com"], forSpace: Space.defaultID)

    #expect(manager.loadMutedHosts(forSpace: Space.defaultID) == ["d.com"])
  }

  @Test
  func `save of empty set clears storage`() {
    let manager = PersistenceManager.inMemory()
    manager.saveMutedHosts(["a.com", "b.com"], forSpace: Space.defaultID)
    manager.saveMutedHosts([], forSpace: Space.defaultID)

    #expect(manager.loadMutedHosts(forSpace: Space.defaultID).isEmpty)
  }

  @Test
  func `re-saving an equal host keeps storage clean`() {
    let manager = PersistenceManager.inMemory()
    manager.saveMutedHosts(["same.com"], forSpace: Space.defaultID)
    manager.saveMutedHosts(["same.com"], forSpace: Space.defaultID)

    #expect(manager.loadMutedHosts(forSpace: Space.defaultID) == ["same.com"])
  }

  @Test
  func `the same host mutes independently in different spaces`() {
    let manager = PersistenceManager.inMemory()
    let spaceA = UUID()
    let spaceB = UUID()
    manager.saveSpace(Space(id: spaceA, name: "A", sortOrder: 1))
    manager.saveSpace(Space(id: spaceB, name: "B", sortOrder: 2))

    manager.saveMutedHosts(["shared.com", "a-only.com"], forSpace: spaceA)
    manager.saveMutedHosts(["shared.com"], forSpace: spaceB)

    #expect(manager.loadMutedHosts(forSpace: spaceA) == ["shared.com", "a-only.com"])
    #expect(manager.loadMutedHosts(forSpace: spaceB) == ["shared.com"])

    manager.saveMutedHosts([], forSpace: spaceB)
    #expect(manager.loadMutedHosts(forSpace: spaceA) == ["shared.com", "a-only.com"])
  }
}
