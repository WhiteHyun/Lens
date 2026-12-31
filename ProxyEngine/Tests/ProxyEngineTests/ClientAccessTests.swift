import Darwin
import Foundation
import NIOCore
import NIOEmbedded
import Synchronization
import Testing
@testable import ProxyEngine

struct ClientAccessTests {
  @Test
  func `this Mac is let in and another device waits for an answer`() throws {
    let access = ClientAccess(hardwareAddress: { _ in "02:00:00:00:00:01" })
    #expect(try access.admits(channel(from: "127.0.0.1", to: "127.0.0.1"), headers: []))
    #expect(try access.admits(channel(from: "192.0.2.1", to: "192.0.2.1"), headers: []))
    #expect(access.waiting.isEmpty)

    let phone = try channel(from: "192.0.2.12")
    #expect(!access.admits(phone, headers: [("User-Agent", "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X)")]))
    #expect(!access.admits(phone, headers: []))
    #expect(access.waiting == [ProxyDevice(address: "192.0.2.12", platform: .iPhone)])

    access.answer("192.0.2.12", allows: true)
    #expect(access.admits(phone, headers: []))
    #expect(access.waiting.isEmpty)
    #expect(access.allowedHardware == ["02:00:00:00:00:01"])
  }

  @Test
  func `a connection without an address is refused`() {
    let access = ClientAccess(hardwareAddress: { _ in nil })
    #expect(!access.admits(EmbeddedChannel(), headers: []))
    #expect(access.waiting.isEmpty)
  }

  @Test
  func `an allowed device keeps its access at another address, and nobody takes it over`() throws {
    let neighbors = Mutex(["192.0.2.12": "phone"])
    let access = ClientAccess(hardwareAddress: { address in neighbors.withLock { $0[address] } })
    _ = try access.admits(channel(from: "192.0.2.12"), headers: [])
    access.answer("192.0.2.12", allows: true)

    neighbors.withLock { $0 = ["192.0.2.12": "stranger", "192.0.2.40": "phone"] }
    #expect(try access.admits(channel(from: "192.0.2.40"), headers: []))
    #expect(try !access.admits(channel(from: "192.0.2.12"), headers: []))
    #expect(access.waiting.map(\.address) == ["192.0.2.12"])

    let next = ClientAccess(hardwareAddress: { address in neighbors.withLock { $0[address] } })
    next.restore(allowedHardware: access.allowedHardware)
    #expect(try next.admits(channel(from: "192.0.2.40"), headers: []))
  }

  @Test
  func `a device with no hardware address is allowed until the proxy stops`() throws {
    let access = ClientAccess(hardwareAddress: { _ in nil })
    let tablet = try channel(from: "198.51.100.7")
    _ = access.admits(tablet, headers: [])
    access.answer("198.51.100.7", allows: true)
    #expect(access.admits(tablet, headers: []))
    #expect(access.allowedHardware.isEmpty)
    #expect(access.allowedCount == 1)

    access.endRun()
    #expect(!access.admits(tablet, headers: []))
  }

  @Test
  func `a denied device isn't asked about again until the proxy stops`() throws {
    let access = ClientAccess(hardwareAddress: { $0 })
    let phone = try channel(from: "192.0.2.12")
    _ = access.admits(phone, headers: [])
    access.answer("192.0.2.12", allows: false)
    #expect(!access.admits(phone, headers: []))
    #expect(access.waiting.isEmpty)

    access.endRun()
    #expect(!access.admits(phone, headers: []))
    #expect(access.waiting.count == 1)
  }

  @Test
  func `the answer is about the device that asked`() throws {
    let neighbors = Mutex(["192.0.2.12": "phone"])
    let access = ClientAccess(hardwareAddress: { address in neighbors.withLock { $0[address] } })
    _ = try access.admits(channel(from: "192.0.2.12"), headers: [])
    neighbors.withLock { $0 = ["192.0.2.12": "stranger"] }
    access.answer("192.0.2.12", allows: true)
    #expect(access.allowedHardware == ["phone"])
    #expect(try !access.admits(channel(from: "192.0.2.12"), headers: []))

    access.endRun()
    access.answer("192.0.2.12", allows: true)
    #expect(access.allowedCount == 1)
  }

