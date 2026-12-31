import Foundation
import LensMCPProtocol
import ProxyEngine

public struct MCPClientSetup: Equatable, Sendable {
  public static let serverName = "lens"

  public let bridgePath: String

  public init(bridgePath: String) {
    self.bridgePath = bridgePath
  }

  public var claudeCodeCommand: String {
    "claude mcp add --scope user \(Self.serverName) -- \(quotedPath)"
  }

  public var codexCommand: String {
    "codex mcp add \(Self.serverName) -- \(quotedPath)"
  }

  public var cursorInstallURL: URL? {
    var components = URLComponents()
    components.scheme = "cursor"
    components.host = "anysphere.cursor-deeplink"
    components.path = "/mcp/install"
    components.queryItems = [
      URLQueryItem(name: "name", value: Self.serverName),
      URLQueryItem(name: "config", value: Data(serverObject.encoded().utf8).base64EncodedString()),
    ]
    return components.url
  }

  public var vsCodeInstallURL: URL? {
    let json: JSONValue = ["name": .string(Self.serverName), "command": .string(bridgePath)]
    guard let encoded = json.encoded().addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
    return URL(string: "vscode:mcp/install?\(encoded)")
  }

  public var claudeDesktopConfig: String {
    JSONValue.object(["mcpServers": .object([Self.serverName: serverObject])]).encoded()
  }

  private var serverObject: JSONValue {
    ["command": .string(bridgePath)]
  }

  private var quotedPath: String {
    "'\(CurlCommandBuilder.shellEscape(bridgePath))'"
  }
}
