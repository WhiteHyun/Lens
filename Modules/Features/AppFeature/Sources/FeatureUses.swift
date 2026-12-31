import CollectionsFeature
import ComposableArchitecture
import EnvironmentsFeature
import LensFoundation
import OAuthTokenFeature
import RequestWindowFeature
import SaveRequestFeature
import SessionsFeature
import WorkspaceStoreClient

extension AppFeature.Action {
  var featureUses: [FeatureUse] {
    switch self {
    case .saveRequest(.delegate(.finished(_, true))),
         .collectionsRequest(.editor(.delegate(.changesSaved(true)))),
         .requestWindow(.editor(.delegate(.changesSaved(true)))):
      [.collectionSaved]

    case let .collections(.sendFinished(_, refresh)):
      [.collectionSent] + (refresh?.featureUses ?? [])

    case let .collectionsRequest(.tabs(.element(_, .editor(event)))):
      (event.endsSend ? [.collectionSent] : []) + event.featureUses

    case let .requestWindow(.editor(event)):
      event.featureUses

    case let .collections(.environments(event)),
         let .collectionsRequest(.environments(event)),
         let .requestWindow(.environments(event)):
      event.featureUses

    case let .collections(.oauthToken(event)):
      event.featureUses

    case .sessions(.importFinished):
      [.harImported]

    default:
      []
    }
  }
}

extension RequestEditor.Action {
  fileprivate var endsSend: Bool {
    switch self {
    case .sendFinished, .refreshFinished: true
    default: false
    }
  }

  fileprivate var featureUses: [FeatureUse] {
    switch self {
    case let .refreshFinished(_, sent): sent.refresh?.featureUses ?? []
    case let .oauthToken(event): event.featureUses
    default: []
    }
  }
}

extension RefreshReport {
  fileprivate var featureUses: [FeatureUse] {
    outcome == .resent ? [.requestResent] : []
  }
}

extension EnvironmentMenu.Action {
  fileprivate var featureUses: [FeatureUse] {
    switch self {
    case .binding(\.selectedID), .writeFinished(.created, _, nil): [.environmentSelected]
    default: []
    }
  }
}

extension OAuthToken.Action {
  fileprivate var featureUses: [FeatureUse] {
    switch self {
    case .finished(_, nil): [.oauthTokenReceived]
    default: []
    }
  }
}