  @Test
  func `a device allowed elsewhere waits no more`() throws {
    let access = ClientAccess(hardwareAddress: { $0 })
    _ = try access.admits(channel(from: "192.0.2.12"), headers: [])
    _ = try access.admits(channel(from: "192.0.2.13"), headers: [])
    access.restore(allowedHardware: ["192.0.2.12"])
    #expect(access.waiting.map(\.address) == ["192.0.2.13"])
  }

  @Test
  func `Forget All asks every device again`() throws {
    let access = ClientAccess(allowedHardware: ["192.0.2.12"], hardwareAddress: { $0 })
    let phone = try channel(from: "192.0.2.12")
    #expect(access.admits(phone, headers: []))
    access.forgetAll()
    #expect(!access.admits(phone, headers: []))
    #expect(access.allowedCount == 0)
  }

  @Test
  func `a crowd of devices can't bury the Mac in prompts`() throws {
    let access = ClientAccess(hardwareAddress: { $0 })
    let changes = Mutex(0)
    access.observe { changes.withLock { $0 += 1 } }
    for host in 11 ... 50 {
      #expect(try !access.admits(channel(from: "192.0.2.\(host)"), headers: []))
    }
    #expect(access.waiting.count == ClientAccess.waitingLimit)
    #expect(changes.withLock { $0 } == ClientAccess.waitingLimit)
  }

  @Test
  func `the neighbor table names the device at an address`() {
    let table = entry("192.0.2.1", hardware: [0, 1, 2, 3, 4, 5])
      + entry("192.0.2.12", hardware: [0x02, 0xAB, 0, 0, 0x10, 0xFF], interface: "en0")
      + entry("192.0.2.13", hardware: [])
    func device(_ address: String) -> String? {
      NeighborTable.hardwareAddress(of: inet_addr(address), in: table)
    }
    #expect(device("192.0.2.12") == "02:ab:00:00:10:ff")
    #expect(device("192.0.2.13") == nil)
    #expect(device("192.0.2.14") == nil)
    #expect(NeighborTable.hardwareAddress(of: inet_addr("192.0.2.12"), in: Array(table.prefix(40))) == nil)
    #expect(NeighborTable.hardwareAddress(of: "fe80::1") == nil)
  }

  @Test
  func `a hardware address that several devices share names none of them`() {
    let extender: [UInt8] = [2, 0, 0, 0, 0, 9]
    let table = entry("192.0.2.12", hardware: extender)
      + entry("192.0.2.14", hardware: [2, 0, 0, 0, 0, 4])
      + entry("192.0.2.13", hardware: extender)
      + entry("192.0.2.14", hardware: [2, 0, 0, 0, 0, 4], interface: "en7")
    #expect(NeighborTable.hardwareAddress(of: inet_addr("192.0.2.12"), in: table) == nil)
    #expect(NeighborTable.hardwareAddress(of: inet_addr("192.0.2.13"), in: table) == nil)
    #expect(NeighborTable.hardwareAddress(of: inet_addr("192.0.2.14"), in: table) == "02:00:00:00:00:04")
  }

