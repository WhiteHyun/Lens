import AppFeature
import CollectionsFeature
import ComposableArchitecture
import DesignTokens
import RequestWindowFeature
import SaveRequestFeature
import SwiftUI
import ToastUI

struct RequestWindowContent: View {
  @Environment(AppState.self) private var appState

  var body: some View {
    RequestWindowView(
      store: appState.appStore.scope(state: \.requestWindow, action: \.requestWindow),
      isInTeamSpace: appState.isTeamSpace(appState.activeSpaceId),
      pathOfRequest: { [appState] in appState.appStore.collections.path(toRequest: $0) },
      hasResponse: { [appState] in appState.showsResponse(to: $0) },
    ) { lastSend in
      RequestWindowResponseView(lastSend: lastSend)
    } saveLocation: {
      SaveLocationChip(store: appState.appStore.scope(state: \.saveRequest, action: \.saveRequest)) { [appState] in
        appState.appStore.send(.requestWindow(.saveLocationPicked))
      }
    } showCollection: { [appState] id in
      appState.showCollection(id)
    }
    .frame(
      minWidth: RequestWindowPresenter.minimumContentSize.width,
      maxWidth: .infinity,
      minHeight: RequestWindowPresenter.minimumContentSize.height,
      maxHeight: .infinity,
      alignment: .top,
    )
    .background(Color.lensBackgroundDefault)
    .lensToastAnchor()
    .lensToastHost()
  }
}
