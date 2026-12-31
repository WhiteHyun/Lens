import Foundation
import LensMCPBridge
import LensMCPProtocol
import Synchronization
import Testing

struct LensCLITests {
  private final class FakeLens: Sendable {
    let calls: Mutex<[(tool: String, arguments: JSONValue)]> = .init([])
    let answers: [String: ToolResult]
    let reachable: Bool
    let mcpEnabled: Mutex = .init(false)
    let stdin: String?
    let files: Mutex<[String: String]> = .init([:])

    init(answers: [String: ToolResult] = [:], reachable: Bool = true, mcpEnabled: Bool = true, stdin: String? = nil) {
      self.answers = answers
      self.reachable = reachable
      self.stdin = stdin
      self.mcpEnabled.withLock { $0 = mcpEnabled }
    }

    var environment: CLIEnvironment {
      CLIEnvironment(
        version: "9.9 (1)",
        call: { tool, arguments in
          guard self.reachable else { return nil }
          self.calls.withLock { $0.append((tool, arguments)) }
          return self.answers[tool] ?? ToolResult(texts: ["{}"])
        },
        isMCPEnabled: { self.mcpEnabled.withLock { $0 } },
        setMCPEnabled: { enabled in self.mcpEnabled.withLock { $0 = enabled } },
        readStandardInput: { self.stdin },
        readFile: { path in
          guard let text = self.files.withLock({ $0[path] }) else { throw CocoaError(.fileNoSuchFile) }
          return text
        },
        writeFile: { path, text in self.files.withLock { $0[path] = text } },
      )
    }

    var recordedCalls: [(tool: String, arguments: JSONValue)] {
      calls.withLock { $0 }
    }
  }

  private func json(_ value: JSONValue) -> ToolResult {
    ToolResult(texts: [value.encoded()])
  }

