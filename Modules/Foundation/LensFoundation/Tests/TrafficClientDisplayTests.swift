import Foundation
import ProxyEngine
import Testing
@testable import LensFoundation

struct TrafficClientDisplayTests {
  private let english: Locale = .init(identifier: "en")

  @Test
  func `a device is named for its platform, with its address when asked`() {
    let phone = TrafficClient(id: .device("192.168.0.12"), platform: .iPhone, requestCount: 3)
    #expect(phone.localizedName(locale: english) == "iPhone")
    #expect(phone.localizedDescription(locale: english) == "iPhone · 192.168.0.12")
    #expect(phone.symbolName == "iphone")

    let unnamed = TrafficClient(id: .device("192.168.0.40"))
    #expect(unnamed.localizedName(locale: english) == "Device")
    #expect(unnamed.symbolName == "network")

    let mac = TrafficClient(id: .thisMac, requestCount: 10)
    #expect(mac.localizedName(locale: english) == "This Mac")
    #expect(mac.localizedDescription(locale: english) == "This Mac")
    #expect(TrafficClient(id: .lens).localizedName(locale: english) == "Lens")
    #expect(TrafficClient(id: .unknown).localizedName(locale: english) == "Unknown")
  }

  private func simulator(_ udid: String, _ name: String, model: String? = nil, system: String = "iOS 27.2") -> TrafficClient {
    TrafficClient(
      id: .simulator(udid),
      simulator: TrafficSimulator(udid: udid, name: name, model: model, system: system),
      requestCount: 1,
    )
  }

  @Test
  func `a simulator goes by its own name and what it runs`() {
    let pro = simulator("0E7A36D4", "iPhone 17 Pro", model: "iPhone-17-Pro")
    #expect(pro.localizedName(locale: english) == "iPhone 17 Pro")
    #expect(pro.localizedDescription(locale: english) == "iPhone 17 Pro · iOS 27.2")
    #expect(pro.symbolName == "iphone")
    #expect(simulator("A", "My Pad", model: "iPad-Pro-13-inch-M5").symbolName == "ipad")
    #expect(simulator("A", "Watch", model: "Apple-Watch-Ultra-3-49mm").symbolName == "applewatch")
    #expect(TrafficClient(id: .simulator("A")).localizedName(locale: english) == "Simulator")
  }

  @Test
  func `two of a name in one list say what tells them apart`() {
    #expect(
      TrafficClient.titles(
        of: [
          simulator("0E7A36D4", "iPhone 17 Pro"),
          simulator("52982D06", "iPhone 17 Pro", system: "iOS 26.4"),
          simulator("9F00AA11", "iPhone Duo"),
        ],
        locale: english,
      ) == ["iPhone 17 Pro · iOS 27.2", "iPhone 17 Pro · iOS 26.4", "iPhone Duo"]
    )
    #expect(
      TrafficClient.titles(of: [simulator("0E7A36D4", "iPhone 17"), simulator("52982D06", "iPhone 17")], locale: english)
        == ["iPhone 17 · iOS 27.2 · 0E7A", "iPhone 17 · iOS 27.2 · 5298"]
    )
    let phones = ["192.168.0.12", "192.168.0.31"].map { TrafficClient(id: .device($0), platform: .iPhone) }
    #expect(TrafficClient.titles(of: phones, locale: english) == ["iPhone · 192.168.0.12", "iPhone · 192.168.0.31"])
  }
}
