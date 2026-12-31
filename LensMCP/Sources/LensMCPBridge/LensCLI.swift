import Foundation
import LensMCPProtocol

public struct CLIEnvironment: Sendable {
  public var version: String
  public var call: @Sendable (String, JSONValue) async -> ToolResult?
  public var isMCPEnabled: @Sendable () -> Bool
  public var setMCPEnabled: @Sendable (Bool) -> Void
  public var isMCPSwitchManaged: @Sendable () -> Bool
  public var readStandardInput: @Sendable () -> String?
  public var readFile: @Sendable (String) throws -> String
  public var writeFile: @Sendable (String, String) throws -> Void

  public init(
    version: String,
    call: @escaping @Sendable (String, JSONValue) async -> ToolResult?,
    isMCPEnabled: @escaping @Sendable () -> Bool,
    setMCPEnabled: @escaping @Sendable (Bool) -> Void,
    isMCPSwitchManaged: @escaping @Sendable () -> Bool = { false },
    readStandardInput: @escaping @Sendable () -> String?,
    readFile: @escaping @Sendable (String) throws -> String,
    writeFile: @escaping @Sendable (String, String) throws -> Void,
  ) {
    self.version = version
    self.call = call
    self.isMCPEnabled = isMCPEnabled
    self.setMCPEnabled = setMCPEnabled
    self.isMCPSwitchManaged = isMCPSwitchManaged
    self.readStandardInput = readStandardInput
    self.readFile = readFile
    self.writeFile = writeFile
  }
}

public struct CLIOutput: Sendable, Equatable {
  public var exitCode: Int32
  public var stdout: String
  public var stderr: String

  static func success(_ text: String) -> CLIOutput {
    CLIOutput(exitCode: 0, stdout: text.isEmpty ? "" : text + "\n", stderr: "")
  }

  static func failure(_ code: Int32, _ message: String) -> CLIOutput {
    CLIOutput(exitCode: code, stdout: "", stderr: message + "\n")
  }

  static func usage(_ problem: String? = nil) -> CLIOutput {
    failure(2, [problem, LensCLI.usage].compactMap(\.self).joined(separator: "\n\n"))
  }
}

public enum LensCLI {
  public static func run(_ arguments: [String], environment: CLIEnvironment) async -> CLIOutput {
    let printsJSON = arguments.contains("--json")
    let words = arguments.filter { $0 != "--json" }

    switch words.first {
    case nil:
      return .usage()

    case "-h", "--help", "help":
      return .success(usage)

    case "--version":
      return .success("lens \(environment.version)")

    case "status":
      guard words.count == 1 else { return .usage("status takes no arguments.") }
      return await call("get_status", [:], environment, asText: !printsJSON, render: CLIText.status)

    case "traffic":
      return await traffic(Array(words.dropFirst()), printsJSON, environment)

    case "rules":
      return await rules(Array(words.dropFirst()), printsJSON, environment)

    case "sessions":
      return await sessions(Array(words.dropFirst()), printsJSON, environment)

    case "tools":
      return .success(CLIText.tools())

    case "tool":
      return await tool(Array(words.dropFirst()), environment)

    case "mcp":
      return mcp(Array(words.dropFirst()), environment)

    case let command?:
      return .usage("Unknown command “\(command)”.")
    }
  }

  private static func traffic(_ words: [String], _ printsJSON: Bool, _ environment: CLIEnvironment) async -> CLIOutput {
    var arguments = [String: JSONValue]()
    var remaining = words[...]
    while let option = remaining.popFirst() {
      guard let key = trafficOptions[option] else { return .usage("Unknown traffic option “\(option)”.") }
      guard let value = remaining.popFirst() else { return .usage("\(option) needs a value.") }
      if key == "limit" {
        guard let limit = Int(value) else { return .usage("--limit needs a number.") }
        arguments[key] = .integer(limit)
      } else {
        arguments[key] = .string(value)
      }
    }
    return await call("list_transactions", .object(arguments), environment, asText: !printsJSON, render: CLIText.traffic)
  }

  private static let trafficOptions = [
    "--filter": "filter",
    "--contains": "contains",
    "--device": "device",
    "--after": "after",
    "--before": "before",
    "--limit": "limit",
  ]

