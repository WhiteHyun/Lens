import Foundation
import NIOCore
import NIOHTTP1
import NIOPosix
import NIOSSL
import Testing
@testable import ProxyEngine

@MainActor
@Suite(.serialized)
struct ProxyRuleIntegrationTests {
  @Test(arguments: [false, true])
  func `rules apply over real HTTP and TLS`(tls: Bool) async throws {
    let fixture = try await RuleWireFixture(tls: tls)
    do {
      fixture.map.rules = [MapLocalRule(
        name: "Local",
        matchPattern: "*/local",
        responseSource: .inlineBody,
        responseBody: "local-result",
      )]
      let local = try await fixture.request(path: "/local")
      #expect(local.status == 0)
      #expect(local.text == "local-result")
      fixture.rewrite.rules = [RewriteRule(name: "Rewrite", matchPattern: "*/echo", actions: [
        RewriteAction(type: .replaceBody, phase: .request, bodyContent: "rewritten-request"),
        RewriteAction(type: .modifyBody, phase: .response, findPattern: "rewritten", replaceString: "verified"),
      ])]
      let rewritten = try await fixture.request(path: "/echo", body: "before")
      #expect(rewritten.status == 0)
      #expect(rewritten.text == "verified-request")
      fixture.breakpoint.isArmed = true
      fixture.breakpoint.rules = [BreakpointRule(
        name: "Pause",
        matchPattern: "*/breakpoint",
        interceptRequest: true,
        interceptResponse: true,
      )]
      let pending = Task { try await fixture.request(path: "/breakpoint", body: "before") }
      let request = try await fixture.waitForInterception(.request)
      var edited = request
      edited.body = Data("after-breakpoint".utf8)
      fixture.breakpoint.resume(interceptionId: request.id, modified: edited)
      let response = try await fixture.waitForInterception(.response)
      #expect(response.body == Data("after-breakpoint".utf8))
      var editedResponse = response
      editedResponse.body = Data("after-response-breakpoint".utf8)
      fixture.breakpoint.resume(interceptionId: response.id, modified: editedResponse)
      let result = try await pending.value
      #expect(result.status == 0)
      #expect(result.text == "after-response-breakpoint")
      #expect(fixture.traffic.transactions.count == 3)
      #expect(fixture.traffic.transactions.allSatisfy { !$0.appliedRules.isEmpty })
      try await fixture.close()
    } catch {
      try? await fixture.close()
      throw error
    }
  }

  @Test(arguments: [false, true])
  func `rules for some devices leave other devices' requests to the next rule`(tls: Bool) async throws {
    let fixture = try await RuleWireFixture(tls: tls)
    do {
      func mock(_ name: String) -> MapLocalRule {
        MapLocalRule(name: name, matchPattern: "*/echo", responseSource: .inlineBody, responseBody: name)
      }
      let forPhone = mock("phone")
      let forSimulator = mock("simulator")
      let forMac = mock("mac")
      fixture.map.rules = [forPhone, forSimulator, forMac]
      fixture.map.deviceTargets = RuleDeviceTargets([
        forPhone.id: [.device("192.0.2.12")],
        forSimulator.id: [.simulator("0E7A36D4")],
        forMac.id: [.simulator("0E7A36D4"), .thisMac],
      ])
      try await #expect(fixture.request(path: "/echo", body: "from-origin").text == "mac")

      fixture.map.deviceTargets.devices[forMac.id] = []
      try await #expect(fixture.request(path: "/echo", body: "from-origin").text == "from-origin")

      let rewrites = ["phone", "mac"].map { name in
        RewriteRule(name: name, matchPattern: "*/echo", actions: [
          RewriteAction(type: .modifyBody, phase: .request, findPattern: "from", replaceString: name),
          RewriteAction(type: .modifyBody, phase: .response, findPattern: "origin", replaceString: name),
        ])
      }
      fixture.rewrite.rules = rewrites
      fixture.rewrite.deviceTargets = RuleDeviceTargets([
        rewrites[0].id: [.device("192.0.2.12")],
        rewrites[1].id: [.thisMac],
      ])
      try await #expect(fixture.request(path: "/echo", body: "from-origin").text == "mac-mac")

      let pause = BreakpointRule(name: "phone", matchPattern: "*/echo", interceptRequest: true, interceptResponse: true)
      fixture.breakpoint.isArmed = true
      fixture.breakpoint.rules = [pause]
      fixture.breakpoint.deviceTargets = RuleDeviceTargets([pause.id: [.device("192.0.2.12")]])
      try await #expect(fixture.request(path: "/echo", body: "from-origin").text == "mac-mac")
      #expect(fixture.breakpoint.activeInterceptions.isEmpty)
      try await fixture.close()
    } catch {
      try? await fixture.close()
      throw error
    }
  }

  @Test(arguments: [false, true])
  func `Map Local rules with a match limit answer in order, then the server does`(tls: Bool) async throws {
    let fixture = try await RuleWireFixture(tls: tls)
    do {
      func mock(_ name: String, status: Int) -> MapLocalRule {
        MapLocalRule(
          name: name,
          matchPattern: "*/echo",
          matchMethod: "POST",
          responseSource: .inlineBody,
          responseBody: name,
          statusCode: status,
          matchLimit: 1,
        )
      }
      let first = mock("first-mock", status: 500)
      let second = mock("second-mock", status: 401)
      fixture.map.rules = [first, second]

      func status(_ output: String) -> Int? {
        output.split(whereSeparator: \.isNewline).last { $0.hasPrefix("HTTP/") }
          .flatMap { $0.split(separator: " ").dropFirst().first }
          .flatMap { Int($0) }
      }
      var answers = [String]()
      for _ in 0 ..< 3 {
        try await answers.append(fixture.request(path: "/echo", body: "from-origin", includeHeaders: true).text)
      }
      #expect(answers.map(status) == [500, 401, 200])
      #expect(answers[0].hasSuffix("first-mock"))
      #expect(answers[1].hasSuffix("second-mock"))
      #expect(answers[2].hasSuffix("from-origin"))
      #expect(fixture.map.matchesLeft(for: first) == 0)
      #expect(fixture.map.matchesLeft(for: second) == 0)

      let applied = fixture.traffic.transactions.map { $0.appliedRules.map(\.ruleID) }
      #expect(applied == [[first.id], [second.id], []])

      fixture.map.resetMatchCounts(for: [second.id])
      try await #expect(fixture.request(path: "/echo", body: "from-origin").text == "second-mock")
      try await #expect(fixture.request(path: "/echo", body: "from-origin").text == "from-origin")
      try await fixture.close()
    } catch {
      try? await fixture.close()
      throw error
    }
  }

