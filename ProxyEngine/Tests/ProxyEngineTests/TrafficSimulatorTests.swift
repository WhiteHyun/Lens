import Foundation
import Testing
@testable import ProxyEngine

@MainActor
struct TrafficSimulatorTests {
  private static let pro: TrafficSimulator = .init(
    udid: "0E7A36D4-B15C-4AC1-8532-8CF36827A3F4",
    name: "iPhone 17 Pro",
    model: "iPhone-17-Pro",
    system: "iOS 27.2",
  )
  private static let duo: TrafficSimulator = .init(
    udid: "52982D06-0DC2-411D-B73D-DCCC7543D0D2",
    name: "iPhone Duo",
    model: "iPhone-Duo",
    system: "iOS 27.2",
  )

  private static func shop(on simulator: TrafficSimulator?) -> TrafficClientApp {
    TrafficClientApp(name: "Shop", bundleIdentifier: "com.example.shop", path: "/Shop.app", simulator: simulator)
  }

  private func call(
    _ path: String = "/menus/42",
    host: String = "api.example.com",
    at offset: TimeInterval = 0,
    app: TrafficClientApp?,
  ) -> HttpTransaction {
    HttpTransaction(
      id: UUID(),
      sequenceNumber: 0,
      startTime: Date(timeIntervalSince1970: 1_764_000_000 + offset),
      method: "GET",
      url: URL(string: "https://\(host)\(path)")!,
      host: host,
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
      clientAddress: "127.0.0.1",
      clientApp: app,
    )
  }

