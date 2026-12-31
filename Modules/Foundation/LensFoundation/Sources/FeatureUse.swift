import ProxyEngine
import SwiftUI

public enum FeatureUse: String, Sendable {
  case search = "traffic_searched"
  case filter = "traffic_filtered"
  case peek = "traffic_peek_opened"
  case compare = "traffic_compared"
  case collectionSaved = "collection_request_saved"
  case collectionSent = "collection_request_sent"
  case requestResent = "request_resent_after_401"
  case environmentSelected = "environment_selected"
  case oauthTokenReceived = "oauth2_token_received"
  case mapLocalCreated = "map_local_created"
  case mapLocalEnabled = "map_local_enabled"
  case rewriteCreated = "rewrite_created"
  case breakpointCreated = "breakpoint_created"
  case breakpointResolved = "breakpoint_resolved"
  case ruleDevicesChosen = "rule_devices_chosen"
  case folderDevicesChosen = "folder_devices_chosen"
  case ruleDevicesFailed = "rule_devices_failed"
  case recordingStarted = "session_recording_started"
  case recordingSaved = "session_recording_saved"
  case captureSaved = "session_saved"
  case harImported = "har_imported"
  case teamShared = "team_space_shared"
  case teamJoined = "team_space_joined"
  case teamSyncFailed = "team_sync_failed"
}

extension FeatureUse {
  public static func choosingDevices(
    _ devices: [RuleDevice]?,
    for item: RuleTree.Item,
    isSaved: Bool,
  ) -> FeatureUse? {
    guard isSaved else { return .ruleDevicesFailed }
    guard devices?.isEmpty == false else { return nil }
    switch item {
    case .rule: return .ruleDevicesChosen
    case .folder: return .folderDevicesChosen
    }
  }
}

extension EnvironmentValues {
  @Entry public var recordFeatureUse: @MainActor @Sendable (FeatureUse) -> Void = { _ in }
}