  @Test(arguments: [false, true])
  func `a match limit holds when requests arrive together`(tls: Bool) async throws {
    let fixture = try await RuleWireFixture(tls: tls)
    do {
      let limited = MapLocalRule(
        name: "Limited",
        matchPattern: "*/echo",
        responseSource: .inlineBody,
        responseBody: "mock",
        matchLimit: 3,
      )
      fixture.map.rules = [limited]

      let requests = (0 ..< 8).map { _ in
        Task { try await fixture.request(path: "/echo", body: "from-origin").text }
      }
      var answers = [String]()
      for request in requests {
        try await answers.append(request.value)
      }

      #expect(answers.count(where: { $0 == "mock" }) == 3)
      #expect(answers.count(where: { $0 == "from-origin" }) == 5)
      #expect(fixture.map.matchCounts[limited.id] == MapLocalMatchCount(used: 3, limit: 3))
      try await fixture.close()
    } catch {
      try? await fixture.close()
      throw error
    }
  }

  @Test(arguments: [false, true])
  func `a replay uses up a match only when rules apply to it`(tls: Bool) async throws {
    let fixture = try await RuleWireFixture(tls: tls)
    do {
      let once = MapLocalRule(
        name: "Once",
        matchPattern: "*/echo",
        responseSource: .inlineBody,
        responseBody: "mock",
        matchLimit: 1,
      )
      fixture.map.rules = [once]
      let endpoint = try #require(fixture.proxy.boundEndpoint)
      let port = try #require(fixture.origin.localAddress?.port)
      let url = try #require(URL(string: "\(tls ? "https" : "http")://localhost:\(port)/echo"))
      func replay(appliesRules: Bool) async throws {
        try await ProxyRequestClient.send(
          url: url,
          method: "POST",
          headers: [],
          body: Data("from-origin".utf8),
          proxy: endpoint,
          certificateDER: fixture.proxy.certificateAuthority?.caCertificateDER,
          appliesRules: appliesRules,
        )
      }

      try await replay(appliesRules: false)
      let around = try await fixture.lastTransaction { $0.responseBody != nil }
      #expect(around?.responseBody == Data("from-origin".utf8))
      #expect(fixture.map.matchesLeft(for: once) == 1)

      try await replay(appliesRules: true)
      let answered = try await fixture.lastTransaction { $0.responseBody == Data("mock".utf8) }
      #expect(answered != nil)
      #expect(fixture.map.matchesLeft(for: once) == 0)
      try await fixture.close()
    } catch {
      try? await fixture.close()
      throw error
    }
  }

  @Test(arguments: [false, true])
  func `explicit replay transport cannot bypass loopback`(tls: Bool) async throws {
    let fixture = try await RuleWireFixture(tls: tls)
    do {
      fixture.map.rules = [MapLocalRule(
        name: "Replay local",
        matchPattern: "*/local",
        responseSource: .inlineBody,
        responseBody: "local-replay",
      )]
      let endpoint = try #require(fixture.proxy.boundEndpoint)
      let port = try #require(fixture.origin.localAddress?.port)
      let url = try #require(URL(string: "\(tls ? "https" : "http")://localhost:\(port)/local"))
      try await ProxyRequestClient.send(
        url: url,
        method: "GET",
        headers: [],
        body: nil,
        proxy: endpoint,
        certificateDER: fixture.proxy.certificateAuthority?.caCertificateDER,
      )
      for _ in 0 ..< 50 {
        await Task.yield()
      }
      #expect(fixture.traffic.transactions.count == 1)
      #expect(fixture.traffic.transactions.first?.responseBody == Data("local-replay".utf8))
      fixture.breakpoint.isArmed = true
      fixture.breakpoint.rules = [BreakpointRule(
        name: "Replay pause",
        matchPattern: "*/pause",
        interceptRequest: true,
        interceptResponse: true,
      )]
      let sending = Task {
        try await ProxyRequestClient.send(
          url: URL(string: "\(tls ? "https" : "http")://localhost:\(port)/pause")!,
          method: "POST",
          headers: [],
          body: Data("before".utf8),
          proxy: endpoint,
          certificateDER: fixture.proxy.certificateAuthority?.caCertificateDER,
        )
      }
      let requestHit = try await fixture.waitForInterception(.request)
      var edited = requestHit
      edited.body = Data("edited-replay".utf8)
      fixture.breakpoint.resume(interceptionId: requestHit.id, modified: edited)
      let responseHit = try await fixture.waitForInterception(.response)
      fixture.breakpoint.resumeOriginal(interceptionId: responseHit.id)
      try await sending.value
      try await fixture.close()
    } catch { try? await fixture.close(); throw error }
  }