  @Test(arguments: [
    ("127.0.0.1", 5432, "127.0.0.1", false, false),
    ("::1", 5432, "::1", false, false),
    ("::ffff:127.0.0.1", 5432, "::ffff:127.0.0.1", false, false),
    ("127.0.0.1", 3000, "127.0.0.1", true, true),
    ("192.0.2.1", 3000, "192.0.2.1", false, true),
    ("192.0.2.1", 9090, "192.0.2.1", false, false),
    ("127.0.0.1", 9090, "127.0.0.1", true, false),
    ("203.0.113.5", 9090, "192.0.2.1", false, true),
    ("203.0.113.5", 443, "192.0.2.1", false, true),
  ])
  func `another device can't reach what only this Mac can`(
    upstream: String,
    port: Int,
    local: String,
    isRedirected: Bool,
    isPermitted: Bool,
  ) throws {
    let channel = EmbeddedChannel()
    channel.remoteAddress = try SocketAddress(ipAddress: upstream, port: port)
    channel.localAddress = try SocketAddress(ipAddress: local, port: 50000)
    #expect(UpstreamGuard(isOtherDevice: true, proxyAddress: "192.0.2.1", proxyPort: 9090)
      .permits(channel, isRedirected: isRedirected) == isPermitted)
    #expect(UpstreamGuard(isOtherDevice: false, proxyAddress: nil, proxyPort: 9090).permits(channel, isRedirected: false))
  }

  @Test
  func `the Mac's own name leads another device to its network address`() {
    let phone = UpstreamGuard(isOtherDevice: true, proxyAddress: "192.0.2.1", proxyPort: 9090)
    #expect(phone.address(of: "my-mac.local", isRedirected: false, macName: "My-Mac.local") == "192.0.2.1")
    #expect(phone.address(of: "My-Mac.local.", isRedirected: false, macName: "My-Mac.local") == "192.0.2.1")
    #expect(phone.address(of: "printer.local", isRedirected: false, macName: "My-Mac.local") == "printer.local")
    #expect(phone.address(of: "localhost", isRedirected: false, macName: "My-Mac.local") == "localhost")
    #expect(phone.address(of: "my-mac.local", isRedirected: true, macName: "My-Mac.local") == "my-mac.local")
    let mac = UpstreamGuard(isOtherDevice: false, proxyAddress: "192.0.2.1", proxyPort: 9090)
    #expect(mac.address(of: "my-mac.local", isRedirected: false, macName: "My-Mac.local") == "my-mac.local")
  }

  private func channel(from client: String, to proxy: String = "192.0.2.1") throws -> EmbeddedChannel {
    let channel = EmbeddedChannel()
    channel.remoteAddress = try SocketAddress(ipAddress: client, port: 50000)
    channel.localAddress = try SocketAddress(ipAddress: proxy, port: 9090)
    return channel
  }

  private func entry(_ address: String, hardware: [UInt8], interface: String = "") -> [UInt8] {
    var device = sockaddr_in()
    device.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    device.sin_family = sa_family_t(AF_INET)
    device.sin_addr.s_addr = inet_addr(address)
    let link = [20, UInt8(AF_LINK), 1, 0, 6, UInt8(interface.utf8.count), UInt8(hardware.count), 0]
      + Array(interface.utf8) + hardware
    let padded = link + [UInt8](repeating: 0, count: 20 - link.count)
    var header = rt_msghdr()
    header.rtm_msglen = UInt16(MemoryLayout<rt_msghdr>.size + MemoryLayout<sockaddr_in>.size + padded.count)
    return withUnsafeBytes(of: header) { Array($0) } + withUnsafeBytes(of: device) { Array($0) } + padded
  }
}

@MainActor
@Suite(.serialized)
struct ClientAccessWireTests {
  private static func otherDevice(allowed: Bool) -> ClientAccess {
    ClientAccess(
      allowedHardware: allowed ? ["phone"] : [],
      hardwareAddress: { _ in "phone" },
      isOnThisMac: { _, _ in false },
    )
  }