  @Test
  func `status reads get_status and prints it as text`() async {
    let lens = FakeLens(answers: [
      "get_status": json([
        "lens_version": "9.9 (1)",
        "proxy": ["running": true, "endpoint": "127.0.0.1:9090", "system_proxy": false],
        "capture": [
          "paused": false,
          "recording": true,
          "transactions": 12,
          "latest_transaction_id": "6F1C7E2A-0000-0000-0000-000000000001",
        ],
        "breakpoints": ["paused": 2],
      ])
    ])

    let output = await LensCLI.run(["status"], environment: lens.environment)

    #expect(output.exitCode == 0)
    #expect(lens.recordedCalls.map(\.tool) == ["get_status"])
    #expect(output.stdout == """
      Lens 9.9 (1)
      Proxy: running at 127.0.0.1:9090
      System proxy: off
      Capture: 12 transactions, recording
      Latest transaction: 6F1C7E2A-0000-0000-0000-000000000001
      Paused at breakpoints: 2

      """)
  }

  @Test
  func `--json prints the tool's own JSON`() async {
    let status: JSONValue = ["lens_version": "9.9 (1)"]
    let lens = FakeLens(answers: ["get_status": json(status)])

    let output = await LensCLI.run(["status", "--json"], environment: lens.environment)

    #expect(output.exitCode == 0)
    #expect(output.stdout == status.encoded() + "\n")
  }

  @Test
  func `traffic passes its options to list_transactions and prints one row per transaction`() async {
    let lens = FakeLens(answers: [
      "list_transactions": json([
        "transactions": [
          [
            "id": "00000000-0000-0000-0000-000000000002",
            "method": "POST",
            "url": "https://api.example.com/orders",
            "status": 500,
            "duration_ms": 1234,
            "state": "completed",
          ],
          [
            "id": "00000000-0000-0000-0000-000000000001",
            "method": "GET",
            "url": "https://api.example.com/items",
            "status": .null,
            "duration_ms": .null,
            "state": "failed",
          ],
        ],
        "next_before": "00000000-0000-0000-0000-000000000001",
      ])
    ])

    let output = await LensCLI.run(
      ["traffic", "--filter", "host~example", "--contains", "token", "--limit", "2"],
      environment: lens.environment,
    )

    #expect(output.exitCode == 0)
    #expect(lens.recordedCalls.first?.tool == "list_transactions")
    #expect(lens.recordedCalls.first?.arguments == ["filter": "host~example", "contains": "token", "limit": 2])
    #expect(output.stdout == """
      POST     500  1234 ms  https://api.example.com/orders  00000000-0000-0000-0000-000000000002
      GET   failed        —  https://api.example.com/items  00000000-0000-0000-0000-000000000001
      More: lens traffic --before 00000000-0000-0000-0000-000000000001

      """)
  }

  @Test
  func `traffic says so when nothing matches`() async {
    let lens = FakeLens(answers: ["list_transactions": json(["transactions": [], "next_before": .null])])

    let output = await LensCLI.run(["traffic"], environment: lens.environment)

    #expect(output.stdout == "No matching traffic.\n")
  }

  @Test
  func `rules list prints each rule with its switch and folder`() async {
    let lens = FakeLens(answers: [
      "list_rules": json([
        "space": "Personal",
        "breakpoints_armed": false,
        "folders": [["id": "F0000000-0000-0000-0000-000000000001", "name": "Agent changes"]],
        "rules": [
          [
            "id": "A0000000-0000-0000-0000-000000000001",
            "kind": "map_local",
            "name": "Mock orders",
            "enabled": true,
            "applies": false,
            "folder_id": "F0000000-0000-0000-0000-000000000001",
            "summary": "POST */orders → respond 500 (inline body)",
          ],
          [
            "id": "A0000000-0000-0000-0000-000000000002",
            "kind": "breakpoint",
            "name": "Pause login",
            "enabled": false,
            "applies": false,
            "folder_id": .null,
            "summary": "ANY */login → pause request",
          ],
        ],
      ])
    ])

    let output = await LensCLI.run(["rules", "list"], environment: lens.environment)

    #expect(output.exitCode == 0)
    #expect(output.stdout == """
      Space: Personal (breakpoints disarmed)
      on (folder off)  Map Local   Mock orders [Agent changes]  POST */orders → respond 500 (inline body)  \
      A0000000-0000-0000-0000-000000000001
      off              Breakpoint  Pause login  ANY */login → pause request  A0000000-0000-0000-0000-000000000002

      """)
  }

  @Test
  func `rules enable and disable call set_rule_enabled`() async {
    let lens = FakeLens(answers: ["set_rule_enabled": json(["rule": ["name": "Mock orders", "enabled": false]])])
    let id = "A0000000-0000-0000-0000-000000000001"

    let disabled = await LensCLI.run(["rules", "disable", id], environment: lens.environment)
    _ = await LensCLI.run(["rules", "enable", id], environment: lens.environment)

    #expect(disabled.stdout == "Turned off “Mock orders”.\n")
    #expect(lens.recordedCalls.map(\.arguments) == [
      ["id": .string(id), "enabled": false],
      ["id": .string(id), "enabled": true],
    ])
  }

  private let pro: JSONValue = ["device": "simulator:AAAA", "name": "iPhone 17 Pro · iOS 27.2"]
  private let phone: JSONValue = ["device": "192.168.0.24", "name": "iPhone"]

  @Test
  func `status lists the devices a rule can be given to`() async {
    let lens = FakeLens(answers: ["get_status": json(["lens_version": "9.9 (1)", "devices": [pro, phone]])])

    let output = await LensCLI.run(["status"], environment: lens.environment)

    #expect(output.stdout.hasSuffix("""
      Devices:
        iPhone 17 Pro · iOS 27.2  simulator:AAAA
        iPhone                    192.168.0.24

      """))
  }

  @Test
  func `traffic --device asks for one device's traffic`() async {
    let lens = FakeLens()

    _ = await LensCLI.run(["traffic", "--device", "iPhone 17 Pro"], environment: lens.environment)

    #expect(lens.recordedCalls.map(\.tool) == ["list_transactions"])
    #expect(lens.recordedCalls.first?.arguments == ["device": "iPhone 17 Pro"])
  }

  @Test
  func `rules devices limits a rule to the named devices, and --any opens it to every one`() async {
    let limited = FakeLens(answers: ["set_rule_devices": json(["rule": ["name": "Mock", "devices": [pro, phone]]])])

    let some = await LensCLI.run(
      ["rules", "devices", "R1", "iPhone 17 Pro", "192.168.0.24"],
      environment: limited.environment,
    )

    #expect(limited.recordedCalls.first?.arguments == ["id": "R1", "devices": ["iPhone 17 Pro", "192.168.0.24"]])
    #expect(some.stdout == "“Mock” applies to iPhone 17 Pro · iOS 27.2, iPhone (192.168.0.24) only.\n")

    let open = FakeLens(answers: ["set_rule_devices": json(["folder": ["name": "Checkout"]])])
    let every = await LensCLI.run(["rules", "devices", "F1", "--any"], environment: open.environment)

    #expect(open.recordedCalls.first?.arguments == ["id": "F1", "devices": []])
    #expect(every.stdout == "“Checkout” applies to every device.\n")
  }

  @Test
  func `rules devices says when a rule applies to nothing until its devices are chosen again`() async {
    let lens = FakeLens(answers: [
      "set_rule_devices": json([
        "rule": [
          "name": "Mock",
          "devices": [],
          "devices_note": "It is limited to devices that aren't on this Mac.",
        ],
        "note": "Its folder chooses its devices.",
      ])
    ])

    let output = await LensCLI.run(["rules", "devices", "R1", "--any"], environment: lens.environment)

    #expect(output.stdout == """
      “Mock” applies to no request until its devices are chosen again on this Mac.
      Its folder chooses its devices.

      """)
  }

  @Test(arguments: [["R1"], ["R1", "--all"], ["R1", "iPhone 17 Pro", "--any"]])
  func `rules devices needs a device or --any, and calls nothing without`(arguments: [String]) async {
    let lens = FakeLens()

    let output = await LensCLI.run(["rules", "devices"] + arguments, environment: lens.environment)

    #expect(output.exitCode == 2)
    #expect(lens.recordedCalls.isEmpty)
  }

  @Test
  func `rules list names a rule's devices, and says when they must be chosen again`() async {
    let lens = FakeLens(answers: [
      "list_rules": json([
        "rules": [
          [
            "id": "R1",
            "kind": "map_local",
            "name": "Mock",
            "enabled": true,
            "applies": true,
            "summary": "GET */items",
            "devices": [pro],
          ],
          [
            "id": "R2",
            "kind": "map_local",
            "name": "Old",
            "enabled": true,
            "applies": false,
            "summary": "GET */old",
            "devices": [],
            "devices_note": "It is limited to devices that aren't on this Mac.",
          ],
        ]
      ])
    ])

    let output = await LensCLI.run(["rules", "list"], environment: lens.environment)

    #expect(output.stdout.contains("GET */items · only iPhone 17 Pro · iOS 27.2"))
    #expect(output.stdout.contains("on (choose devices again)"))
  }

  @Test
  func `rules export writes the file Lens returns`() async {
    let lens = FakeLens(answers: [
      "export_rules": ToolResult(texts: [#"{"rule_count":2,"folder_count":1}"#, #"{"formatVersion":1,"items":[]}"#])
    ])
    let folder = "F0000000-0000-0000-0000-000000000001"

    let output = await LensCLI.run(["rules", "export", "--folder", folder, "team.lensrules"], environment: lens.environment)

    #expect(output.exitCode == 0, "\(output.stderr)")
    #expect(lens.recordedCalls.first?.arguments == ["folder_id": .string(folder)])
    #expect(lens.files.withLock { $0["team.lensrules"] } == #"{"formatVersion":1,"items":[]}"#)
    #expect(output.stdout == "Exported 2 rules and 1 folder to team.lensrules.\n")
  }

  @Test
  func `rules export without a path prints the file`() async {
    let lens = FakeLens(answers: ["export_rules": ToolResult(texts: ["{}", #"{"formatVersion":1}"#])])

    let output = await LensCLI.run(["rules", "export"], environment: lens.environment)

    #expect(lens.recordedCalls.first?.arguments == [:])
    #expect(output.stdout == #"{"formatVersion":1}"# + "\n")
  }

  @Test
  func `rules import sends the file's contents and names the folder after it`() async {
    let lens = FakeLens(answers: [
      "import_rules": json([
        "folder": ["id": "F0000000-0000-0000-0000-000000000009", "name": "Imported – team", "enabled": false],
        "rule_count": 3,
        "local_file_rules": ["Orders from disk"],
      ])
    ])
    lens.files.withLock { $0["/tmp/x/team.lensrules"] = "FILE" }

    let output = await LensCLI.run(["rules", "import", "/tmp/x/team.lensrules"], environment: lens.environment)

    #expect(output.exitCode == 0, "\(output.stderr)")
    #expect(lens.recordedCalls.first?.tool == "import_rules")
    #expect(lens.recordedCalls.first?.arguments == ["file": "FILE", "name": "team"])
    #expect(output.stdout == """
      Imported 3 rules into “Imported – team”, switched off.
      Turn it on with: lens rules enable F0000000-0000-0000-0000-000000000009
      These Map Local rules answer from a file that may not be on this Mac: Orders from disk

      """)
  }

  @Test
  func `rules import of a missing file is an error before calling Lens`() async {
    let lens = FakeLens()

    let output = await LensCLI.run(["rules", "import", "nope.lensrules"], environment: lens.environment)

    #expect(output.exitCode == 1)
    #expect(output.stderr.contains("nope.lensrules"))
    #expect(lens.recordedCalls.isEmpty)
  }

  @Test
  func `sessions export writes the HAR for a session with whole bodies`() async {
    let lens = FakeLens(answers: [
      "export_session_har": ToolResult(texts: [#"{"entries":12}"#, #"{"log":{}}"#])
    ])
    let session = "5E000000-0000-0000-0000-000000000001"

    let output = await LensCLI.run(["sessions", "export", "--session", session, "login.har"], environment: lens.environment)

    #expect(output.exitCode == 0, "\(output.stderr)")
    #expect(lens.recordedCalls.first?.arguments == ["session_id": .string(session), "max_body_bytes": 524_288])
    #expect(lens.files.withLock { $0["login.har"] } == #"{"log":{}}"#)
    #expect(output.stdout == "Exported 12 entries to login.har.\n")
  }

  @Test
  func `sessions list prints one session per line`() async {
    let lens = FakeLens(answers: [
      "list_sessions": json([
        "sessions": [
          ["id": "5E000000-0000-0000-0000-000000000001", "name": "Login bug", "kind": "snapshot", "transactions": 12]
        ],
        "recording": .null,
      ])
    ])

    let output = await LensCLI.run(["sessions", "list"], environment: lens.environment)

    #expect(output.stdout == "Login bug  snapshot  12 transactions  5E000000-0000-0000-0000-000000000001\n")
  }

  @Test
  func `tool calls any tool with JSON arguments and prints its text`() async {
    let lens = FakeLens(answers: ["get_transaction": ToolResult(texts: ["{\"id\":\"x\"}"])])

    let output = await LensCLI.run(["tool", "get_transaction", #"{"id":"x","body":"none"}"#], environment: lens.environment)

    #expect(output.exitCode == 0)
    #expect(lens.recordedCalls.first?.tool == "get_transaction")
    #expect(lens.recordedCalls.first?.arguments == ["id": "x", "body": "none"])
    #expect(output.stdout == "{\"id\":\"x\"}\n")
  }

  @Test
  func `tool reads its arguments from standard input given -`() async {
    let lens = FakeLens(stdin: #"{"armed": true}"#)

    _ = await LensCLI.run(["tool", "set_breakpoints_armed", "-"], environment: lens.environment)

    #expect(lens.recordedCalls.first?.arguments == ["armed": true])
  }

  @Test
  func `a tool error goes to standard error with exit code 1`() async {
    let lens = FakeLens(answers: ["create_rule": .error("Control is off.")])

    let output = await LensCLI.run(["tool", "create_rule", "{}"], environment: lens.environment)

    #expect(output.exitCode == 1)
    #expect(output.stdout.isEmpty)
    #expect(output.stderr == "Control is off.\n")
  }

  @Test
  func `arguments that are not a JSON object are a usage error and call nothing`() async {
    let lens = FakeLens()

    let output = await LensCLI.run(["tool", "get_status", "[1]"], environment: lens.environment)

    #expect(output.exitCode == 2)
    #expect(lens.recordedCalls.isEmpty)
    #expect(output.stderr.contains("JSON object"))
  }

  @Test
  func `tools lists every tool and marks the ones that need Control`() async {
    let output = await LensCLI.run(["tools"], environment: FakeLens().environment)

    let lines = output.stdout.split(separator: "\n").map(String.init)
    #expect(lines.contains { $0.hasPrefix("get_status ") })
    #expect(lines.contains { $0.hasPrefix("create_rule ") && $0.contains("(Control)") })
    #expect(lines.count == LensToolCatalog.tools.count + LensToolCatalog.controlTools.count)
  }

  @Test
  func `with MCP off a command explains how to turn it on`() async {
    let lens = FakeLens(reachable: false, mcpEnabled: false)

    let output = await LensCLI.run(["status"], environment: lens.environment)

    #expect(output.exitCode == 3)
    #expect(output.stderr.contains("lens mcp on"))
  }

  @Test
  func `with MCP on but no Lens a command asks to open Lens`() async {
    let lens = FakeLens(reachable: false, mcpEnabled: true)

    let output = await LensCLI.run(["status"], environment: lens.environment)

    #expect(output.exitCode == 3)
    #expect(output.stderr.contains("Open Lens"))
  }

  @Test
  func `mcp on and off change the setting without reaching Lens`() async {
    let lens = FakeLens(reachable: false, mcpEnabled: false)

    let on = await LensCLI.run(["mcp", "on"], environment: lens.environment)
    #expect(on.exitCode == 0)
    #expect(lens.mcpEnabled.withLock { $0 })
    #expect(await LensCLI.run(["mcp"], environment: lens.environment).stdout.hasPrefix("MCP is on"))

    _ = await LensCLI.run(["mcp", "off"], environment: lens.environment)
    #expect(!lens.mcpEnabled.withLock { $0 })
    #expect(lens.recordedCalls.isEmpty)
  }

  @Test
  func `mcp on and off refuse when an organization manages the switch`() async {
    let lens = FakeLens(reachable: false, mcpEnabled: false)
    var environment = lens.environment
    environment.isMCPSwitchManaged = { true }

    let on = await LensCLI.run(["mcp", "on"], environment: environment)
    let off = await LensCLI.run(["mcp", "off"], environment: environment)

    #expect(on.exitCode == 1)
    #expect(on.stderr.contains("Your organization manages"))
    #expect(off.exitCode == 1)
    #expect(!lens.mcpEnabled.withLock { $0 })
    let status = await LensCLI.run(["mcp"], environment: environment)
    #expect(status.stdout.contains("Your organization manages"))
    let command = await LensCLI.run(["traffic"], environment: environment)
    #expect(command.exitCode == 3)
    #expect(command.stderr.contains("Your organization turned it off"))
    #expect(!command.stderr.contains("lens mcp on"))
  }

  @Test
  func `no command or an unknown one prints usage with exit code 2`() async {
    let none = await LensCLI.run([], environment: FakeLens().environment)
    let unknown = await LensCLI.run(["frobnicate"], environment: FakeLens().environment)

    #expect(none.exitCode == 2)
    #expect(none.stderr.contains("Usage: lens"))
    #expect(unknown.exitCode == 2)
    #expect(unknown.stderr.contains("frobnicate"))
  }

  @Test
  func `help and version go to standard output`() async {
    let help = await LensCLI.run(["--help"], environment: FakeLens().environment)
    let version = await LensCLI.run(["--version"], environment: FakeLens().environment)

    #expect(help.exitCode == 0)
    #expect(help.stdout.contains("Usage: lens"))
    #expect(version.stdout == "lens 9.9 (1)\n")
  }

  @Test
  func `the executable runs the CLI when named lens or given arguments, the MCP bridge otherwise`() {
    #expect(LensExecutable.mode(arguments: ["/usr/local/bin/lens"]) == .cli)
    #expect(LensExecutable.mode(arguments: ["/Applications/Lens.app/Contents/MacOS/lens-mcp", "status"]) == .cli)
    #expect(LensExecutable.mode(arguments: ["/Applications/Lens.app/Contents/MacOS/lens-mcp"]) == .bridge)
  }
}