  @Test(arguments: [
    "/Users/me/Library/Developer/CoreSimulator/Devices",
    "/Users/me/Library/Developer/Xcode/UserData/Previews/Simulator Devices",
    "/Users/me/Library/Developer/XCTestDevices",
  ])
  func `a simulator is the one its launchd was started for`(devices: String) {
    let folder = "\(devices)/0E7A36D4-B15C-4AC1-8532-8CF36827A3F4"
    #expect(
      TrafficSimulator.folder(
        inLaunchArguments: ["launchd_sim", "\(folder)/data/var/run/launchd_bootstrap.plist"]
      )?.path == folder
    )
  }

  @Test
  func `arguments that name no simulator are none`() {
    #expect(TrafficSimulator.folder(inLaunchArguments: []) == nil)
    #expect(TrafficSimulator.folder(inLaunchArguments: ["launchd_sim"]) == nil)
    #expect(TrafficSimulator.folder(inLaunchArguments: ["launchd_sim", "/data/run/launchd.plist"]) == nil)
    #expect(TrafficSimulator.folder(inLaunchArguments: ["launchd_sim", "/srv/my-device/data/launchd.plist"]) == nil)
  }

  @Test(arguments: [
    (
      "/Users/me/Library/Developer/CoreSimulator/Devices/0E7A36D4-B15C-4AC1-8532-8CF36827A3F4/data/Containers/Bundle"
        + "/Application/52982D06-0DC2-411D-B73D-DCCC7543D0D2/Shop.app",
      true,
    ),
    ("/Library/Runtimes/iOS 27.2.simruntime/Contents/Resources/RuntimeRoot/Applications/MobileSafari.app", true),
    ("/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app", false),
    ("/usr/bin/curl", false),
  ])
  func `a simulator's app is known by its place, without the simulator`(path: String, isSimulators: Bool) {
    #expect(TrafficClientApp(name: "App", path: path).missesSimulator == isSimulators)
    #expect(!TrafficClientApp(name: "App", path: path, simulator: Self.pro).missesSimulator)
  }

  @Test
  func `the usage counter hears whether the sender was made out`() {
    let store = TrafficStore()
    var heard = [TrafficUsage]()
    store.usageObserver = { heard.append($0) }
    let folder = "/Users/me/Library/Developer/CoreSimulator/Devices/\(Self.pro.udid)/data/Containers"
    let apps = [
      TrafficClientApp(name: "Shop", path: "\(folder)/Shop.app", simulator: Self.pro),
      TrafficClientApp(name: "Shop", path: "\(folder)/Shop.app"),
      TrafficClientApp(name: "curl", path: "/usr/bin/curl"),
      nil,
    ]
    for app in apps {
      store.capture(call(app: app))
    }
    #expect(heard == [
      .captured(from: .simulator(Self.pro.udid), foundSender: true),
      .captured(from: .thisMac, foundSender: false),
      .captured(from: .thisMac, foundSender: true),
      .captured(from: .thisMac, foundSender: false),
    ])
  }

  @Test
  func `a simulator is named by its own file`() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "0E7A36D4-B15C-4AC1-8532-8CF36827A3F4-\(UUID())")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    #expect(TrafficSimulator(folder: folder) == TrafficSimulator(udid: folder.lastPathComponent.uppercased(), name: "Simulator"))

    let plist: [String: Any] = [
      "UDID": Self.pro.udid,
      "name": "iPhone 17 Pro",
      "deviceType": "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro",
      "runtime": "com.apple.CoreSimulator.SimRuntime.iOS-27-2",
      "state": 3,
    ]
    try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
      .write(to: folder.appending(path: "device.plist"))
    #expect(TrafficSimulator(folder: folder) == Self.pro)
  }

  @Test(arguments: [
    ("com.apple.CoreSimulator.SimRuntime.iOS-27-2", "iOS 27.2"),
    ("com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4", "iOS 27.2"),
    ("com.apple.CoreSimulator.SimRuntime.watchOS-27-0", "watchOS 27.0"),
    ("com.apple.CoreSimulator.SimRuntime.xrOS-27-1", "visionOS 27.1"),
  ])
  func `a runtime reads as its system and version`(identifier: String, system: String) {
    #expect(TrafficSimulator.system(ofRuntime: identifier) == system)
  }

  @Test
  func `a copy made for parallel tests knows what it is a copy of`() {
    #expect(TrafficSimulator(udid: "A", name: "Clone 2 of iPhone 17 Pro").originalName == "iPhone 17 Pro")
    #expect(Self.pro.originalName == "iPhone 17 Pro")
  }

  @Test
  func `only a process's arguments are read, not its environment`() {
    let count = withUnsafeBytes(of: Int32(2)) { Array($0) }
    let strings = Array("/sbin/launchd_sim\0\0\0\0launchd_sim\0/a/data/b.plist\0TOKEN=secret\0".utf8)
    #expect(ClientProcessResolver.arguments(in: count + strings) == ["launchd_sim", "/a/data/b.plist"])
    #expect(ClientProcessResolver.arguments(in: []) == [])
    #expect(ClientProcessResolver.arguments(in: count + Array("/bin/a\0a\0".utf8)) == ["a"])
  }

  @Test
  func `a simulator is a device of its own and part of this Mac`() {
    let request = call(app: Self.shop(on: Self.pro))
    #expect(request.clientID == .simulator(Self.pro.udid))
    #expect(request.isSent(by: nil))
    #expect(request.isSent(by: .thisMac))
    #expect(request.isSent(by: .simulator(Self.pro.udid)))
    #expect(!request.isSent(by: .simulator(Self.duo.udid)))
    #expect(!request.isSent(by: .device("192.168.0.7")))

    #expect(request.isSent(by: .simulator(Self.pro.udid), app: "com.example.shop"))
    #expect(!request.isSent(by: .simulator(Self.duo.udid), app: "com.example.shop"))
    #expect(!request.isSent(by: .thisMac, app: "com.example.shop"))
    #expect(call(app: Self.shop(on: nil)).isSent(by: .thisMac, app: "com.example.shop"))

    #expect(TrafficClientID.simulator("A1").rawValue == "simulator:A1")
  }

  @Test
  func `the filter of a page keeps to its simulator`() {
    let pro = call(app: Self.shop(on: Self.pro))
    let duo = call(app: Self.shop(on: Self.duo))
    let mac = call(app: Self.shop(on: nil))
    func matching(_ client: TrafficClientID, app: TrafficClientApp.ID? = nil) -> [UUID] {
      let filter = TrafficFilter(clientFilter: client, clientAppFilter: app)
      return [pro, duo, mac].filter { filter.matches($0) }.map(\.id)
    }
    #expect(matching(.simulator(Self.pro.udid)) == [pro.id])
    #expect(matching(.thisMac) == [pro.id, duo.id, mac.id])
    #expect(matching(.thisMac, app: "com.example.shop") == [mac.id])
  }

  @Test
  func `simulators are counted under this Mac`() {
    let roster = TrafficClientRoster([
      call(app: Self.shop(on: Self.pro)),
      call(app: Self.shop(on: Self.pro)),
      call(host: "cdn.example.com", app: Self.shop(on: Self.duo)),
      call(host: "github.com", app: TrafficClientApp(name: "curl", path: "/usr/bin/curl")),
    ])
    #expect(roster.clients == [TrafficClient(id: .thisMac, requestCount: 4)])
    #expect(roster.simulators == [
      TrafficClient(id: .simulator(Self.pro.udid), simulator: Self.pro, requestCount: 2),
      TrafficClient(id: .simulator(Self.duo.udid), simulator: Self.duo, requestCount: 1),
    ])
    #expect(roster.client(.simulator(Self.duo.udid))?.name == "iPhone Duo")

    #expect(roster.apps(of: .thisMac).map(\.app.name) == ["curl"])
    #expect(roster.apps(of: .simulator(Self.pro.udid)).map(\.count) == [2])
    #expect(roster.hosts(of: .thisMac).map(\.host) == ["api.example.com", "cdn.example.com", "github.com"])
    #expect(roster.hosts(of: .simulator(Self.duo.udid)).map(\.host) == ["cdn.example.com"])
    #expect(roster.requestCount(of: .simulator(Self.pro.udid), app: "com.example.shop") == 2)
    #expect(roster.requestCount(of: .thisMac, host: "api.example.com") == 2)
  }

  @Test
  func `one app in two simulators is two senders`() {
    var roster = TrafficClientRoster([call(app: Self.shop(on: Self.pro))])
    #expect(roster.hasApps)
    #expect(!roster.hasOtherDevices)
    #expect(!roster.hasSeveralSenders)

    roster.add(call(host: "cdn.example.com", app: Self.shop(on: Self.duo)))
    #expect(roster.hasSeveralSenders)
    #expect(roster.hasSeveralSenders(of: .thisMac))
    #expect(!roster.hasSeveralDevices)
    #expect(!roster.hasSeveralSenders(of: .thisMac, host: "cdn.example.com"))
    #expect(!roster.hasSeveralSenders(of: .simulator(Self.pro.udid)))
  }

  @Test
  func `a simulator keeps its name once the capture is cleared`() {
    let request = call(app: Self.shop(on: Self.pro))
    #expect(TrafficClientRoster().label(for: request).name == "iPhone 17 Pro")
    #expect(TrafficClientRoster().label(for: request.clientID).name == "Simulator")
  }

  @Test
  func `the same call from two simulators repeats nothing`() {
    var detector = DuplicateCallDetector()
    let pro = call(app: Self.shop(on: Self.pro))
    let duo = call(at: 0.2, app: Self.shop(on: Self.duo))
    let again = call(at: 0.4, app: Self.shop(on: Self.pro))
    let calls = Dictionary(uniqueKeysWithValues: [pro, duo, again].map { ($0.id, $0) })
    #expect(detector.duplicate(of: pro) { calls[$0] } == nil)
    #expect(detector.duplicate(of: duo) { calls[$0] } == nil)
    #expect(detector.duplicate(of: again) { calls[$0] } == pro.id)
  }

  @Test
  func `two simulators each opening three items are no N plus one`() {
    var detector = NPlusOneDetector()
    for item in 0 ..< 3 {
      let offset = Double(item) * 0.1
      #expect(detector.mark(for: call("/menus/\(item)", at: offset, app: Self.shop(on: Self.pro))) == nil)
      #expect(detector.mark(for: call("/menus/\(item + 10)", at: offset + 0.05, app: Self.shop(on: Self.duo))) == nil)
    }
  }

  @Test
  func `a request keeps its simulator between Lens and its core`() throws {
    let app = Self.shop(on: Self.pro)
    #expect(try JSONDecoder().decode(TrafficClientApp.self, from: JSONEncoder().encode(app)) == app)
    let withoutOne = Data(#"{"name":"curl","path":"/usr/bin/curl"}"#.utf8)
    #expect(try JSONDecoder().decode(TrafficClientApp.self, from: withoutOne).simulator == nil)
  }
}
