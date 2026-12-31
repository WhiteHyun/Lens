import Foundation
import LensMCPProtocol
import LensMCPServer
import Testing

struct ClientSetupTests {
  private let setup: MCPClientSetup = .init(bridgePath: "/Applications/Lens Beta.app/Contents/MacOS/lens-mcp")

  @Test
  func `cli commands single-quote the bridge path`() {
    #expect(setup
      .claudeCodeCommand == "claude mcp add --scope user lens -- '/Applications/Lens Beta.app/Contents/MacOS/lens-mcp'")
    #expect(setup.codexCommand == "codex mcp add lens -- '/Applications/Lens Beta.app/Contents/MacOS/lens-mcp'")
    #expect(
      MCPClientSetup(bridgePath: "/tmp/it's/lens-mcp").codexCommand == #"codex mcp add lens -- '/tmp/it'\''s/lens-mcp'"#
    )
  }

  @Test
  func `cursor deeplink carries the base64 server config`() throws {
    let url = try #require(setup.cursorInstallURL)
    let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))

    #expect(url.scheme == "cursor")
    #expect(components.host == "anysphere.cursor-deeplink")
    #expect(components.path == "/mcp/install")
    #expect(components.queryItems?.first { $0.name == "name" }?.value == "lens")
    let config = try #require(components.queryItems?.first { $0.name == "config" }?.value)
    let decoded = try JSONValue.decode(#require(Data(base64Encoded: config)))
    #expect(decoded == ["command": "/Applications/Lens Beta.app/Contents/MacOS/lens-mcp"])
  }

  @Test
  func `vs code link carries url-encoded server json`() throws {
    let url = try #require(setup.vsCodeInstallURL)
    let raw = url.absoluteString

    #expect(raw.hasPrefix("vscode:mcp/install?"))
    let json = try #require(raw.dropFirst("vscode:mcp/install?".count).removingPercentEncoding)
    #expect(try JSONValue.decode(json) == ["name": "lens", "command": "/Applications/Lens Beta.app/Contents/MacOS/lens-mcp"])
  }

  @Test
  func `claude desktop snippet is a mcpServers entry`() throws {
    #expect(try JSONValue.decode(setup.claudeDesktopConfig) == [
      "mcpServers": ["lens": ["command": "/Applications/Lens Beta.app/Contents/MacOS/lens-mcp"]]
    ])
  }
}