  @Test(arguments: [false, true])
  func `replay without rules skips every rule gate but is still captured`(tls: Bool) async throws {
    let fixture = try await RuleWireFixture(tls: tls)
    do {
      fixture.map.rules = [MapLocalRule(
        name: "Local",
        matchPattern: "*/echo",
        responseSource: .inlineBody,
        responseBody: "local-result",
      )]
      fixture.rewrite.rules = [RewriteRule(name: "Rewrite", matchPattern: "*", actions: [
        RewriteAction(type: .replaceBody, phase: .request, bodyContent: "rewritten-request"),
        RewriteAction(type: .modifyBody, phase: .response, findPattern: "before", replaceString: "verified"),
      ])]
      fixture.breakpoint.isArmed = true
      fixture.breakpoint.rules = [BreakpointRule(
        name: "Pause",
        matchPattern: "*",
        interceptRequest: true,
        interceptResponse: true,
      )]
      let endpoint = try #require(fixture.proxy.boundEndpoint)
      let port = try #require(fixture.origin.localAddress?.port)
      try await ProxyRequestClient.send(
        url: #require(URL(string: "\(tls ? "https" : "http")://localhost:\(port)/echo")),
        method: "POST",
        headers: [("X-Kept", "1")],
        body: Data("before".utf8),
        proxy: endpoint,
        certificateDER: fixture.proxy.certificateAuthority?.caCertificateDER,
        appliesRules: false,
      )
      for _ in 0 ..< 50 {
        await Task.yield()
      }
      let transaction = try #require(fixture.traffic.transactions.first)
      #expect(fixture.traffic.transactions.count == 1)
      #expect(fixture.breakpoint.activeInterceptions.isEmpty)
      #expect(transaction.requestBody == Data("before".utf8))
      #expect(transaction.responseBody == Data("before".utf8))
      #expect(transaction.appliedRules.isEmpty)
      #expect(transaction.requestHeaders.contains { $0.0 == "X-Kept" })
      #expect(!transaction.requestHeaders
        .contains { $0.0.caseInsensitiveCompare(ProxyRequestClient.bypassRulesHeader) == .orderedSame })
      try await fixture.close()
    } catch { try? await fixture.close(); throw error }
  }

  @Test(arguments: [false, true])
  func `replay with a transaction id is captured under that id`(tls: Bool) async throws {
    let fixture = try await RuleWireFixture(tls: tls)
    do {
      let endpoint = try #require(fixture.proxy.boundEndpoint)
      let port = try #require(fixture.origin.localAddress?.port)
      let id = UUID()
      try await ProxyRequestClient.send(
        url: #require(URL(string: "\(tls ? "https" : "http")://localhost:\(port)/echo")),
        method: "POST",
        headers: [(ProxyRequestClient.transactionIDHeader, UUID().uuidString)],
        body: Data("before".utf8),
        proxy: endpoint,
        certificateDER: fixture.proxy.certificateAuthority?.caCertificateDER,
        transactionID: id,
      )
      for _ in 0 ..< 50 {
        await Task.yield()
      }
      let transaction = try #require(fixture.traffic.transactions.first)
      #expect(transaction.id == id)
      #expect(transaction.responseBody == Data("before".utf8))
      #expect(!transaction.requestHeaders
        .contains { $0.0.caseInsensitiveCompare(ProxyRequestClient.transactionIDHeader) == .orderedSame })
      try await fixture.close()
    } catch { try? await fixture.close(); throw error }
  }

  @Test(arguments: [false, true])
  func `a request Lens sends is captured while capture is paused`(tls: Bool) async throws {
    let fixture = try await RuleWireFixture(tls: tls)
    do {
      fixture.traffic.setPaused(true)
      let endpoint = try #require(fixture.proxy.boundEndpoint)
      let port = try #require(fixture.origin.localAddress?.port)
      let id = UUID()
      try await ProxyRequestClient.send(
        url: #require(URL(string: "\(tls ? "https" : "http")://localhost:\(port)/echo")),
        method: "POST",
        headers: [],
        body: Data("before".utf8),
        proxy: endpoint,
        certificateDER: fixture.proxy.certificateAuthority?.caCertificateDER,
        transactionID: id,
      )
      for _ in 0 ..< 50 {
        await Task.yield()
      }
      let transaction = try #require(fixture.traffic.transaction(byId: id))
      #expect(transaction.isSentByLens)
      #expect(transaction.responseBody == Data("before".utf8))
      try await fixture.close()
    } catch { try? await fixture.close(); throw error }
  }

  @Test(arguments: [false, true])
  func `a header with a line break is not sent`(tls: Bool) async throws {
    let fixture = try await RuleWireFixture(tls: tls)
    do {
      let endpoint = try #require(fixture.proxy.boundEndpoint)
      let port = try #require(fixture.origin.localAddress?.port)
      let scheme = tls ? "https" : "http"
      let echo = "\(scheme)://localhost:\(port)/echo"
      let requests: [(url: String, method: String, headers: [(String, String)], error: ProxyRequestClientError)] = [
        (echo, "POST", [("X-Note", "a\r\nX-Injected: 1")], .invalidHeader),
        (echo, "POST", [("X-Note", "a\nb")], .invalidHeader),
        (echo, "POST", [("X-Note\r\nX-Injected", "1")], .invalidHeader),
        ("\(scheme)://local%0D%0Ahost:\(port)/echo", "POST", [], .invalidHeader),
        (echo, "GET /other HTTP/1.1\r\nX-Injected: 1\r\n\r\nGET", [], .invalidMethod),
        (echo, "", [], .invalidMethod),
      ]
      for request in requests {
        let error = await #expect(throws: request.error) {
          try await ProxyRequestClient.send(
            url: #require(URL(string: request.url)),
            method: request.method,
            headers: request.headers,
            body: Data("body".utf8),
            proxy: endpoint,
            certificateDER: fixture.proxy.certificateAuthority?.caCertificateDER,
          )
        }
        #expect(error?.localizedDescription.contains("didn’t send the request") == true)
      }
      for _ in 0 ..< 50 {
        await Task.yield()
      }
      #expect(fixture.traffic.transactions.isEmpty)
      try await ProxyRequestClient.send(
        url: #require(URL(string: "\(scheme)://localhost:\(port)/echo")),
        method: "GET",
        headers: [("X-Note", "a\tb")],
        body: nil,
        proxy: endpoint,
        certificateDER: fixture.proxy.certificateAuthority?.caCertificateDER,
      )
      for _ in 0 ..< 50 {
        await Task.yield()
      }
      #expect(fixture.traffic.transactions.count == 1)
      try await fixture.close()
    } catch { try? await fixture.close(); throw error }
  }

  @Test(arguments: [false, true])
  func `a response Lens refuses is not reported as a refused request`(tls: Bool) async throws {
    let fixture = try await RuleWireFixture(tls: tls)
    do {
      fixture.map.rules = [MapLocalRule(
        name: "Bad header",
        matchPattern: "*/local",
        responseSource: .inlineBody,
        responseBody: "local",
        responseHeaders: [("X-Bad", "a\u{1}b")],
      )]
      let endpoint = try #require(fixture.proxy.boundEndpoint)
      let port = try #require(fixture.origin.localAddress?.port)
      let error = await #expect(throws: (any Error).self) {
        try await ProxyRequestClient.send(
          url: #require(URL(string: "\(tls ? "https" : "http")://localhost:\(port)/local")),
          method: "GET",
          headers: [],
          body: nil,
          proxy: endpoint,
          certificateDER: fixture.proxy.certificateAuthority?.caCertificateDER,
        )
      }
      #expect((error as? ProxyRequestClientError) != .invalidHeader)
      if !tls {
        #expect(error?.localizedDescription == "The connection closed before the whole response came.")
      }
      #expect(try await fixture.lastTransaction { $0.connectionState == .failed } != nil)
      try await fixture.close()
    } catch { try? await fixture.close(); throw error }
  }

  @Test(arguments: [false, true])
  func `a line break a rule or breakpoint leaves in a request never reaches the origin`(tls: Bool) async throws {
    let fixture = try await RuleWireFixture(tls: tls)
    do {
      let injection = " HTTP/1.1\r\nX-Injected: 1\r\nX-Pad:"
      func expectRefused(_ result: WireResult, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        #expect(result.status == 0, sourceLocation: sourceLocation)
        #expect(result.text.contains("so Lens didn’t send the request"), "\(result.text)", sourceLocation: sourceLocation)
        #expect(!result.text.contains("X-Injected"), sourceLocation: sourceLocation)
        let refused = try await fixture.lastTransaction { $0.connectionState == .failed }
        #expect(refused?.statusCode == 502, sourceLocation: sourceLocation)
        #expect(refused?.responseBody.map { String(decoding: $0, as: UTF8.self) } == result.text, sourceLocation: sourceLocation)
      }

      fixture.rewrite.rules = [RewriteRule(name: "Header", matchPattern: "*/headers", actions: [
        RewriteAction(type: .addHeader, phase: .request, headerName: "X-Note", headerValue: "1\r\nX-Injected: 1")
      ])]
      try await expectRefused(fixture.request(path: "/headers", body: "body"))

      fixture.rewrite.rules = [RewriteRule(name: "URL", matchPattern: "*/headers", actions: [
        RewriteAction(type: .modifyURL, phase: .request, findPattern: "/headers", replaceString: "/headers" + injection)
      ])]
      let rewrittenURL = try await fixture.request(path: "/headers")
      if tls {
        try await expectRefused(rewrittenURL)
      } else {
        #expect(rewrittenURL.text.contains("Host:"))
        #expect(!rewrittenURL.text.contains("X-Injected"))
      }
      fixture.rewrite.rules = []

      fixture.breakpoint.isArmed = true
      fixture.breakpoint.rules = [BreakpointRule(name: "Pause", matchPattern: "*/headers", interceptRequest: true)]
      let edits: [(name: String, refused: Bool, edit: @Sendable (inout BreakpointInterception) -> Void)] = [
        ("header", true, { $0.headers.append(("X-Note", "1\r\nX-Injected: 1")) }),
        ("method", true, { $0.method = "GET /headers" + injection }),
        ("url", tls, { $0.url += injection }),
      ]
      for edit in edits {
        let pending = Task { try await fixture.request(path: "/headers", body: "body") }
        let request = try await fixture.waitForInterception(.request)
        var edited = request
        edit.edit(&edited)
        fixture.breakpoint.resume(interceptionId: request.id, modified: edited)
        let result = try await pending.value
        if edit.refused {
          try await expectRefused(result)
        } else {
          #expect(result.text.contains("Host:"), "\(edit.name)")
          #expect(!result.text.contains("X-Injected"), "\(edit.name)")
        }
      }
      fixture.breakpoint.rules = []

      if !tls {
        let encoded = try await fixture.request(path: "/headers%20HTTP/1.1%0D%0AX-Injected:%201%0D%0AX-Pad:")
        #expect(encoded.text.contains("Host:"))
        #expect(!encoded.text.contains("X-Injected"))
      }
      let plain = try await fixture.request(path: "/headers")
      #expect(plain.text.contains("Host:"))
      try await fixture.close()
    } catch { try? await fixture.close(); throw error }
  }

  @Test(arguments: [false, true])
  func `a request dropped at a breakpoint ends as failed`(tls: Bool) async throws {
    let fixture = try await RuleWireFixture(tls: tls)
    do {
      fixture.breakpoint.isArmed = true
      fixture.breakpoint.rules = [BreakpointRule(name: "Pause", matchPattern: "*/headers", interceptRequest: true)]
      let pending = Task { try await fixture.request(path: "/headers") }
      let request = try await fixture.waitForInterception(.request)
      fixture.breakpoint.drop(interceptionId: request.id)
      _ = await pending.result
      let dropped = try await fixture.lastTransaction { $0.connectionState == .failed }
      #expect(dropped?.id == request.transactionId)
      #expect(dropped?.completionTime != nil)
      try await fixture.close()
    } catch { try? await fixture.close(); throw error }
  }

  @Test(arguments: [false, true])
  func `a resumed request reaches the server as it would have without the breakpoint`(tls: Bool) async throws {
    let fixture = try await RuleWireFixture(tls: tls)
    do {
      fixture.breakpoint.rules = [BreakpointRule(name: "Pause", matchPattern: "*/received*", interceptRequest: true)]

      func received(
        _ path: String,
        body: String? = nil,
        headers: [String] = [],
        edit: ((inout BreakpointInterception) -> Void)? = nil,
      ) async throws -> (plain: String, resumed: String) {
        fixture.breakpoint.isArmed = false
        let plain = try await fixture.request(path: path, body: body, headers: headers)
        #expect(plain.text.contains(" \(path)\n"), "\(plain.text)")
        fixture.breakpoint.isArmed = true
        let pending = Task { try await fixture.request(path: path, body: body, headers: headers) }
        let held = try await fixture.waitForInterception(.request)
        var modified = held
        edit?(&modified)
        fixture.breakpoint.resume(interceptionId: held.id, modified: modified)
        return try await (plain.text, pending.value.text)
      }

      for path in [
        "/received",
        "/received?q=1%2B1&flag",
        "/received?tag=a&tag=b&tag=",
        "/received?empty=&plus=a+b&space=a%20b",
        "/received?name=%ED%95%9C%EA%B8%80&lower=%2f&next=/a?b=c==",
        "/received/a%2Fb/c%20d?x=1",
      ] {
        let answer = try await received(path)
        #expect(answer.resumed == answer.plain)
      }

      let sized = try await received("/received", body: "hello", headers: ["X-Tag: 1", "x-tag: 2"])
      #expect(sized.resumed == sized.plain)
      #expect(sized.plain.contains("Content-Length: 5"))
      let chunked = try await received("/received", body: "hello", headers: ["Transfer-Encoding: chunked"])
      #expect(chunked.resumed == chunked.plain)
      #expect(chunked.plain.contains("chunked"))

      let edited = try await received("/received?q=1%2B1&flag&page=1") {
        $0.url = $0.url.replacingOccurrences(of: "page=1", with: "page=2")
      }
      #expect(edited.resumed == edited.plain.replacingOccurrences(of: "page=1", with: "page=2"))
      try await fixture.close()
    } catch { try? await fixture.close(); throw error }
  }

  @Test
  func `a request pipelined behind a refused one is not left waiting`() async throws {
    let fixture = try await RuleWireFixture(tls: false)
    do {
      fixture.rewrite.rules = [RewriteRule(name: "Header", matchPattern: "*/headers", actions: [
        RewriteAction(type: .addHeader, phase: .request, headerName: "X-Note", headerValue: "1\r\nX-Injected: 1")
      ])]
      let port = try #require(fixture.origin.localAddress?.port)
      let reply = try await fixture.exchange(
        "GET http://localhost:\(port)/headers HTTP/1.1\r\nHost: localhost:\(port)\r\n\r\n"
          + "GET http://localhost:\(port)/echo HTTP/1.1\r\nHost: localhost:\(port)\r\n\r\n"
      )
      #expect(reply.hasPrefix("HTTP/1.1 502 Bad Gateway"))
      #expect(reply.components(separatedBy: "HTTP/1.1 ").count == 2)
      #expect(try await fixture.lastTransaction { $0.connectionState == .failed } != nil)
      for _ in 0 ..< 20 {
        await Task.yield()
      }
      #expect(fixture.traffic.transactions.map(\.connectionState) == [.failed])
      try await fixture.close()
    } catch { try? await fixture.close(); throw error }
  }

  @Test(arguments: [false, true])
  func `a line break a rule or breakpoint leaves in a response never reaches the client`(tls: Bool) async throws {
    let fixture = try await RuleWireFixture(tls: tls)
    do {
      func expectRefused(_ result: WireResult, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        #expect(result.status != 0, sourceLocation: sourceLocation)
        #expect(result.elapsed < 10, sourceLocation: sourceLocation)
        for written in ["X-Note", "X-Injected", "map-local-body", "echo-body"] {
          #expect(!result.text.contains(written), "\(result.text)", sourceLocation: sourceLocation)
        }
        #expect(try await fixture.lastTransaction { $0.connectionState == .failed } != nil, sourceLocation: sourceLocation)
      }

      fixture.map.rules = [MapLocalRule(
        name: "Local",
        matchPattern: "*/local",
        responseSource: .inlineBody,
        responseBody: "map-local-body",
        responseHeaders: [("X-Note", "1\r\nX-Injected: 1")],
      )]
      try await expectRefused(fixture.request(path: "/local", includeHeaders: true))
      fixture.map.rules = []

      fixture.rewrite.rules = [RewriteRule(name: "Header", matchPattern: "*/echo", actions: [
        RewriteAction(type: .addHeader, phase: .response, headerName: "X-Note", headerValue: "1\r\nX-Injected: 1")
      ])]
      try await expectRefused(fixture.request(path: "/echo", body: "echo-body", includeHeaders: true))
      fixture.rewrite.rules = []

      fixture.breakpoint.isArmed = true
      fixture.breakpoint.rules = [BreakpointRule(
        name: "Pause",
        matchPattern: "*/echo",
        interceptRequest: false,
        interceptResponse: true,
      )]
      let edits: [@Sendable (inout BreakpointInterception) -> Void] = [
        { $0.headers.append(("X-Note", "1\r\nX-Injected: 1")) },
        { $0.statusCode = 599; $0.statusMessage = "Custom\r\nX-Injected: 1" },
      ]
      for edit in edits {
        let pending = Task { try await fixture.request(path: "/echo", body: "echo-body", includeHeaders: true) }
        let response = try await fixture.waitForInterception(.response)
        var edited = response
        edit(&edited)
        fixture.breakpoint.resume(interceptionId: response.id, modified: edited)
        try await expectRefused(pending.value)
      }
      fixture.breakpoint.rules = []

      let plain = try await fixture.request(path: "/echo", body: "echo-body", includeHeaders: true)
      #expect(plain.status == 0)
      #expect(plain.text.contains("HTTP/1.1 200"))
      #expect(plain.text.contains("echo-body"))
      try await fixture.close()
    } catch { try? await fixture.close(); throw error }
  }

  @Test
  func `one HTTP proxy connection can change origin ports`() async throws {
    let first = try await RuleWireFixture(tls: false)
    let second = try await RuleWireFixture(tls: false)
    do {
      let proxy = try #require(first.proxy.boundEndpoint)
      let firstPort = try #require(first.origin.localAddress?.port)
      let secondPort = try #require(second.origin.localAddress?.port)
      let result = try await runWireCurl([
        "--silent",
        "--show-error",
        "--noproxy",
        "",
        "--max-time",
        "10",
        "--proxy",
        "http://127.0.0.1:\(proxy.port)",
        "--write-out",
        "|%{num_connects}|",
        "http://localhost:\(firstPort)/authority",
        "http://localhost:\(secondPort)/authority",
      ])
      #expect(result.status == 0)
      #expect(result.text == "\(firstPort)|1|\(secondPort)|0|")
      #expect(first.traffic.transactions.count == 2)
      try await first.close(); try await second.close()
    } catch { try? await first.close(); try? await second.close(); throw error }
  }

  @Test(arguments: [false, true])
  func `host inspection is reevaluated for each request on a reused HTTP connection`(uninspectedFirst: Bool) async throws {
    let fixture = try await RuleWireFixture(tls: false, inspectedHosts: ["127.0.0.1"])
    do {
      let proxy = try #require(fixture.proxy.boundEndpoint)
      let originPort = try #require(fixture.origin.localAddress?.port)
      let hosts = uninspectedFirst ? ["localhost", "127.0.0.1"] : ["127.0.0.1", "localhost"]
      let result = try await runWireCurl([
        "--silent",
        "--show-error",
        "--noproxy",
        "",
        "--max-time",
        "10",
        "--proxy",
        "http://127.0.0.1:\(proxy.port)",
        "--write-out",
        "|%{num_connects}|",
        "http://\(hosts[0]):\(originPort)/authority",
        "http://\(hosts[1]):\(originPort)/authority",
      ])
      #expect(result.status == 0)
      #expect(result.text == "\(originPort)|1|\(originPort)|0|")
      #expect(fixture.traffic.transactions.count == 1)
      #expect(fixture.traffic.transactions.first?.url.host == "127.0.0.1")
      try await fixture.close()
    } catch { try? await fixture.close(); throw error }
  }

  @Test
  func `an unlisted HTTPS host is tunneled until it joins the inspected hosts`() async throws {
    let fixture = try await RuleWireFixture(tls: true, inspectedHosts: [])
    do {
      fixture.map.rules = [MapLocalRule(
        name: "Local",
        matchPattern: "*/echo",
        responseSource: .inlineBody,
        responseBody: "local-result",
      )]
      let tunneled = try await fixture.request(path: "/echo", body: "before")
      #expect(tunneled.status == 0)
      #expect(tunneled.text == "before")
      #expect(fixture.traffic.transactions.map(\.method) == ["CONNECT"])
      #expect(fixture.traffic.transactions.first?.clientID == .thisMac)

      fixture.proxy.updateInspectedHosts(["localhost"])
      #expect(fixture.proxy.configuration.inspectedHosts == ["localhost"])
      let inspected = try await fixture.request(path: "/echo", body: "before")
      #expect(inspected.status == 0)
      #expect(inspected.text == "local-result")
      #expect(fixture.traffic.transactions.map(\.method) == ["CONNECT", "POST"])
      #expect(fixture.traffic.clientRoster.clients == [TrafficClient(id: .thisMac, requestCount: 2)])
      try await fixture.close()
    } catch { try? await fixture.close(); throw error }
  }

  @Test
  func `an unlisted plain HTTP host is neither captured nor touched by rules`() async throws {
    let fixture = try await RuleWireFixture(tls: false, inspectedHosts: [])
    do {
      fixture.map.rules = [MapLocalRule(
        name: "Local",
        matchPattern: "*/echo",
        responseSource: .inlineBody,
        responseBody: "local-result",
      )]
      fixture.rewrite.rules = [RewriteRule(name: "Rewrite", matchPattern: "*/echo", actions: [
        RewriteAction(type: .modifyBody, phase: .response, findPattern: "before", replaceString: "rewritten")
      ])]
      let result = try await fixture.request(path: "/echo", body: "before")
      #expect(result.status == 0)
      #expect(result.text == "before")
      #expect(fixture.traffic.transactions.isEmpty)
      try await fixture.close()
    } catch { try? await fixture.close(); throw error }
  }

  @Test(arguments: [false, true])
  func `a request Lens sends is inspected whatever the inspected hosts are`(tls: Bool) async throws {
    let fixture = try await RuleWireFixture(tls: tls, inspectedHosts: [])
    do {
      let endpoint = try #require(fixture.proxy.boundEndpoint)
      let port = try #require(fixture.origin.localAddress?.port)
      try await ProxyRequestClient.send(
        url: #require(URL(string: "\(tls ? "https" : "http")://localhost:\(port)/echo")),
        method: "POST",
        headers: [],
        body: Data("before".utf8),
        proxy: endpoint,
        certificateDER: fixture.proxy.certificateAuthority?.caCertificateDER,
      )
      for _ in 0 ..< 50 {
        await Task.yield()
      }
      let transaction = try #require(fixture.traffic.transactions.first)
      #expect(fixture.traffic.transactions.count == 1)
      #expect(transaction.method == "POST")
      #expect(transaction.responseBody == Data("before".utf8))
      #expect(!transaction.requestHeaders
        .contains { $0.0.caseInsensitiveCompare(ProxyRequestClient.inspectHeader) == .orderedSame })
      try await fixture.close()
    } catch { try? await fixture.close(); throw error }
  }

  @Test(arguments: [false, true])
  func `capture limits do not truncate forwarded request or response bodies`(tls: Bool) async throws {
    let fixture = try await RuleWireFixture(tls: tls, captureLimit: 8)
    do {
      let body = "abcdefghijklmnopqrstuvwxyz"
      let result = try await fixture.request(path: "/echo", body: body)
      #expect(result.status == 0)
      #expect(result.text == body)
      let transaction = try #require(fixture.traffic.transactions.first)
      #expect(transaction.requestBody == Data(body.utf8.prefix(8)))
      #expect(transaction.responseBody == Data(body.utf8.prefix(8)))
      try await fixture.close()
    } catch { try? await fixture.close(); throw error }
  }

  @Test
  func `the capture limit counts for a response whose head a rule changed`() async throws {
    let fixture = try await RuleWireFixture(tls: false, captureLimit: 8)
    do {
      fixture.rewrite.rules = [RewriteRule(name: "Header", actions: [
        RewriteAction(type: .addHeader, phase: .response, headerName: "X-Lens", headerValue: "1")
      ])]
      let body = "abcdefghijklmnopqrstuvwxyz"
      let result = try await fixture.request(path: "/echo", body: body)
      #expect(result.text == body)
      for _ in 0 ..< 200 where fixture.traffic.transactions.first?.modifiedResponse == nil {
        try await Task.sleep(for: .milliseconds(10))
      }
      let modified = try #require(fixture.traffic.transactions.first?.modifiedResponse)
      #expect(modified.headers.contains { $0 == ("X-Lens", "1") })
      #expect(modified.body == Data(body.utf8.prefix(8)))
      try await fixture.close()
    } catch { try? await fixture.close(); throw error }
  }

  enum StreamRules: CaseIterable {
    case none
    case rewrite
    case breakpoint
    case both
    var rewritesBody: Bool {
      self == .rewrite || self == .both
    }

    var pauses: Bool {
      self == .breakpoint || self == .both
    }
  }

  @Test(arguments: [false, true], CompressedSSEFixture.encodings)
  func `compressed SSE rewrites and resumes before origin finishes`(tls: Bool, encoding: String) async throws {
    let fixture = try await RuleWireFixture(tls: tls, streamEncoding: encoding)
    do {
      fixture.rewrite.rules = [RewriteRule(name: "Compressed event", actions: [
        RewriteAction(type: .modifyBody, phase: .response, findPattern: "first 안녕", replaceString: "changed hello")
      ])]
      fixture.breakpoint.isArmed = true
      fixture.breakpoint.rules = [BreakpointRule(name: "Compressed pause", interceptRequest: false, interceptResponse: true)]
      let pending = Task { try await fixture.request(path: "/stream") }
      let hit = try await fixture.waitForInterception(.response)
      #expect(hit.body == nil)
      fixture.breakpoint.resumeOriginal(interceptionId: hit.id)
      let result = try await pending.value
      #expect(result.status == 0)
      #expect(result.text == "data: changed hello\r\n\r\ndata: second\n\n")
      #expect(result.firstByteDelay < 1.5)
      #expect(result.elapsed >= 2)
      let transaction = try #require(fixture.traffic.transactions.first)
      #expect(transaction.modifiedResponse?.headers.contains { $0.0.lowercased() == "content-encoding" } == false)
      try await fixture.close()
    } catch { try? await fixture.close(); throw error }
  }

  @Test(arguments: [false, true], StreamRules.allCases)
  func `event stream reaches client before origin finishes`(tls: Bool, rules: StreamRules) async throws {
    let bodyRewrite = rules.rewritesBody
    let fixture = try await RuleWireFixture(tls: tls)
    do {
      fixture.rewrite.rules = [RewriteRule(
        name: "Stream header",
        actions: [RewriteAction(type: .addHeader, phase: .response, headerName: "X-Lens", headerValue: "stream")],
      )]
      if bodyRewrite {
        fixture.rewrite.rules.append(RewriteRule(name: "Stream event", actions: [
          RewriteAction(type: .modifyBody, phase: .response, findPattern: "first", replaceString: "changed")
        ]))
      }
      fixture.breakpoint.isArmed = rules.pauses
      fixture.breakpoint.rules = [BreakpointRule(
        name: "Stream pause",
        matchPattern: "*/stream",
        interceptRequest: false,
        interceptResponse: true,
      )]
      let pending = Task { try await fixture.request(path: "/stream") }
      if rules.pauses {
        let hit = try await fixture.waitForInterception(.response)
        #expect(hit.body == nil)
        try await Task.sleep(for: .milliseconds(100))
        fixture.breakpoint.resumeOriginal(interceptionId: hit.id)
      }
      let result = try await pending.value
      #expect(result.status == 0)
      #expect(result.text.contains(bodyRewrite ? "data: changed" : "data: first"))
      #expect(result.text.contains("data: second"))
      #expect(result.firstByteDelay < 1.5)
      #expect(result.elapsed >= 2)
      try await fixture.close()
    } catch {
      try? await fixture.close()
      throw error
    }
  }
}

