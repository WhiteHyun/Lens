import Foundation

public nonisolated enum RuleEditorField: Hashable, Sendable {
  case pattern
  case matchLimit
  case status
  case localPath
  case action(UUID)

  var isInWhen: Bool {
    switch self {
    case .matchLimit, .pattern: true
    case .action, .localPath, .status: false
    }
  }
}
