import Foundation
import LensMCPProtocol
import Testing

struct ToolDefinitionTests {
  @Test
  func `write tools are annotated as such`() {
    let delete = ToolDefinition(
      name: "delete",
      description: "Delete.",
      inputSchema: ["type": "object"],
      isReadOnly: false,
      isDestructive: true,
    )

    #expect(delete.jsonValue["annotations"] == [
      "readOnlyHint": false,
      "destructiveHint": true,
      "openWorldHint": false,
    ])
  }

  @Test
  func `wire messages round-trip the tool access`() {
    let welcome = MCPWire.Message.welcome(
      wire: MCPWire.version,
      appVersion: "1.0",
      access: ToolAccess(control: true, fullTools: false),
    )
    let access = MCPWire.Message.access(ToolAccess(control: false, fullTools: true))

    #expect(MCPWire.Message.decode(welcome.encoded()) == welcome)
    #expect(MCPWire.Message.decode(access.encoded()) == access)
  }
}

struct WireFramingTests {
  @Test
  func `frames survive being split and joined across reads`() throws {
    let first = WireFrame(header: Data(#"{"type":"hello"}"#.utf8), payload: Data([0x0A, 0x00, 0xFF]))
    let second = WireFrame(header: Data("{}".utf8))
    let bytes = WireFraming.encode(first) + WireFraming.encode(second)

    var buffer = Data(bytes.prefix(5))
    #expect(try WireFraming.decode(&buffer).isEmpty)
    buffer.append(bytes.dropFirst(5))
    #expect(try WireFraming.decode(&buffer) == [first, second])
    #expect(buffer.isEmpty)
  }

  @Test
  func `a frame claiming an impossible size is refused`() {
    var tooLarge = Data([0xFF, 0xFF, 0xFF, 0xFF, 0, 0, 0, 0])
    #expect(throws: WireFraming.Malformed.self) { try WireFraming.decode(&tooLarge) }
    var headerPastEnd = Data([0, 0, 0, 4, 0, 0, 0, 9])
    #expect(throws: WireFraming.Malformed.self) { try WireFraming.decode(&headerPastEnd) }
  }

  @Test
  func `a hello carries its role`() {
    let hello = MCPWire.Message.hello(
      wire: MCPWire.version,
      role: .cli,
      bridgeVersion: "1.0",
      client: ClientIdentity(name: "lens-cli", version: "1.0"),
      pid: 42,
    )
    #expect(MCPWire.Message(frame: hello.frame) == hello)
  }
}