  private static func rules(_ words: [String], _ printsJSON: Bool, _ environment: CLIEnvironment) async -> CLIOutput {
    switch (words.first, words.count) {
    case ("list", 1):
      return await call("list_rules", [:], environment, asText: !printsJSON, render: CLIText.rules)

    case ("enable", 2), ("disable", 2):
      let enabled = words[0] == "enable"
      return await call(
        "set_rule_enabled",
        ["id": .string(words[1]), "enabled": .bool(enabled)],
        environment,
        asText: !printsJSON,
        render: { CLIText.switched($0, on: enabled) },
      )

    case ("devices", 3...):
      let names = Array(words.dropFirst(2))
      guard names == ["--any"] || !names.contains(where: { $0.hasPrefix("-") }) else {
        return .usage("Use lens rules devices <id> <device>… or lens rules devices <id> --any.")
      }
      return await call(
        "set_rule_devices",
        ["id": .string(words[1]), "devices": .array(names == ["--any"] ? [] : names.map(JSONValue.string))],
        environment,
        asText: !printsJSON,
        render: CLIText.limited,
      )

    case ("export", _):
      return await exportRules(Array(words.dropFirst()), environment)

    case ("import", 2):
      return await importRules(path: words[1], printsJSON, environment)

    default:
      return .usage(
        "Use lens rules list, lens rules enable|disable <id>, lens rules devices <id> <device>…|--any, "
          + "lens rules export [--folder <id>] [<file>] or lens rules import <file>."
      )
    }
  }

  private static func sessions(_ words: [String], _ printsJSON: Bool, _ environment: CLIEnvironment) async -> CLIOutput {
    switch words.first {
    case "list" where words.count == 1:
      return await call("list_sessions", [:], environment, asText: !printsJSON, render: CLIText.sessions)

    case "export":
      var arguments: [String: JSONValue] = ["max_body_bytes": .integer(maxHARBodyBytes)]
      var path: String?
      var remaining = words.dropFirst()
      while let word = remaining.popFirst() {
        if word == "--session" {
          guard let id = remaining.popFirst() else { return .usage("--session needs a session id.") }
          arguments["session_id"] = .string(id)
        } else if path == nil, !word.hasPrefix("-") {
          path = word
        } else {
          return .usage("Use lens sessions export [--session <id>] [<file>].")
        }
      }
      return await writeExport("export_session_har", .object(arguments), to: path, environment) { summary, path in
        let count = summary?["entries"]?.intValue ?? 0
        return "Exported \(count) \(count == 1 ? "entry" : "entries") to \(path)."
      }

    default:
      return .usage("Use lens sessions list or lens sessions export [--session <id>] [<file>].")
    }
  }

  static let maxHARBodyBytes = 524_288

  private static func exportRules(_ words: [String], _ environment: CLIEnvironment) async -> CLIOutput {
    var arguments = [String: JSONValue]()
    var path: String?
    var remaining = words[...]
    while let word = remaining.popFirst() {
      if word == "--folder" {
        guard let id = remaining.popFirst() else { return .usage("--folder needs a folder id.") }
        arguments["folder_id"] = .string(id)
      } else if path == nil, !word.hasPrefix("-") {
        path = word
      } else {
        return .usage("Use lens rules export [--folder <id>] [<file>].")
      }
    }
    return await writeExport("export_rules", .object(arguments), to: path, environment) { summary, path in
      CLIText.exported(summary, path: path)
    }
  }

  private static func writeExport(
    _ tool: String,
    _ arguments: JSONValue,
    to path: String?,
    _ environment: CLIEnvironment,
    describe: (JSONValue?, String) -> String,
  ) async -> CLIOutput {
    guard let result = await environment.call(tool, arguments) else { return unreachable(environment) }
    if result.isError {
      return .failure(1, result.texts.joined(separator: "\n"))
    }
    guard result.texts.count == 2 else { return .failure(1, "Lens answered without a file.") }
    guard let path else { return .success(result.texts[1]) }
    do {
      try environment.writeFile(path, result.texts[1])
    } catch {
      return .failure(1, "Couldn't write \(path): \(error.localizedDescription)")
    }
    return .success(describe(try? JSONValue.decode(result.texts[0]), path))
  }

  private static func importRules(path: String, _ printsJSON: Bool, _ environment: CLIEnvironment) async -> CLIOutput {
    let text: String
    do {
      text = try environment.readFile(path)
    } catch {
      return .failure(1, "Couldn't read \(path): \(error.localizedDescription)")
    }
    let name = URL(filePath: path).deletingPathExtension().lastPathComponent
    return await call(
      "import_rules",
      ["file": .string(text), "name": .string(name)],
      environment,
      asText: !printsJSON,
      render: CLIText.imported,
    )
  }