@MainActor
final class RuleWireFixture {
  let traffic: TrafficStore = .init()
  let breakpoint: BreakpointEngine = .init()
  let map: MapLocalEngine = .init()
  let rewrite: RewriteEngine = .init()
  let group: MultiThreadedEventLoopGroup = .init(numberOfThreads: 1)
  let directory: URL
  let origin: Channel
  let proxy: ProxyServer
  let tls: Bool

  init(
    tls: Bool,
    captureLimit: Int = 10_485_760,
    streamEncoding: String? = nil,
    inspectedHosts: [String] = ["localhost", "127.0.0.1"],
    trustsOrigin: Bool = true,
    clientAccess: ClientAccess = ClientAccess(),
    originHandler: @escaping @Sendable () -> (any ChannelHandler)? = { nil },
  ) async throws {
    self.tls = tls
    directory = FileManager.default.temporaryDirectory.appendingPathComponent("lens-wire-\(UUID())")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let ca = try CertificateAuthority(storageDirectory: directory)
    try Data(ca.caCertificatePEM.utf8).write(to: directory.appendingPathComponent("ca.pem"))
    let store = CertificateStore(certificateAuthority: ca)
    let (cert, key) = try await store.certificateForHost("localhost")
    let root = try await store.caCertificateNIOSSL()
    let originContext = try NIOSSLContext(configuration: .makeServerConfiguration(
      certificateChain: [.certificate(cert), .certificate(root)],
      privateKey: .privateKey(key),
    ))
    var trust = TLSConfiguration.makeClientConfiguration()
    if trustsOrigin {
      trust.trustRoots = .certificates([root])
    }
    let originTrust = try NIOSSLContext(configuration: trust)
    let stream = try streamEncoding.map { try CompressedSSEFixture(encoding: $0) }
    origin = try await ServerBootstrap(group: group).childChannelInitializer { channel in
      channel.eventLoop.makeCompletedFuture {
        if tls {
          try channel.pipeline.syncOperations.addHandler(NIOSSLServerHandler(context: originContext))
        }
        try channel.pipeline.syncOperations.addHandlers([
          HTTPResponseEncoder(),
          ByteToMessageHandler(HTTPRequestDecoder()),
          originHandler() ?? RuleOriginHandler(streamEncoding: streamEncoding, stream: stream),
        ])
      }
    }.bind(host: "127.0.0.1", port: 0).get()
    proxy = ProxyServer(
      configuration: ProxyConfiguration(
        port: 0,
        bindAddress: "127.0.0.1",
        maxBodyCaptureSize: captureLimit,
        inspectedHosts: inspectedHosts,
      ),
      trafficStore: traffic,
      breakpointEngine: breakpoint,
      mapLocalEngine: map,
      rewriteEngine: rewrite,
      certificateAuthority: ca,
      upstreamTLSContext: originTrust,
    )
    proxy.useClientAccess(clientAccess)
    try await proxy.start()
  }

