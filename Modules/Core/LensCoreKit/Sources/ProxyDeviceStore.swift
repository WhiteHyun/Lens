import Foundation
import LensMCPProtocol

@MainActor
public struct ProxyDeviceStore {
  public var load: @MainActor () -> Set<String>
  public var save: @MainActor (Set<String>) -> Void

  public init(
    load: @escaping @MainActor () -> Set<String>,
    save: @escaping @MainActor (Set<String>) -> Void,
  ) {
    self.load = load
    self.save = save
  }

  public static func defaults(
    _ defaults: UserDefaults,
    key: String = LensPreferences.proxyDevicesKey,
  ) -> ProxyDeviceStore {
    ProxyDeviceStore(
      load: {
        defaults.synchronize()
        return Set(defaults.stringArray(forKey: key) ?? [])
      },
      save: { devices in
        defaults.set(devices.sorted(), forKey: key)
        defaults.synchronize()
      },
    )
  }
}
