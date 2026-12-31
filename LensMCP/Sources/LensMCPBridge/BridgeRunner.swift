import Foundation
import LensMCPProtocol
import MCP

public enum BridgeRunner {
  public static func run(
    version: String = bundleVersion(),
    socketPath: String = MCPWire.defaultSocketPath(),
  ) async {
    signal(SIGPIPE, SIG_IGN)
    let app = LensAppConnection(
      socketPath: socketPath,
      bridgeVersion: version,
      client: nil,
      launchApp: { await LensAppLauncher.wakeCoreOrLaunch() },
      openApp: { await LensAppLauncher.launch() },
    )
    do {
      let (server, updates) = try await start(transport: DrainingStdioTransport(), app: app, version: version)
      defer { updates.cancel() }
      try await server.waitUntilFinished()
      await server.stop()
    } catch {
      FileHandle.standardError.write(Data("Lens MCP stopped: \(error)\n".utf8))
    }
    await app.close()
  }

  static func start(
    transport: any Transport,
    app: LensAppConnection,
    version: String,
  ) async throws -> (Server, Task<Void, Never>) {
    let server = Server(
      info: Implementation(name: "lens", version: version, title: "Lens"),
      instructions: LensToolCatalog.instructions,
      capabilities: [.tools(listChanged: true)],
      configuration: [.protocolVersions([
        Version.v2026_07_28,
        Version.v2025_11_25,
        Version.v2025_06_18,
        Version.v2025_03_26,
      ])],
      admissionCheck: { context in
        if context.isStateless || context.method == "initialize" {
          await app.introduce(context.lensClient)
        }
      },
    )
    await server.setHandler(for: ListTools.self) { _, _ in
      let tools = try await LensToolCatalog.listed(app.access).map { try $0.sdkTool() }
      return .init(tools: tools)
    }
    await server.setHandler(for: CallTool.self) { params, context in
      guard await LensToolCatalog.listed(app.access).contains(where: { $0.name == params.name }) else {
        throw MCPError.invalidParams("Unknown tool: \(params.name)")
      }
      let arguments = params.arguments.map { JSONValue.object($0.mapValues(JSONValue.init)) } ?? .null
      let result = await app.call(params.name, arguments: arguments, from: context.lensClient)
      return .init(content: result.texts.map { .text($0) }, isError: result.isError)
    }

    let changes = await app.accessChanges()
    try await server.start(transport: transport)
    let updates = Task {
      var previous = ToolAccess.coreReadOnly
      for await access in changes where access != previous {
        previous = access
        try? await server.notify(ToolListChangedNotification.message())
      }
    }
    return (server, updates)
  }

  public static func bundleVersion() -> String {
    let contents = Bundle.main.executableURL?
      .resolvingSymlinksInPath()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
    let plist = contents.flatMap { try? Data(contentsOf: $0.appending(path: "Info.plist")) }
    let info = plist.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
      ?? Bundle.main.infoDictionary
      ?? [:]
    guard let short = info["CFBundleShortVersionString"] as? String else { return "dev" }
    let build = info["CFBundleVersion"] as? String
    return build.map { "\(short) (\($0))" } ?? short
  }
}

extension ToolDefinition {
  func sdkTool() throws -> MCP.Tool {
    try JSONDecoder().decode(MCP.Tool.self, from: JSONEncoder().encode(jsonValue))
  }
}

extension Server.HandlerContext {
  fileprivate var lensClient: ClientIdentity? {
    clientInfo.map { ClientIdentity(name: $0.name, version: $0.version) }
  }
}

extension JSONValue {
  fileprivate init(_ value: MCP.Value) {
    switch value {
    case .null: self = .null
    case let .bool(value): self = .bool(value)
    case let .int(value): self = .integer(value)
    case let .double(value): self = .double(value)
    case let .string(value): self = .string(value)
    case let .array(values): self = .array(values.map(Self.init))
    case let .object(values): self = .object(values.mapValues(Self.init))
    }
  }
}
