import Foundation

enum LoadHelperCommand {
  static let scriptName = "load_helper.sh"

  static func text(sourceFile: String = #filePath, fileManager: FileManager = .default) -> String {
    var folder = URL(fileURLWithPath: sourceFile).deletingLastPathComponent()
    while folder.path != "/" {
      if fileManager.fileExists(atPath: folder.appendingPathComponent(scriptName).path) {
        return "cd \(quoted(folder.path)) && ./\(scriptName)"
      }
      folder.deleteLastPathComponent()
    }
    return "./\(scriptName)"
  }

  private static func quoted(_ path: String) -> String {
    "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
  }
}