  func request(
    path: String,
    body: String? = nil,
    headers: [String] = [],
    includeHeaders: Bool = false,
  ) async throws -> WireResult {
    let endpoint = try #require(proxy.boundEndpoint)
    let originPort = try #require(origin.localAddress?.port)
    var arguments = [
      "--silent",
      "--show-error",
      "--no-buffer",
      "--noproxy",
      "",
      "--max-time",
      "15",
      "--proxy",
      "http://127.0.0.1:\(endpoint.port)",
      "--cacert",
      directory.appendingPathComponent("ca.pem").path,
    ]
    if let body {
      arguments += ["--data-binary", body]
    }
    for header in headers {
      arguments += ["--header", header]
    }
    if includeHeaders {
      arguments.append("--include")
    }
    arguments.append("\(tls ? "https" : "http")://localhost:\(originPort)\(path)")
    return try await runWireCurl(arguments)
  }

  func answers(to paths: [String]) async throws -> [String] {
    let endpoint = try #require(proxy.boundEndpoint)
    let originPort = try #require(origin.localAddress?.port)
    let arguments = [
      "--silent",
      "--show-error",
      "--compressed",
      "--noproxy",
      "",
      "--max-time",
      "15",
      "--proxy",
      "http://127.0.0.1:\(endpoint.port)",
      "--cacert",
      directory.appendingPathComponent("ca.pem").path,
      "--write-out",
      "\n%{http_code} on %{num_connects} new\n",
    ]
    let addresses = paths.map { "\(tls ? "https" : "http")://localhost:\(originPort)\($0)" }
    return try await runWireCurl(arguments + addresses).text.split(separator: "\n").map(String.init)
  }

