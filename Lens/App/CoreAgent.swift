import Foundation
import LensMCPProtocol
import ServiceManagement

enum CoreAgent {
  static let label: String = LensPreferences.coreAgentLabel

  private static var service: SMAppService {
    .agent(plistName: "\(label).plist")
  }

  static var status: SMAppService.Status {
    service.status
  }

  static func register() throws {
    guard service.status != .enabled else { return }
    try service.register()
  }

  static func unregister() async throws {
    try await service.unregister()
  }

  static func reregister() async -> Bool {
    try? await service.unregister()
    do {
      try service.register()
      return true
    } catch {
      return false
    }
  }

  @discardableResult
  static func wake() async -> Bool {
    await CoreLaunch.kickstart()
  }

  @discardableResult
  static func restart() async -> Bool {
    await CoreLaunch.kickstart(restarting: true)
  }

  static func bundledBuild() -> String {
    let binary = Bundle.main.bundleURL
      .appending(path: "Contents/Library/LoginItems/LensCore.app/Contents/MacOS/LensCore")
    let modified = (try? binary.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    return "\(AccountInstallation.currentAppVersion()) \(modified?.timeIntervalSince1970 ?? 0)"
  }
}