  private static func tool(_ words: [String], _ environment: CLIEnvironment) async -> CLIOutput {
    guard let name = words.first, words.count <= 2 else {
      return .usage("Use lens tool <name> [<arguments JSON> | -].")
    }
    var arguments: JSONValue = [:]
    if words.count == 2 {
      let text = words[1] == "-" ? environment.readStandardInput() ?? "" : words[1]
      guard let parsed = try? JSONValue.decode(text), parsed.objectValue != nil else {
        return .usage("Tool arguments must be a JSON object, such as '{\"id\": \"…\"}'.")
      }
      arguments = parsed
    }
    return await call(name, arguments, environment)
  }

  private static func mcp(_ words: [String], _ environment: CLIEnvironment) -> CLIOutput {
    switch words {
    case []:
      if environment.isMCPEnabled() {
        return .success(mcpOnMessage)
      }
      return .success(environment.isMCPSwitchManaged() ? mcpManagedOffMessage : mcpOffMessage)

    case ["on"] where environment.isMCPSwitchManaged(), ["off"] where environment.isMCPSwitchManaged():
      return .failure(1, mcpManagedMessage)

    case ["on"]:
      environment.setMCPEnabled(true)
      return .success(mcpOnMessage)

    case ["off"]:
      environment.setMCPEnabled(false)
      return .success(mcpOffMessage)

    default:
      return .usage("Use lens mcp, lens mcp on or lens mcp off.")
    }
  }

  static let mcpManagedMessage = """
    Your organization manages Lens's MCP setting with a configuration profile, so lens mcp can't change it.
    """

  static let mcpOnMessage = "MCP is on. AI clients and the lens command can reach Lens while it runs."
  static let mcpOffMessage = "MCP is off. Turn it on with lens mcp on."
  static let mcpManagedOffMessage = "MCP is off. Your organization manages this setting with a configuration profile."

  private static func call(
    _ tool: String,
    _ arguments: JSONValue,
    _ environment: CLIEnvironment,
    asText: Bool = false,
    render: (JSONValue) -> String? = { _ in nil },
  ) async -> CLIOutput {
    guard let result = await environment.call(tool, arguments) else { return unreachable(environment) }
    let text = result.texts.joined(separator: "\n")
    if result.isError {
      return .failure(1, text)
    }
    guard asText else { return .success(text) }
    return .success((try? JSONValue.decode(text)).flatMap(render) ?? text)
  }

  private static func unreachable(_ environment: CLIEnvironment) -> CLIOutput {
    if environment.isMCPEnabled() {
      return .failure(3, notRunningMessage)
    }
    return .failure(3, environment.isMCPSwitchManaged() ? mcpManagedOffForCommandMessage : mcpOffForCommandMessage)
  }

  static let mcpOffForCommandMessage = """
    Lens's MCP server is off, and the lens command needs it. Turn it on with lens mcp on, or in Lens › Settings › MCP.
    """

  static let mcpManagedOffForCommandMessage = """
    Lens's MCP server is off, and the lens command needs it. Your organization turned it off with a configuration profile.
    """

  static let notRunningMessage = """
    Lens isn't running, and it couldn't be opened in time. Open Lens and try again.
    """

  static let usage = """
    Usage: lens <command> [--json]

    Commands:
      status                      Proxy, capture and breakpoint state
      traffic [options]           Captured traffic, newest first
        --filter <query>          Lens filter, e.g. "status>=400 host~api.example.com"
        --contains <text>         Text in the URL, headers or bodies
        --device <device>         One device's traffic: a simulator's name or UDID, an address, or this-mac
        --after <id>              Only traffic captured after this transaction
        --before <id>             Older traffic, before this transaction
        --limit <n>               At most n rows (default 50)
      rules list                  Rules in the active Space, in apply order
      rules enable <id>           Turn a rule or folder on (needs Control)
      rules disable <id>          Turn a rule or folder off (needs Control)
      rules devices <id> <device>…  Apply a rule or folder to these devices only (needs Control)
        --any                     To every device again, instead of naming some
      rules export [<file>]       Save the rules as a .lensrules file (or print it)
        --folder <id>             Only this folder and what it holds
      rules import <file>         Add a .lensrules file's rules in a new folder, switched off (needs Control)
      sessions list               Saved sessions in the active Space
      sessions export [<file>]    Save the live capture as a HAR file (or print it)
        --session <id>            A saved session instead
      tools                       Tools lens tool can call
      tool <name> [<json> | -]    Call any Lens tool with a JSON object of arguments (- reads standard input)
      mcp [on | off]              Show or switch Lens's MCP server, which the lens command uses too

    Options:
      --json                      Print the tool's JSON instead of text
      --version                   Print the version
      -h, --help                  Print this help

    lens uses the same access as AI clients: Settings › MCP decides whether it can change Lens.
    """
}
