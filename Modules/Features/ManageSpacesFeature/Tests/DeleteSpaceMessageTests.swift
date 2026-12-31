import ComposableArchitecture
import Foundation
import SpaceManagementClient
import Testing
@testable import ManageSpacesFeature

struct DeleteSpaceMessageTests {
  @Test
  func `the question names what goes, with the number of each kind`() {
    let list = ["3 saved sessions", "12 saved requests", "2 rules", "4 muted hosts"].formatted(.list(type: .and))
    expectNoDifference(
      DeleteSpaceMessage.text(
        name: "Work",
        contents: SpaceContents(savedSessions: 3, savedRequests: 12, rules: 2, mutedHosts: 4),
      ),
      "\"Work\" and everything in it will be permanently removed: \(list). This can't be undone.",
    )
  }

  @Test
  func `kinds with none are left out, and one is singular`() {
    expectNoDifference(
      DeleteSpaceMessage.text(name: "Work", contents: SpaceContents(savedRequests: 1)),
      "\"Work\" and everything in it will be permanently removed: 1 saved request. This can't be undone.",
    )
  }

  @Test(arguments: [SpaceContents(), nil])
  func `an empty Space, or one that couldn't be read, is asked about without numbers`(contents: SpaceContents?) {
    expectNoDifference(
      DeleteSpaceMessage.text(name: "Work", contents: contents),
      "\"Work\" and everything in it will be permanently removed. This can't be undone.",
    )
  }
}
