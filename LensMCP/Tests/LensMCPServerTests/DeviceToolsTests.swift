import Foundation
import LensMCPProtocol
import LensMCPServer
import ProxyEngine
import Testing

struct DeviceToolsTests {
  private let pro: TrafficSimulator = .init(
    udid: "5E6B7D2A-0C7E-4C39-9B3E-0A5D3C1F2B4A",
    name: "iPhone 17 Pro",
    system: "iOS 27.2",
  )
  private let duo: TrafficSimulator = .init(
    udid: "0B1C2D3E-4F50-4A6B-8C7D-9E0F1A2B3C4D",
    name: "iPhone Duo",
    system: "iOS 27.2",
  )
  private let oldPro: TrafficSimulator = .init(
    udid: "A1B2C3D4-E5F6-4789-8ABC-DEF012345678",
    name: "iPhone 17 Pro",
    system: "iOS 26.5",
  )

  private func toolbox(
    _ control: FakeControl = FakeControl(),
    transactions: [TransactionSnapshot] = [],
    booted: [TrafficSimulator]? = nil,
    shutdown: [TrafficSimulator] = [],
  ) -> MCPToolbox {
    let simulators = InstalledSimulators(booted: booted ?? [pro, duo], shutdown: shutdown)
    return MCPToolbox(
      snapshots: FixedSnapshots(transactions: transactions),
      control: control,
      simulators: { simulators },
    )
  }

  private func sent(_ seq: Int, by simulator: TrafficSimulator) -> TransactionSnapshot {
    var transaction = TransactionSnapshot.fixture(seq: seq)
    transaction.clientApp = TrafficClientApp(
      name: "Shop",
      bundleIdentifier: "com.example.shop",
      path: "/Shop.app",
      simulator: simulator,
    )
    return transaction
  }

  private func sent(_ seq: Int, from address: String) -> TransactionSnapshot {
    var transaction = TransactionSnapshot.fixture(seq: seq)
    transaction.clientAddress = address
    return transaction
  }

  private func mock(_ name: String, devices: JSONValue) -> JSONValue {
    ["kind": "map_local", "name": .string(name), "pattern": "*/items", "body": "{}", "devices": devices]
  }