  func lastTransaction(where condition: (HttpTransaction) -> Bool) async throws -> HttpTransaction? {
    for _ in 0 ..< 200 {
      if let last = traffic.transactions.last, condition(last) {
        return last
      }
      try await Task.sleep(for: .milliseconds(10))
    }
    return nil
  }

  func waitForInterception(_ phase: BreakpointPhase) async throws -> BreakpointInterception {
    for _ in 0 ..< 500 {
      if let hit = breakpoint.activeInterceptions.first(where: { $0.phase == phase }) {
        return hit
      }
      try await Task.sleep(for: .milliseconds(10))
    }
    throw NSError(domain: "Missing \(phase) breakpoint", code: 1)
  }

  func exchange(_ request: String) async throws -> String {
    let endpoint = try #require(proxy.boundEndpoint)
    let replied = group.next().makePromise(of: String.self)
    let channel = try await ClientBootstrap(group: group)
      .channelInitializer { channel in
        channel.eventLoop.makeCompletedFuture {
          try channel.pipeline.syncOperations.addHandler(ReplyCollector(replied: replied))
        }
      }
      .connect(host: "127.0.0.1", port: endpoint.port).get()
    try await channel.writeAndFlush(ByteBuffer(string: request)).get()
    let timeout = channel.eventLoop.scheduleTask(in: .seconds(10)) {
      replied.fail(NSError(domain: "The connection stayed open", code: 1))
      channel.close(promise: nil)
    }
    let reply = try await replied.futureResult.get()
    timeout.cancel()
    return reply
  }

