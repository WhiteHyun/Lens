import Foundation

// swiftlint:disable:next no_unchecked_sendable
final nonisolated class SystemProxyOperationCoordinator: @unchecked Sendable {
  private let lock: NSLock = .init()
  private var currentToken: String?
  private var watcherToken: String?
  private var hasWatcher = false

  func claim(_ token: String) {
    lock.withLock { currentToken = token }
  }

  func isCurrent(_ token: String) -> Bool {
    lock.withLock { currentToken == token }
  }

  func watcherStarted(token: String?) -> Bool {
    lock.withLock {
      guard currentToken == token else {
        hasWatcher = false
        watcherToken = nil
        return false
      }
      hasWatcher = true
      watcherToken = token
      return true
    }
  }

  func watcherStopped(token _: String?) {
    lock.withLock {
      hasWatcher = false
      watcherToken = nil
    }
  }

  func finish(_ token: String) {
    lock.withLock {
      guard currentToken == token else { return }
      currentToken = hasWatcher ? watcherToken : nil
    }
  }

  func watchedProcessExited(token: String?) {
    lock.withLock {
      guard hasWatcher, watcherToken == token else { return }
      hasWatcher = false
      watcherToken = nil
      if currentToken == token {
        currentToken = nil
      }
    }
  }

  func isActiveWatcher(token: String?) -> Bool {
    lock.withLock { hasWatcher && watcherToken == token }
  }

  var allowsTokenlessOperation: Bool {
    lock.withLock { currentToken == nil }
  }
}
