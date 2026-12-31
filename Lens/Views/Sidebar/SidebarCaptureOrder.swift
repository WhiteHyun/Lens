import ProxyEngine

struct SidebarCaptureOrder: Equatable {
  enum List: Hashable {
    case devices
    case simulators
    case apps(TrafficClientID)
    case hosts(TrafficClientID? = nil, app: TrafficClientApp.ID? = nil)
  }

  private var places: [List: [String: Int]] = [:]

  init() {
  }

  init(_ reading: SidebarCapture.Reading, holding held: SidebarCaptureOrder) {
    func place(_ ids: [String], in list: List) {
      let arranged = held.arranged(ids, in: list) { $0 }
      places[list] = Dictionary(zip(arranged, 0...)) { first, _ in first }
    }
    let roster = reading.roster
    let devices = roster.clients.map(\.id)
    let simulators = roster.simulators.map(\.id)
    place(reading.hosts.map(\.host), in: .hosts())
    place(devices.map(\.rawValue), in: .devices)
    place(simulators.map(\.rawValue), in: .simulators)
    for device in devices + simulators {
      let apps = roster.apps(of: device).map(\.app.id)
      place(roster.hosts(of: device).map(\.host), in: .hosts(device))
      place(apps, in: .apps(device))
      for app in apps {
        place(roster.hosts(of: device, app: app).map(\.host), in: .hosts(device, app: app))
      }
    }
  }

  func arranged<Entry>(_ entries: [Entry], in list: List, by id: (Entry) -> String) -> [Entry] {
    guard let places = places[list] else { return entries }
    return entries
      .map { (place: places[id($0)] ?? .max, entry: $0) }
      .sorted { $0.place < $1.place }
      .map(\.entry)
  }
}
