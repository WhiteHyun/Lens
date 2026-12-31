import SwiftUI

public enum WorkspacePage: Int, CaseIterable, Identifiable {
  case allTraffic = 1
  case rules
  case sessions
  case collections

  public var id: Self {
    self
  }

  public var title: LocalizedStringResource {
    switch self {
    case .allTraffic: "All Traffic"
    case .rules: "Rules"
    case .sessions: "Sessions"
    case .collections: "Collections"
    }
  }

  public var name: String {
    switch self {
    case .allTraffic: "traffic"
    case .rules: "rules"
    case .sessions: "sessions"
    case .collections: "collections"
    }
  }

  public var symbol: String {
    switch self {
    case .allTraffic: "waveform.path.ecg"
    case .rules: "square.3.layers.3d"
    case .sessions: "clock"
    case .collections: "folder"
    }
  }

  public var key: KeyEquivalent {
    KeyEquivalent(Character("\(rawValue)"))
  }

  public var shortcut: String {
    "⌘\(rawValue)"
  }
}
