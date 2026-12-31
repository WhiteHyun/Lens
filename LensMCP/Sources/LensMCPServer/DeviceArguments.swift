import Foundation
import LensMCPProtocol
import ProxyEngine

extension MCPToolbox {
  func deviceChoices(in snapshot: TrafficSnapshot) async -> RuleDeviceChoices {
    await RuleDeviceChoices(simulators: Self.read(simulators), clients: snapshot.clients)
  }

  func ruleDevices(_ arguments: ToolArguments) async throws(ToolFailure) -> [RuleDevice]? {
    guard let names = try arguments.strings("devices"), !names.isEmpty else { return nil }
    let choices = await deviceChoices(in: snapshots.snapshot())
    var devices = [RuleDevice]()
    for name in names {
      let device = try choices.device(named: name)
      if !devices.contains(where: { $0.id == device.id }) {
        devices.append(device)
      }
    }
    return devices
  }

  func checkDevice(_ arguments: ToolArguments, in snapshot: TrafficSnapshot) async throws(ToolFailure) {
    guard
      let text = try arguments.string("device"),
      let name = DeviceQuery(text)?.simulatorName,
      !snapshot.clients.contains(where: { $0.simulator?.isNamed(name) == true })
    else { return }
    let choices = await deviceChoices(in: snapshot)
    guard (choices.booted + choices.shutdown).contains(where: { $0.simulator?.isNamed(name) == true }) else {
      throw ToolFailure(message: "No simulator is named “\(name)”. " + choices.advice)
    }
  }

  @concurrent
  private static func read(_ simulators: @Sendable () -> InstalledSimulators) async -> InstalledSimulators {
    simulators()
  }
}

struct DeviceQuery {
  private enum Subject {
    case client(TrafficClientID)
    case simulator(named: String)
  }

  private let subject: Subject

  init?(_ text: String) {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return nil }
    if let client = TrafficClientID(unaddressed: text) {
      subject = .client(client)
    } else if let udid = TrafficSimulator.udid(in: text) {
      subject = .client(.simulator(udid))
    } else if TrafficClientID.isAddress(text) {
      subject = .client(TrafficClientID(clientAddress: text))
    } else {
      subject = .simulator(named: text)
    }
  }

  var simulatorName: String? {
    if case let .simulator(name) = subject {
      return name
    }
    return nil
  }

  func includes(_ transaction: TransactionSnapshot) -> Bool {
    switch subject {
    case let .client(client): client.includes(transaction.clientID)
    case let .simulator(name): transaction.clientApp?.simulator?.isNamed(name) == true
    }
  }
}

extension RuleDeviceChoices {
  func device(named text: String) throws(ToolFailure) -> RuleDevice {
    let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let simulators = booted + shutdown
    if let sender = TrafficClientID(unaddressed: name) {
      throw ToolFailure(message: "A rule can't be for `\(sender.rawValue)`: it takes simulators, phones and other "
        + "computers. " + advice)
    }
    if let udid = TrafficSimulator.udid(in: name) {
      guard let device = simulators.first(where: { $0.id == .simulator(udid) }) else {
        throw ToolFailure(message: "No simulator on this Mac has the UDID \(udid). " + advice)
      }
      return device
    }
    if TrafficClientID.isAddress(name) {
      let id = TrafficClientID(clientAddress: name)
      guard let address = id.address else {
        throw ToolFailure(message: "\(name) is this Mac, and a rule can't be for this Mac alone. " + advice)
      }
      return remote.first { $0.id == id } ?? RuleDevice(address: address)
    }
    let named = simulators.filter { $0.simulator?.isNamed(name) == true }
    if let device = named.first, named.count == 1 {
      return device
    }
    if named.isEmpty {
      throw ToolFailure(message: "No simulator on this Mac is named “\(name)”. " + advice)
    }
    let candidates = named.map { device in
      let state = booted.contains(device) ? "running" : "not running"
      return "\(device.simulator?.description ?? name), \(state): \(device.id.rawValue)"
    }
    throw ToolFailure(
      message: "\(named.count) simulators are named “\(name)”. Pass the one you mean by its UDID: "
        + candidates.joined(separator: "; ") + "."
    )
  }

  var advice: String {
    let running = booted.compactMap { device in
      device.simulator.map { "\($0.description) (\(device.id.rawValue))" }
    }
    let addresses = remote.compactMap(\.id.address)
    return [
      "Name a simulator by its name or UDID, and a phone or another computer by its address.",
      running.isEmpty ? "No simulator is running." : "Running simulators: \(running.joined(separator: ", ")).",
      shutdown.isEmpty ? nil : "Not running: \(shutdown.count).",
      addresses.isEmpty ? nil : "Devices that sent traffic: \(addresses.joined(separator: ", ")).",
    ].compactMap(\.self).joined(separator: " ")
  }
}

extension TrafficSimulator {
  func isNamed(_ text: String) -> Bool {
    [name, description].contains { $0.caseInsensitiveCompare(text) == .orderedSame }
  }

  static func udid(in text: String) -> ID? {
    let prefix = "simulator:"
    let udid = text.lowercased().hasPrefix(prefix) ? String(text.dropFirst(prefix.count)) : text
    return UUID(uuidString: udid)?.uuidString
  }
}

extension TrafficClientID {
  init?(unaddressed text: String) {
    let senders: [TrafficClientID] = [.thisMac, .lens, .unknown]
    guard let sender = senders.first(where: { $0.rawValue == text.lowercased() }) else { return nil }
    self = sender
  }

  static func isAddress(_ text: String) -> Bool {
    let address = String(text.prefix { $0 != "%" })
    var ipv4 = in_addr()
    var ipv6 = in6_addr()
    return inet_pton(AF_INET, address, &ipv4) == 1 || inet_pton(AF_INET6, address, &ipv6) == 1
  }
}

extension TransactionSnapshot {
  var clientID: TrafficClientID {
    TrafficClientID(clientAddress: clientAddress, isSentByLens: isSentByLens, simulator: clientApp?.simulator?.udid)
  }
}

extension TrafficSnapshot {
  var clients: [TrafficClient] {
    var order = [TrafficClientID]()
    var simulators = [TrafficClientID: TrafficSimulator]()
    var votes = [TrafficClientID: [ClientPlatform: Int]]()
    for transaction in transactions {
      let id = transaction.clientID
      if votes[id] == nil {
        order.append(id)
        votes[id] = [:]
      }
      if let simulator = transaction.clientApp?.simulator {
        simulators[id] = simulator
      } else if id.address != nil, let platform = ClientPlatform.detect(headers: transaction.requestHeaders) {
        votes[id]?[platform, default: 0] += 1
      }
    }
    return order.map { id in
      TrafficClient(id: id, platform: ClientPlatform.leading(in: votes[id] ?? [:]), simulator: simulators[id])
    }
  }
}
