import Foundation
@preconcurrency import NIOHTTP1

@Observable
@MainActor
public final class RewriteEngine {
  public var rules: [RewriteRule] = []
  public var inactiveRuleIDs: Set<UUID> = []
  public var deviceTargets: RuleDeviceTargets = .init()

  public init() {
  }

  public func matchingRules(
    fullURL: String,
    method: String,
    sentBy sender: TrafficClientID = .unknown,
  ) -> [RewriteRule] {
    rules.filter { rule in
      guard
        rule.isEnabled, !inactiveRuleIDs.contains(rule.id), deviceTargets.applies(rule.id, to: sender)
      else { return false }

      if let pattern = rule.matchPattern, !pattern.isEmpty {
        if !PatternMatcher.matches(fullURL: fullURL, pattern: pattern, mode: rule.matchMode) {
          return false
        }
      }

      if let ruleMethod = rule.matchMethod, !ruleMethod.isEmpty {
        if method.uppercased() != ruleMethod.uppercased() {
          return false
        }
      }

      return true
    }
  }

  public nonisolated func applyRequestActions(
    _ actions: [RewriteAction],
    head: HTTPRequestHead,
    body: Data?,
    origin: String? = nil,
  ) -> (HTTPRequestHead, Data?) {
    let requestActions = actions.filter { $0.phase == .request }
    guard !requestActions.isEmpty else { return (head, body) }

    var head = head
    var body = RewrittenBody(body, headers: head.headers)

    for action in requestActions {
      applyCommonAction(action, headers: &head.headers, body: &body)

      if action.type == .modifyURL {
        guard !action.findPattern.isEmpty else { continue }
        head = Self.modifyingURL(of: head, origin: origin) { url in
          applyFindReplace(in: url, find: action.findPattern, replace: action.replaceString, useRegex: action.useRegex)
        }
      }
    }

    body.finish(headers: &head.headers)
    return (head, body.data)
  }

  public nonisolated func applyResponseActions(
    _ actions: [RewriteAction],
    head: HTTPResponseHead,
    body: Data?,
  ) -> (HTTPResponseHead, Data?) {
    let responseActions = actions.filter { $0.phase == .response }
    guard !responseActions.isEmpty else { return (head, body) }

    var head = head
    var body = RewrittenBody(body, headers: head.headers)

    for action in responseActions {
      applyCommonAction(action, headers: &head.headers, body: &body)

      if action.type == .setStatusCode {
        let code = Int(action.statusCode)
        guard (100 ... 599).contains(code) else { continue }
        head.status = HTTPResponseStatus(statusCode: code)
      }
    }

    body.finish(headers: &head.headers)
    return (head, body.data)
  }

  nonisolated static func modifyingURL(
    of head: HTTPRequestHead,
    origin: String?,
    transform: (String) -> String,
  ) -> HTTPRequestHead {
    var head = head
    let isAbsolute = URL(string: head.uri)?.host != nil
    let requestLine = transform(head.uri)
    if isAbsolute {
      return following(head, to: requestLine, from: head.uri)
    }
    guard requestLine == head.uri, let origin else {
      head.uri = requestLine
      return head
    }
    let original = origin + head.uri
    let changed = transform(original)
    guard changed != original else { return head }
    if authority(of: changed) == authority(of: original), changed.hasPrefix(origin) {
      let rest = String(changed.dropFirst(origin.count))
      head.uri = rest.isEmpty ? "/" : rest
      return head
    }
    return following(head, to: changed, from: original)
  }

  private nonisolated static func following(
    _ head: HTTPRequestHead,
    to url: String,
    from previousURL: String,
  ) -> HTTPRequestHead {
    var head = head
    let previous = authority(of: previousURL)
    head.uri = url
    guard let next = authority(of: url), next != previous else { return head }
    let host = head.headers.first(name: "Host")?.lowercased()
    if host == nil || host == previous?.host {
      head.headers.replaceOrAdd(name: "Host", value: next.host)
    }
    return head
  }

  private struct Authority: Equatable {
    var scheme: String
    var host: String
  }

  private nonisolated static func authority(of url: String) -> Authority? {
    guard
      let components = URLComponents(string: url),
      let scheme = components.scheme?.lowercased(),
      let host = components.host?.lowercased(),
      !host.isEmpty
    else { return nil }
    let defaultPort = scheme == "https" ? 443 : 80
    let port = components.port ?? defaultPort
    let name = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
    return Authority(scheme: scheme, host: port == defaultPort ? name : "\(name):\(port)")
  }

  private nonisolated func applyCommonAction(
    _ action: RewriteAction,
    headers: inout HTTPHeaders,
    body: inout RewrittenBody,
  ) {
    switch action.type {
    case .addHeader:
      guard !action.headerName.isEmpty else { return }
      headers.add(name: action.headerName, value: action.headerValue)

    case .removeHeader:
      guard !action.headerName.isEmpty else { return }
      headers.remove(name: action.headerName)

    case .modifyHeader:
      guard !action.headerName.isEmpty else { return }
      headers.remove(name: action.headerName)
      headers.add(name: action.headerName, value: action.headerValue)

    case .replaceBody:
      body.replace(with: action.bodyContent, headers: &headers)

    case .modifyBody:
      guard !action.findPattern.isEmpty else { return }
      body.modify(headers: &headers) {
        applyFindReplace(in: $0, find: action.findPattern, replace: action.replaceString, useRegex: action.useRegex)
      }

    case .modifyURL, .setStatusCode:
      break
    }
  }

  private nonisolated func applyFindReplace(
    in string: String,
    find: String,
    replace: String,
    useRegex: Bool,
  ) -> String {
    if useRegex {
      guard let regex = try? NSRegularExpression(pattern: find, options: .caseInsensitive) else {
        return string
      }
      let range = NSRange(string.startIndex ..< string.endIndex, in: string)
      return regex.stringByReplacingMatches(in: string, range: range, withTemplate: replace)
    } else {
      return string.replacingOccurrences(of: find, with: replace)
    }
  }
}
