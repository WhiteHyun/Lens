import Foundation
import Testing
@testable import LensFoundation

struct UnauthorizedRefreshTests {
  private let backoffice = id(1)
  private let users = id(2)
  private let refresh = id(10)
  private let other = id(11)
  private let login = id(12)

  private static func id(_ number: UInt8) -> UUID {
    UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, number))
  }

  @Test
  func `only a 401 means the token ran out`() {
    #expect(UnauthorizedRefresh.isUnauthorized(CapturedResponse(statusCode: 401, headers: [], body: nil)))
    #expect(!UnauthorizedRefresh.isUnauthorized(CapturedResponse(statusCode: 403, headers: [], body: nil)))
    #expect(!UnauthorizedRefresh.isUnauthorized(CapturedResponse(statusCode: 200, headers: [], body: nil)))
    #expect(!UnauthorizedRefresh.isUnauthorized(CapturedResponse(statusCode: nil, headers: [], body: nil)))
    #expect(!UnauthorizedRefresh.isUnauthorized(nil))
  }

  @Test
  func `a request takes the refresh request of a collection above it`() {
    let target = UnauthorizedRefresh.target(
      forRequest: nil,
      path: [backoffice, users],
      settings: [backoffice: .init(requestID: refresh, loginID: login)],
    )
    #expect(target == .init(requestID: refresh, loginID: login, collectionID: backoffice))
  }

  @Test
  func `the nearest collection's refresh request replaces the one above`() {
    let target = UnauthorizedRefresh.target(
      forRequest: nil,
      path: [backoffice, users],
      settings: [backoffice: .init(requestID: refresh, loginID: login), users: .init(requestID: other)],
    )
    #expect(target == .init(requestID: other, collectionID: users))
  }

  @Test
  func `no collection above names one`() {
    let settings = [users: UnauthorizedRefresh.Setting(requestID: refresh)]
    #expect(UnauthorizedRefresh.target(forRequest: nil, path: [backoffice], settings: settings) == nil)
    #expect(UnauthorizedRefresh.target(forRequest: nil, path: [], settings: settings) == nil)
  }

  @Test
  func `a refresh or login request never refreshes, even under another one`() {
    let settings: [UUID: UnauthorizedRefresh.Setting] = [
      backoffice: .init(requestID: refresh),
      users: .init(requestID: other, loginID: login),
    ]
    #expect(UnauthorizedRefresh.target(forRequest: refresh, path: [backoffice, users], settings: settings) == nil)
    #expect(UnauthorizedRefresh.target(forRequest: other, path: [backoffice], settings: settings) == nil)
    #expect(UnauthorizedRefresh.target(forRequest: login, path: [backoffice], settings: settings) == nil)
  }

  private var refreshKey: RefreshGate.Key {
    RefreshGate.Key(requestID: refresh, environmentID: nil)
  }

  private var otherKey: RefreshGate.Key {
    RefreshGate.Key(requestID: other, environmentID: nil)
  }

  @Test
  func `the first 401 runs the refresh, and the next one after it runs another`() async {
    let gate = RefreshGate()
    let seen = await gate.generation(of: refreshKey)
    #expect(await gate.begin(refreshKey, seen: seen) == .run)
    await gate.end(refreshKey)
    let later = await gate.generation(of: refreshKey)
    #expect(later == seen + 1)
    #expect(await gate.begin(refreshKey, seen: later) == .run)
    await gate.end(refreshKey)
  }

  @Test
  func `a request sent before the last refresh finished doesn't refresh again`() async {
    let gate = RefreshGate()
    let seen = await gate.generation(of: refreshKey)
    #expect(await gate.begin(refreshKey, seen: seen) == .run)
    await gate.end(refreshKey)
    #expect(await gate.begin(refreshKey, seen: seen) == .finished)
  }

  @Test
  func `a 401 that finds a refresh running waits for it`() async {
    let gate = RefreshGate()
    let seen = await gate.generation(of: refreshKey)
    #expect(await gate.begin(refreshKey, seen: seen) == .run)
    let waiting = Task { await gate.begin(refreshKey, seen: seen) }
    while await gate.waitingCount(for: refreshKey) == 0 {
      await Task.yield()
    }
    await gate.end(refreshKey)
    #expect(await waiting.value == .finished)
    #expect(await gate.generation(of: refreshKey) == seen + 1)
  }

  @Test
  func `a cancelled refresh goes to the send that waited longest, and the others wait on`() async {
    let gate = RefreshGate()
    #expect(await gate.begin(refreshKey, seen: 0) == .run)
    let second = Task { await gate.begin(refreshKey, seen: 0) }
    while await gate.waitingCount(for: refreshKey) < 1 {
      await Task.yield()
    }
    let third = Task { await gate.begin(refreshKey, seen: 0) }
    while await gate.waitingCount(for: refreshKey) < 2 {
      await Task.yield()
    }

    await gate.handOver(refreshKey)
    #expect(await second.value == .run)
    #expect(await gate.waitingCount(for: refreshKey) == 1)
    #expect(await gate.generation(of: refreshKey) == 0)
    await gate.end(refreshKey)
    #expect(await third.value == .finished)
    #expect(await gate.generation(of: refreshKey) == 1)
  }

  @Test
  func `after a cancelled refresh nobody waited for, the next 401 runs its own`() async {
    let gate = RefreshGate()
    #expect(await gate.begin(refreshKey, seen: 0) == .run)
    await gate.handOver(refreshKey)
    #expect(await gate.begin(refreshKey, seen: 0) == .run)
    await gate.end(refreshKey)
  }

  @Test
  func `refresh requests don't wait for each other`() async {
    let gate = RefreshGate()
    #expect(await gate.begin(refreshKey, seen: 0) == .run)
    #expect(await gate.begin(otherKey, seen: 0) == .run)
    await gate.end(refreshKey)
    await gate.end(otherKey)
  }

  @Test
  func `a refresh in one environment says nothing about another's (E7)`() async {
    let gate = RefreshGate()
    let dev = RefreshGate.Key(requestID: refresh, environmentID: UUID())
    let prod = RefreshGate.Key(requestID: refresh, environmentID: UUID())
    #expect(await gate.begin(dev, seen: 0) == .run)
    #expect(await gate.begin(prod, seen: 0) == .run)
    await gate.end(dev)
    #expect(await gate.generation(of: dev) == 1)
    #expect(await gate.generation(of: prod) == 0)
    #expect(await gate.generation(of: refreshKey) == 0)
    await gate.end(prod)
    #expect(await gate.begin(dev, seen: 0) == .finished)
  }
}
