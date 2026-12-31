import Foundation
import LensMCPProtocol
import ProxyEngine

@MainActor
public struct MapLocalMatchCountStore {
  public var load: @MainActor () -> [UUID: MapLocalMatchCount]
  public var save: @MainActor ([UUID: MapLocalMatchCount]) -> Void

  public init(
    load: @escaping @MainActor () -> [UUID: MapLocalMatchCount],
    save: @escaping @MainActor ([UUID: MapLocalMatchCount]) -> Void,
  ) {
    self.load = load
    self.save = save
  }

  public static func defaults(
    _ defaults: UserDefaults,
    key: String = LensPreferences.mapLocalMatchCountsKey,
  ) -> MapLocalMatchCountStore {
    MapLocalMatchCountStore(
      load: {
        guard
          let data = defaults.data(forKey: key),
          let counts = try? JSONDecoder().decode([String: MapLocalMatchCount].self, from: data)
        else { return [:] }
        return counts.reduce(into: [:]) { result, entry in
          guard let id = UUID(uuidString: entry.key) else { return }
          result[id] = entry.value
        }
      },
      save: { counts in
        guard !counts.isEmpty else {
          defaults.removeObject(forKey: key)
          return
        }
        let byName = counts.reduce(into: [String: MapLocalMatchCount]()) { $0[$1.key.uuidString] = $1.value }
        defaults.set(try? JSONEncoder().encode(byName), forKey: key)
      },
    )
  }
}