  @Test
  func `create_rule limits a rule to the devices it names`() async throws {
    let control = FakeControl()
    let tools = toolbox(control)
    let names: JSONValue = ["iphone 17 pro", "iPhone Duo · iOS 27.2", "192.168.0.12", .string("simulator:\(pro.udid)")]

    let output = try await tools.call("create_rule", arguments: mock("Empty cart", devices: names)).json()

    let rule = try #require(await control.inventory.mapLocal.first)
    #expect(await control.inventory.deviceLimits[rule.id]?.devices == [
      RuleDevice(simulator: pro),
      RuleDevice(simulator: duo),
      RuleDevice(address: "192.168.0.12"),
    ])
    #expect(output["rule"]?["devices"] == [
      ["device": .string("simulator:\(pro.udid)"), "name": "iPhone 17 Pro · iOS 27.2"],
      ["device": .string("simulator:\(duo.udid)"), "name": "iPhone Duo · iOS 27.2"],
      ["device": "192.168.0.12", "name": "Device"],
    ])
    #expect(output["rule"]?["applies"] == true)
    #expect(output["note"] == nil)
  }

  @Test
  func `a rule is for every device when none is named`() async throws {
    let control = FakeControl()

    let output = try await toolbox(control).call("create_rule", arguments: mock("Empty cart", devices: [])).json()

    #expect(await control.inventory.deviceLimits.isEmpty)
    #expect(output["rule"]?["devices"] == nil)
  }

  @Test(arguments: [
    ("iPhone 99", "No simulator on this Mac is named"),
    ("9E0F1A2B-3C4D-4A6B-8C7D-0B1C2D3E4F50", "has the UDID"),
    ("this-mac", "can't be for `this-mac`"),
    ("127.0.0.1", "is this Mac"),
  ])
  func `a device nobody has is refused with those there are`(name: String, message: String) async {
    let control = FakeControl()

    let result = await toolbox(control, transactions: [sent(1, from: "192.168.0.12")])
      .call("create_rule", arguments: mock("Empty cart", devices: [.string(name)]))

    #expect(result.isError)
    #expect(result.texts[0].contains(message))
    #expect(result.texts[0].contains("iPhone Duo · iOS 27.2 (simulator:\(duo.udid))"))
    #expect(result.texts[0].contains("Devices that sent traffic: 192.168.0.12."))
    #expect(await control.inventory.mapLocal.isEmpty)
  }

  @Test
  func `a name that several simulators have asks for a UDID`() async {
    let control = FakeControl()

    let result = await toolbox(control, shutdown: [oldPro])
      .call("create_rule", arguments: mock("Empty cart", devices: ["iPhone 17 Pro"]))

    #expect(result.isError)
    #expect(result.texts[0].contains("2 simulators are named"))
    #expect(result.texts[0].contains("iPhone 17 Pro · iOS 27.2, running: simulator:\(pro.udid)"))
    #expect(result.texts[0].contains("iPhone 17 Pro · iOS 26.5, not running: simulator:\(oldPro.udid)"))
    #expect(await control.inventory.mapLocal.isEmpty)
  }

  @Test
  func `a transaction becomes a mock for one device`() async throws {
    let control = FakeControl()
    let transaction = sent(1, by: pro)

    let output = try await toolbox(control, transactions: [transaction]).call(
      "create_map_local_from_transaction",
      arguments: ["id": .string(transaction.id.uuidString), "devices": ["iPhone Duo"]],
    ).json()

    #expect(await control.mapLocalRequests.first?.1.devices == [RuleDevice(simulator: duo)])
    #expect(output["rule"]?["devices"]?[0]?["name"] == "iPhone Duo · iOS 27.2")
  }

  @Test
  func `set_rule_devices limits a rule and opens it to every device again`() async throws {
    let rule = RewriteRule(name: "Trace header")
    let control = FakeControl(inventory: RuleInventory(
      spaceName: "Personal",
      canEdit: true,
      breakpointsArmed: false,
      rewrite: [rule],
    ))
    let id = JSONValue.string(rule.id.uuidString)

    let limited = try await toolbox(control)
      .call("set_rule_devices", arguments: ["id": id, "devices": ["iPhone 17 Pro"]]).json()
    #expect(limited["rule"]?["devices"]?[0]?["device"] == .string("simulator:\(pro.udid)"))

    let open = try await toolbox(control).call("set_rule_devices", arguments: ["id": id, "devices": []]).json()
    #expect(open["rule"]?["devices"] == nil)
    #expect(await control.deviceChoices.map(\.item) == [.rule(rule.id), .rule(rule.id)])
    #expect(await control.deviceChoices.map(\.devices) == [[RuleDevice(simulator: pro)], nil])
  }

  @Test
  func `set_rule_devices needs to be told the devices`() async {
    let control = FakeControl()

    let result = await toolbox(control).call("set_rule_devices", arguments: ["id": .string(UUID().uuidString)])

    #expect(result.isError)
    #expect(result.texts[0].contains("[] for every device"))
    #expect(await control.deviceChoices.isEmpty)
  }

  @Test
  func `a folder takes devices, and its rules say whose choice it is`() async throws {
    let folder = RuleFolderInfo(id: UUID(), name: "Pro set", parentID: nil, isEnabled: true)
    let rule = RewriteRule(name: "Trace header")
    let limits = [folder.id: DeviceLimit(devices: [RuleDevice(simulator: pro)])]
    let control = FakeControl(inventory: RuleInventory(
      spaceName: "Personal",
      canEdit: true,
      breakpointsArmed: false,
      rewrite: [rule],
      folders: [folder],
      ruleFolderIDs: [rule.id: folder.id],
      deviceLimits: limits.merging([
        rule.id: DeviceLimit(devices: [RuleDevice(simulator: pro)], folderID: folder.id)
      ]) { $1 },
    ))

    let output = try await toolbox(control).call("list_rules", arguments: [:]).json()

    #expect(output["folders"]?[0]?["devices"]?[0]?["name"] == "iPhone 17 Pro · iOS 27.2")
    #expect(output["folders"]?[0]?["devices_set_by_folder"] == nil)
    #expect(output["rules"]?[0]?["devices_set_by_folder"] == .string(folder.id.uuidString))

    let id = JSONValue.string(folder.id.uuidString)
    _ = await toolbox(control).call("set_rule_devices", arguments: ["id": id, "devices": ["iPhone Duo"]])
    #expect(await control.deviceChoices.map(\.item) == [.folder(folder.id)])

    let switched = try await toolbox(control)
      .call("set_rule_enabled", arguments: ["id": .string(rule.id.uuidString), "enabled": true]).json()
    #expect(switched["note"]?.stringValue?.contains("“Pro set”") == true)
  }

  @Test
  func `a rule whose devices are gone applies to nothing and says so`() async throws {
    let gone = MapLocalRule(name: "Gone", matchPattern: "*/a", responseSource: .inlineBody, responseBody: "{}")
    let here = MapLocalRule(name: "Here", matchPattern: "*/a", responseSource: .inlineBody, responseBody: "{}")
    let elsewhere = MapLocalRule(name: "Elsewhere", matchPattern: "*/a", responseSource: .inlineBody, responseBody: "{}")
    let control = FakeControl(inventory: RuleInventory(
      spaceName: "Personal",
      canEdit: true,
      breakpointsArmed: false,
      mapLocal: [gone, here, elsewhere],
      deviceLimits: [
        gone.id: DeviceLimit(devices: [RuleDevice(simulator: oldPro)]),
        here.id: DeviceLimit(devices: [RuleDevice(simulator: pro)]),
        elsewhere.id: DeviceLimit(devices: []),
      ],
    ))

    let output = try await toolbox(control).call("list_rules", arguments: [:]).json()

    let rules = try #require(output["rules"]?.arrayValue)
    #expect(rules.map { $0["applies"] } == [false, true, false])
    #expect(rules.map { $0["devices_note"] != nil } == [true, false, true])
    #expect(rules[2]["devices"] == [])
  }

  @Test
  func `get_status lists the devices a rule can be for`() async throws {
    let output = try await toolbox(
      transactions: [sent(1, from: "192.168.0.12"), sent(2, by: pro), .fixture(seq: 3)],
      shutdown: [oldPro],
    ).call("get_status", arguments: [:]).json()

    #expect(output["devices"]?.arrayValue?.map { $0["name"] } == [
      "iPhone 17 Pro · iOS 27.2",
      "iPhone Duo · iOS 27.2",
      "Device",
    ])
    #expect(output["devices"]?[2]?["device"] == "192.168.0.12")
    #expect(output["simulators_not_running"] == 1)
  }

  @Test(arguments: [
    ("iPhone 17 Pro", [2]),
    ("simulator:5E6B7D2A-0C7E-4C39-9B3E-0A5D3C1F2B4A", [2]),
    ("0b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c4d", [3]),
    ("this-mac", [4, 3, 2]),
    ("192.168.0.12", [1]),
    ("", [4, 3, 2, 1]),
  ])
  func `traffic can be read one device at a time`(device: String, expected: [Int]) async throws {
    let tools = toolbox(transactions: [sent(1, from: "192.168.0.12"), sent(2, by: pro), sent(3, by: duo), .fixture(seq: 4)])

    let output = try await tools.call("list_transactions", arguments: ["device": .string(device)]).json()

    #expect(output["transactions"]?.arrayValue?.map { $0["seq"] } == expected.map { .integer($0) })
  }

  @Test
  func `a simulator's row has its UDID and its name`() async throws {
    let output = try await toolbox(transactions: [.fixture(seq: 1), sent(2, by: pro)])
      .call("list_transactions", arguments: [:]).json()

    let rows = try #require(output["transactions"]?.arrayValue)
    #expect(rows.map { $0["device"] } == [.string("simulator:\(pro.udid)"), "this-mac"])
    #expect(rows.map { $0["simulator"] } == ["iPhone 17 Pro · iOS 27.2", nil])
  }

  @Test
  func `a device that isn't there is an error, one that sent nothing isn't`() async throws {
    let tools = toolbox(transactions: [sent(1, by: pro)])

    let quiet = try await tools.call("list_transactions", arguments: ["device": "iPhone Duo"]).json()
    #expect(quiet["transactions"] == [])

    let missing = await tools.call("list_transactions", arguments: ["device": "iPhone 99"])
    #expect(missing.isError)
    #expect(missing.texts[0].contains("Running simulators: iPhone 17 Pro"))
  }

  @Test
  func `traffic adds up by device`() async throws {
    let output = try await toolbox(transactions: [sent(1, by: pro), sent(2, by: pro), sent(3, by: duo)])
      .call("summarize_traffic", arguments: ["group_by": "device"]).json()

    let groups = try #require(output["groups"]?.arrayValue)
    #expect(groups.map { $0["key"] } == [.string("simulator:\(pro.udid)"), .string("simulator:\(duo.udid)")])
    #expect(groups.map { $0["simulator"] } == ["iPhone 17 Pro · iOS 27.2", "iPhone Duo · iOS 27.2"])
    #expect(groups.map { $0["count"] } == [2, 1])
  }

  @Test
  func `save_snapshot keeps every device's traffic`() async {
    let control = FakeControl()

    let result = await toolbox(control, transactions: [sent(1, by: pro), sent(2, by: duo)])
      .call("save_snapshot", arguments: ["device": "iPhone 99 simulator"])

    #expect(!result.isError)
  }
}
