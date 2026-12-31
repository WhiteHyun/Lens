import LensFoundation
import SwiftUI

struct SpaceSwitchItems: View {
  @Environment(AppState.self) private var appState

  var body: some View {
    ForEach(appState.spaces) { space in
      Button { appState.requestSpaceSwitch(to: space.id) } label: {
        if space.id == appState.activeSpaceId {
          Label(space.name, systemImage: "checkmark")
        } else {
          Text(verbatim: space.name)
        }
      }
    }
  }
}
