import Foundation
import Observation
import ProxyEngine
import SwiftUI

@Observable
@MainActor
final class SidebarCapture {
  struct Host: Equatable {
    let host: String
    let count: Int
  }

  struct Reading: Equatable {
    var requestCount = 0
    var roster: TrafficClientRoster = .init()
    var hosts: [Host] = []
  }

  static let interval: Duration = .milliseconds(500)

  private(set) var reading: Reading = .init()
  private(set) var order: SidebarCaptureOrder = .init()

  @ObservationIgnored private var orderHolds = 0
  @ObservationIgnored private let clock: any Clock<Duration>
  @ObservationIgnored private let interval: Duration
  @ObservationIgnored private var read: (@MainActor () -> Reading)?
  @ObservationIgnored private var cooldown: Task<Void, Never>?
  @ObservationIgnored private var isStale = false

  init(clock: any Clock<Duration> = ContinuousClock(), interval: Duration = SidebarCapture.interval) {
    self.clock = clock
    self.interval = interval
  }

  var requestCount: Int {
    reading.requestCount
  }

  var roster: TrafficClientRoster {
    reading.roster
  }

  var devices: [TrafficClient] {
    order.arranged(reading.roster.clients, in: .devices, by: \.id.rawValue)
  }

  var simulators: [TrafficClient] {
    order.arranged(reading.roster.simulators, in: .simulators, by: \.id.rawValue)
  }

  func apps(of device: TrafficClientID) -> [(app: TrafficClientApp, count: Int)] {
    order.arranged(reading.roster.apps(of: device), in: .apps(device), by: \.app.id)
  }

  func hosts(of device: TrafficClientID, app: TrafficClientApp.ID? = nil) -> [(host: String, count: Int)] {
    order.arranged(reading.roster.hosts(of: device, app: app), in: .hosts(device, app: app), by: \.host)
  }

  var hosts: [Host] {
    order.arranged(reading.hosts, in: .hosts(), by: \.host)
  }

  func holdOrder() {
    orderHolds += 1
  }

  func releaseOrder() {
    orderHolds -= 1
    if orderHolds == 0 {
      arrange()
    }
  }

  func captureChanged(removedRequests: Bool = false, read: @escaping @MainActor () -> Reading) {
    self.read = read
    guard cooldown == nil || removedRequests else {
      isStale = true
      return
    }
    isStale = false
    take(read())
    guard cooldown == nil else { return }
    cooldown = Task { [weak self, clock, interval] in
      while true {
        try? await clock.sleep(for: interval)
        guard let self, !Task.isCancelled else { return }
        guard isStale, let read = self.read else {
          cooldown = nil
          return
        }
        isStale = false
        take(read())
      }
    }
  }

  func cancel() {
    cooldown?.cancel()
    cooldown = nil
    if isStale, let read {
      take(read())
    }
    isStale = false
    read = nil
  }

  private func take(_ new: Reading) {
    if reading != new {
      reading = new
      arrange()
    }
  }

  private func arrange() {
    let new = SidebarCaptureOrder(reading, holding: orderHolds > 0 ? order : .init())
    if order != new {
      order = new
    }
  }
}

extension SidebarCapture.Reading {
  init(_ store: TrafficStore) {
    requestCount = store.transactions.count
    roster = store.clientRoster
    hosts = store.hostsByActivity.map { SidebarCapture.Host(host: $0.host, count: $0.count) }
  }
}

struct SidebarCaptureFollower: View {
  let capture: SidebarCapture
  @Environment(TrafficStore.self) private var trafficStore

  var body: some View {
    Color.clear
      .onChange(of: trafficStore.listVersion, initial: true) { listVersionChanged() }
      .onDisappear { capture.cancel() }
  }

  private func listVersionChanged() {
    let removedRequests = trafficStore.transactions.count < capture.requestCount
    capture.captureChanged(removedRequests: removedRequests) { [trafficStore] in
      SidebarCapture.Reading(trafficStore)
    }
  }
}
