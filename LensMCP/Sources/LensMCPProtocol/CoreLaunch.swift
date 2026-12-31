import Foundation

public enum CoreLaunch {
  // launchd: `kickstart` never returns when it can't start the job.
  public static func kickstart(restarting: Bool = false, timeout: Duration = .seconds(3)) async -> Bool {
    let service = "gui/\(getuid())/\(LensPreferences.coreAgentLabel)"
    return await run(
      "/bin/launchctl",
      arguments: restarting ? ["kickstart", "-k", service] : ["kickstart", service],
      timeout: timeout,
    ) == 0
  }

  static func run(_ executable: String, arguments: [String], timeout: Duration) async -> Int32? {
    let process = Process()
    process.executableURL = URL(filePath: executable)
    process.arguments = arguments
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    return await withCheckedContinuation { continuation in
      process.terminationHandler = { finished in
        continuation.resume(returning: finished.terminationReason == .exit ? finished.terminationStatus : nil)
      }
      do {
        try process.run()
      } catch {
        process.terminationHandler = nil
        continuation.resume(returning: nil)
        return
      }
      let seconds = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18
      DispatchQueue.global().asyncAfter(deadline: .now() + seconds) {
        if process.isRunning {
          process.terminate()
        }
      }
    }
  }
}