  func close() async throws {
    try await proxy.stop()
    try await origin.close().get()
    try await group.shutdownGracefully()
    try FileManager.default.removeItem(at: directory)
  }
}

private final class ReplyCollector: ChannelInboundHandler {
  typealias InboundIn = ByteBuffer
  private let replied: EventLoopPromise<String>
  private var reply = ""

  init(replied: EventLoopPromise<String>) {
    self.replied = replied
  }

  func channelRead(context _: ChannelHandlerContext, data: NIOAny) {
    reply += String(buffer: unwrapInboundIn(data))
  }

  func channelInactive(context: ChannelHandlerContext) {
    replied.succeed(reply)
    context.fireChannelInactive()
  }
}

struct WireResult: Sendable {
  let status: Int32
  let text: String
  let firstByteDelay: TimeInterval
  let elapsed: TimeInterval
}

func runWireCurl(_ arguments: [String]) async throws -> WireResult {
  try await withCheckedThrowingContinuation { continuation in
    DispatchQueue.global().async {
      let process = Process()
      let pipe = Pipe()
      process.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
      process.arguments = arguments
      process.standardOutput = pipe
      process.standardError = pipe
      let clock = ContinuousClock()
      let start = clock.now
      let seconds = { (start.duration(to: clock.now) / .seconds(1)) as Double }
      do {
        try process.run()
        var body = Data()
        var firstByteDelay = Double.infinity
        while true {
          let chunk = pipe.fileHandleForReading.availableData
          if chunk.isEmpty {
            break
          }
          if body.isEmpty {
            firstByteDelay = seconds()
          }
          body.append(chunk)
        }
        process.waitUntilExit()
        continuation.resume(returning: WireResult(
          status: process.terminationStatus,
          text: String(decoding: body, as: UTF8.self),
          firstByteDelay: firstByteDelay,
          elapsed: seconds(),
        ))
      } catch { continuation.resume(throwing: error) }
    }
  }
}

