import Foundation
import LensMCPProtocol

public enum LensExecutable {
  public enum Mode: Equatable, Sendable {
    case bridge
    case cli
  }

  public static func mode(arguments: [String]) -> Mode {
    let name = arguments.first.map { URL(filePath: $0).lastPathComponent }
    return name == "lens" || arguments.count > 1 ? .cli : .bridge
  }

  public static func main(arguments: [String] = CommandLine.arguments) async {
    switch mode(arguments: arguments) {
    case .bridge:
      await BridgeRunner.run()

    case .cli:
      let output = await LensCLI.run(Array(arguments.dropFirst()), environment: .live())
      FileHandle.standardOutput.write(Data(output.stdout.utf8))
      FileHandle.standardError.write(Data(output.stderr.utf8))
      exit(output.exitCode)
    }
  }
}

extension CLIEnvironment {
  public static func live(
    version: String = BridgeRunner.bundleVersion(),
    socketPath: String = MCPWire.defaultSocketPath(),
  ) -> CLIEnvironment {
    let connection = LensAppConnection(
      socketPath: socketPath,
      role: .cli,
      bridgeVersion: version,
      client: .lensCLI(version: version),
      launchApp: { await LensAppLauncher.wakeCoreOrLaunch() },
      openApp: { await LensAppLauncher.launch() },
    )
    let domain = LensPreferences.domain
    let key = LensPreferences.mcpEnabledKey
    return CLIEnvironment(
      version: version,
      call: { tool, arguments in
        await connection.connect(launchingIfNeeded: true)
        guard await connection.isReachable else { return nil }
        return await connection.call(tool, arguments: arguments)
      },
      isMCPEnabled: {
        CFPreferencesAppSynchronize(domain as CFString)
        return CFPreferencesCopyAppValue(key as CFString, domain as CFString) as? Bool ?? false
      },
      setMCPEnabled: { enabled in
        CFPreferencesSetAppValue(key as CFString, enabled as CFBoolean, domain as CFString)
        CFPreferencesAppSynchronize(domain as CFString)
        DistributedNotificationCenter.default().postNotificationName(
          LensPreferences.mcpSettingsChanged,
          object: nil,
          deliverImmediately: true,
        )
      },
      isMCPSwitchManaged: { LensPreferences.isManaged(key) },
      readStandardInput: {
        String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8)
      },
      readFile: { path in try String(contentsOfFile: path, encoding: .utf8) },
      writeFile: { path, text in try Data(text.utf8).write(to: URL(filePath: path), options: .atomic) },
    )
  }
}
