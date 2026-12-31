import Foundation

public struct CommandLineToolLink: Sendable {
  public enum State: Equatable, Sendable {
    case notInstalled
    case installed
    case other(String)
  }

  public static let defaultLinkPath = "/usr/local/bin/lens"

  public let linkPath: String
  public let target: String

  public init(linkPath: String = Self.defaultLinkPath, target: String) {
    self.linkPath = linkPath
    self.target = target
  }

  public func state() -> State {
    let files = FileManager.default
    if let destination = try? files.destinationOfSymbolicLink(atPath: linkPath) {
      return destination == target ? .installed : .other(destination)
    }
    return files.fileExists(atPath: linkPath) ? .other(linkPath) : .notInstalled
  }

  public var installScript: String {
    let folder = (linkPath as NSString).deletingLastPathComponent
    let command = "mkdir -p \(Self.shellQuoted(folder)) && ln -sfn \(Self.shellQuoted(target)) \(Self.shellQuoted(linkPath))"
    return "do shell script \(Self.appleScriptString(command)) with administrator privileges"
  }

  private static func shellQuoted(_ text: String) -> String {
    "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
  }

  private static func appleScriptString(_ text: String) -> String {
    "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
  }
}