private final class RuleOriginHandler: ChannelInboundHandler {
  typealias InboundIn = HTTPServerRequestPart
  typealias OutboundOut = HTTPServerResponsePart
  private var request: HTTPRequestHead?
  private var body: ByteBuffer = .init()
  private let streamEncoding: String?
  private let stream: CompressedSSEFixture?

  init(streamEncoding: String? = nil, stream: CompressedSSEFixture? = nil) {
    self.streamEncoding = streamEncoding
    self.stream = stream
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    switch unwrapInboundIn(data) {
    case let .head(head): request = head; body.clear()
    case var .body(chunk): body.writeBuffer(&chunk)
    case .end:
      if request?.uri == "/stream" {
        var headers: HTTPHeaders = ["Content-Type": "text/event-stream", "Transfer-Encoding": "chunked"]
        if let streamEncoding {
          headers.add(name: "Content-Encoding", value: streamEncoding)
        }
        context.write(
          wrapOutboundOut(.head(.init(
            version: .http1_1,
            status: .ok,
            headers: headers,
          ))),
          promise: nil,
        )
        let first = stream?.first ?? Data("data: first\n\n".utf8)
        let last = stream?.last ?? Data("data: second\n\n".utf8)
        for byte in first {
          context.write(wrapOutboundOut(.body(.byteBuffer(ByteBuffer(bytes: [byte])))), promise: nil)
        }
        context.flush()
        let channel = context.channel
        channel.eventLoop.scheduleTask(in: .seconds(2)) {
          channel.write(HTTPServerResponsePart.body(.byteBuffer(ByteBuffer(bytes: last))), promise: nil)
          channel.writeAndFlush(HTTPServerResponsePart.end(nil), promise: nil)
        }
      } else {
        if request?.uri == "/authority" {
          body = ByteBuffer(string: "\(context.channel.localAddress?.port ?? 0)")
        }
        if let request, request.uri.hasPrefix("/received") {
          let headers = request.headers.map { "\($0.name): \($0.value)" }.joined(separator: "\n")
          body = ByteBuffer(string: "\(request.method.rawValue) \(request.uri)\n\(headers)\n\n\(String(buffer: body))")
        }
        if let request, request.uri.hasPrefix("/headers") {
          body = ByteBuffer(string: request.headers.map { "\($0.name): \($0.value)" }.joined(separator: "\n"))
        }
        context.write(
          wrapOutboundOut(.head(.init(version: .http1_1, status: .ok, headers: ["Content-Length": "\(body.readableBytes)"]))),
          promise: nil,
        )
        context.write(wrapOutboundOut(.body(.byteBuffer(body))), promise: nil)
        context.writeAndFlush(wrapOutboundOut(.end(nil)), promise: nil)
      }
    }
  }
}
