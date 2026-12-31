import Foundation
import ProxyEngine
import TrafficFeature

@Observable
@MainActor
final class SessionReading {
  var sort: TrafficSort = .newestFirst
  var filter: TrafficFilter = .init()
  var hasSeveralSelected = false
  @ObservationIgnored var topRowID: UUID?
}
