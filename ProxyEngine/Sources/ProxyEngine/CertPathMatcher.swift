import Foundation

public enum CertPathMatcher {
  public static let certPaths: Set<String> = ["/cert", "/ca.pem", "/ca.crt"]

  public static func extractCertPath(from uri: String, proxyPort: Int) -> String? {
    let pathOnly = uri.split(separator: "?").first.map(String.init) ?? uri
    if certPaths.contains(pathOnly) {
      return pathOnly
    }

    if
      let url = URL(string: uri),
      let urlPath = url.path.isEmpty ? nil : url.path,
      certPaths.contains(urlPath),
      let urlPort = url.port, urlPort == proxyPort {
      return urlPath
    }

    return nil
  }
}