  @Test
  func `a device that isn't allowed gets the certificate and nothing else`() async throws {
    let access = Self.otherDevice(allowed: false)
    let fixture = try await RuleWireFixture(tls: false, clientAccess: access)
    do {
      let refused = try await fixture.exchange("GET http://example.invalid/ HTTP/1.1\r\nHost: example.invalid\r\n\r\n")
      #expect(refused.hasPrefix("HTTP/1.1 403 "))
      #expect(refused.contains("Open Lens on the Mac"))
      let tunnel = try await fixture.exchange("CONNECT example.invalid:443 HTTP/1.1\r\nHost: example.invalid\r\n\r\n")
      #expect(tunnel.hasPrefix("HTTP/1.1 403 "))
      #expect(access.waiting.map(\.address) == ["127.0.0.1"])
      #expect(fixture.traffic.transactions.isEmpty)

      let port = try #require(fixture.proxy.boundEndpoint?.port)
      let certificate = try await runWireCurl([
        "--silent",
        "--noproxy",
        "*",
        "--max-time",
        "5",
        "http://127.0.0.1:\(port)/ca.pem",
      ])
      #expect(certificate.text.contains("BEGIN CERTIFICATE"))

      access.answer("127.0.0.1", allows: false)
      let denied = try await fixture.exchange("GET http://example.invalid/ HTTP/1.1\r\nHost: example.invalid\r\n\r\n")
      #expect(denied.contains("stop and start the proxy"))
      access.endRun()
      _ = try await fixture.exchange("GET http://example.invalid/ HTTP/1.1\r\nHost: example.invalid\r\n\r\n")

      access.answer("127.0.0.1", allows: true)
      fixture.map.rules = [MapLocalRule(
        name: "Local",
        matchPattern: "*/local",
        responseSource: .inlineBody,
        responseBody: "allowed",
      )]
      try await #expect(fixture.request(path: "/local").text == "allowed")
      try await fixture.close()
    } catch {
      try? await fixture.close()
      throw error
    }
  }

  @Test(arguments: [false, true])
  func `an allowed device can't reach this Mac's own services`(tls: Bool) async throws {
    let fixture = try await RuleWireFixture(tls: tls, clientAccess: Self.otherDevice(allowed: true))
    do {
      let answer = try await fixture.request(path: "/echo", body: "secret")
      #expect(!answer.text.contains("secret"))
      let transaction = try await fixture.lastTransaction { $0.failureReason != nil }
      #expect(transaction?.failureReason == .localServiceProtected)
      try await fixture.close()
    } catch {
      try? await fixture.close()
      throw error
    }
  }

  @Test
  func `an allowed device can't tunnel to this Mac's own services`() async throws {
    let fixture = try await RuleWireFixture(tls: false, inspectedHosts: [], clientAccess: Self.otherDevice(allowed: true))
    do {
      let port = try #require(fixture.origin.localAddress?.port)
      let reply = try await fixture.exchange("CONNECT 127.0.0.1:\(port) HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n")
      #expect(!reply.contains("404") && reply.components(separatedBy: "HTTP/1.1").count == 2)
      let transaction = try await fixture.lastTransaction { $0.failureReason != nil }
      #expect(transaction?.failureReason == .localServiceProtected)
      try await fixture.close()
    } catch {
      try? await fixture.close()
      throw error
    }
  }

  @Test
  func `a rule may send a device's request to this Mac, which opens nothing else to it`() async throws {
    let fixture = try await RuleWireFixture(tls: false, clientAccess: Self.otherDevice(allowed: true))
    do {
      let port = try #require(fixture.origin.localAddress?.port)
      fixture.rewrite.rules = [RewriteRule(name: "To this Mac", matchPattern: "*remote.localhost*", actions: [
        RewriteAction(
          type: .modifyURL,
          phase: .request,
          findPattern: "remote.localhost",
          replaceString: "127.0.0.1:\(port)",
        )
      ])]
      fixture.proxy.updateInspectedHosts(["remote.localhost", "127.0.0.1"])
      let proxy = try #require(fixture.proxy.boundEndpoint?.port)
      let answers = try await runWireCurl([
        "--silent",
        "--noproxy",
        "",
        "--max-time",
        "5",
        "--proxy",
        "http://127.0.0.1:\(proxy)",
        "--write-out",
        "\n%{http_code}\n",
        "--data-binary",
        "hello",
        "http://remote.localhost/echo",
        "http://127.0.0.1:\(port)/echo",
      ])
      #expect(answers.text == "hello\n200\n\n000\n")
      try await fixture.close()
    } catch {
      try? await fixture.close()
      throw error
    }
  }

