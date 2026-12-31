import Foundation

nonisolated enum OpenedURL: Equatable {
  case harFile(URL)
  case otherFile
  case teamInvite(TeamInvite)
  case authorizationCallback(URL)

  init(_ url: URL) {
    if url.isFileURL {
      self = url.isHARFile ? .harFile(url) : .otherFile
    } else if let invite = TeamInvite(url) {
      self = .teamInvite(invite)
    } else {
      self = .authorizationCallback(url)
    }
  }
}

nonisolated extension URL {
  var isHARFile: Bool {
    isFileURL && pathExtension.lowercased() == "har"
  }
}
