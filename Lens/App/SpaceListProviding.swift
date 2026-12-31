import Foundation
import LensFoundation

@MainActor
protocol SpaceListProviding: AnyObject {
  var spaces: [Space] { get }
  var activeSpaceId: UUID { get }
  func switchSpace(to spaceId: UUID)
}

extension AppState: SpaceListProviding {
}

#if DEBUG

@Observable
@MainActor
final class StubSpaceList: SpaceListProviding {
  var spaces: [Space]
  var activeSpaceId: UUID

  init(spaces: [Space] = [.makeDefault()], activeSpaceId: UUID = Space.defaultID) {
    self.spaces = spaces
    self.activeSpaceId = activeSpaceId
  }

  func switchSpace(to spaceId: UUID) {
    activeSpaceId = spaceId
  }
}
#endif