  @Test
  func `the verification page sends its requests once the device is allowed`() async throws {
    let access = Self.otherDevice(allowed: false)
    let fixture = try await RuleWireFixture(tls: false, clientAccess: access)
    do {
      let endpoint = try #require(fixture.proxy.boundEndpoint)
      let page = "GET /lens/verify/\(UUID().uuidString) HTTP/1.1\r\nHost: 127.0.0.1:\(endpoint.port)\r\n\r\n"
      let waiting = try await fixture.exchange(page)
      #expect(waiting.hasPrefix("HTTP/1.1 200 "))
      #expect(waiting.contains("http-equiv=\"refresh\""))
      #expect(!waiting.contains("fetch("))
      #expect(access.waiting.map(\.address) == ["127.0.0.1"])

      access.answer("127.0.0.1", allows: true)
      let allowed = try await fixture.exchange(page)
      #expect(allowed.contains("fetch("))
      #expect(!allowed.contains("http-equiv=\"refresh\""))

      access.forgetAll()
      _ = try await fixture.exchange(page)
      access.answer("127.0.0.1", allows: false)
      let denied = try await fixture.exchange(page)
      #expect(denied.contains("was denied"))
      #expect(!denied.contains("http-equiv=\"refresh\""))
      try await fixture.close()
    } catch {
      try? await fixture.close()
      throw error
    }
  }

  @Test
  func `a rule that keeps the host opens nothing`() async throws {
    let fixture = try await RuleWireFixture(tls: false, clientAccess: Self.otherDevice(allowed: true))
    do {
      let port = try #require(fixture.origin.localAddress?.port)
      fixture.rewrite.rules = [RewriteRule(name: "Another port", matchPattern: "*", actions: [
        RewriteAction(type: .modifyURL, phase: .request, findPattern: ":1/", replaceString: ":\(port)/")
      ])]
      let reply = try await fixture.exchange("GET http://127.0.0.1:1/echo HTTP/1.1\r\nHost: 127.0.0.1:1\r\n\r\n")
      #expect(reply.isEmpty)
      let transaction = try await fixture.lastTransaction { $0.failureReason != nil }
      #expect(transaction?.failureReason == .localServiceProtected)
      try await fixture.close()
    } catch {
      try? await fixture.close()
      throw error
    }
  }

  @Test(arguments: ["HTTP://127.0.0.1:%d/echo", "/echo"])
  func `no spelling of a request line passes for a rule's`(line: String) async throws {
    let fixture = try await RuleWireFixture(tls: false, clientAccess: Self.otherDevice(allowed: true))
    do {
      let port = try #require(fixture.origin.localAddress?.port)
      fixture.rewrite.rules = [RewriteRule(name: "To this Mac", matchPattern: "*remote.localhost/a*", actions: [
        RewriteAction(
          type: .modifyURL,
          phase: .request,
          findPattern: "remote.localhost",
          replaceString: "127.0.0.1:\(port)",
        )
      ])]
      fixture.proxy.updateInspectedHosts(["remote.localhost"])
      let second = line.replacingOccurrences(of: "%d", with: "\(port)")
      let reply = try await fixture.exchange(
        "GET http://remote.localhost/a HTTP/1.1\r\nHost: remote.localhost\r\n\r\n"
          + "GET \(second) HTTP/1.1\r\nHost: remote.localhost\r\nConnection: close\r\n\r\n"
      )
      #expect(reply.components(separatedBy: "HTTP/1.1 ").count == 2, "\(reply)")
      try await fixture.close()
    } catch {
      try? await fixture.close()
      throw error
    }
  }
}
