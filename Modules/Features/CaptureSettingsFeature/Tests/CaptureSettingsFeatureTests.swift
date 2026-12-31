import CaptureSettingsFeature
import ComposableArchitecture
import Foundation
import ProxyApplyFeature
import ProxyConfigClient
import ProxyEngine
import SetupClient
import Testing

@MainActor
struct CaptureSettingsFeatureTests {
  private func loaded(_ configuration: ProxyConfiguration) -> CaptureSettingsFeature.State {
    var state = CaptureSettingsFeature.State()
    state.configuration = configuration
    state.portText = "\(configuration.port)"
    state.usedPort = configuration.port
    state.maxBodySizeText = "\(configuration.maxBodyCaptureSize)"
    return state
  }

  @Test
  func `the tab loads the saved configuration and follows the helper`() async {
    var saved = ProxyConfiguration()
    saved.port = 9091
    saved.inspectedHosts = ["apple.com", "icloud.com"]
    let helper = HelperState(isAvailable: true, registration: .installed)
    let store = TestStore(initialState: CaptureSettingsFeature.State()) { CaptureSettingsFeature() } withDependencies: {
      $0.proxyConfig.load = { saved }
      $0.proxyConfig.inspectedHosts = { [saved] in AsyncStream { $0.yield(saved.inspectedHosts); $0.finish() } }
      $0.proxyConfig.advertisedEndpoints = {
        AsyncStream { $0.yield(ProxyEndpoint(host: "127.0.0.1", port: 9090)); $0.finish() }
      }
      $0.proxyConfig.allowedDeviceCounts = { AsyncStream { $0.yield(2); $0.finish() } }
      $0.setup.helperStates = { AsyncStream { $0.yield(helper); $0.finish() } }
      $0.setup.systemProxyRoutes = { AsyncStream { $0.yield(SystemProxyRoute(routesMacTraffic: true)); $0.finish() } }
    }
    store.exhaustivity = .off

    await store.send(.task)
    await store.skipReceivedActions()
    #expect(store.state.configuration == saved)
    #expect(store.state.portText == "9091")
    #expect(store.state.listeningPort == 9090)
    #expect(store.state.helper == helper)
    #expect(store.state.routesMacTraffic)
    #expect(store.state.allowedDeviceCount == 2)
  }

  @Test
  func `Forget All makes every device ask again`() async {
    let forgets = LockIsolated(0)
    let store = TestStore(initialState: CaptureSettingsFeature.State()) { CaptureSettingsFeature() } withDependencies: {
      $0.proxyConfig.forgetDevices = { forgets.withValue { $0 += 1 } }
    }
    await store.send(.forgetDevicesButtonTapped)
    await store.finish()
    #expect(forgets.value == 1)
  }

  @Test
  func `valid edits save right away and invalid ones don't`() async {
    let saves = LockIsolated<[ProxyConfiguration]>([])
    let store = TestStore(initialState: loaded(ProxyConfiguration())) { CaptureSettingsFeature() } withDependencies: {
      $0.proxyConfig.load = { ProxyConfiguration() }
      $0.proxyConfig.save = { configuration in saves.withValue { $0.append(configuration) } }
    }

    await store.send(.binding(.set(\.portText, "70000"))) { $0.portText = "70000" }
    await store.send(.binding(.set(\.portText, "8899"))) {
      $0.portText = "8899"
      $0.configuration.port = 8899
    }
    await store.finish()
    #expect(saves.value.map(\.port) == [8899])
  }

  @Test
  func `a port that can't be one leaves the port that was used`() async {
    let saved = LockIsolated(ProxyConfiguration())
    let store = TestStore(initialState: loaded(ProxyConfiguration())) { CaptureSettingsFeature() } withDependencies: {
      $0.proxyConfig.load = { saved.value }
      $0.proxyConfig.save = { saved.setValue($0) }
    }
    store.exhaustivity = .off

    for text in ["9", "99", "999", "9999"] {
      await store.send(.binding(.set(\.portText, text)))
      #expect(store.state.isPortValid)
    }
    await store.finish()
    #expect(saved.value.port == 9999)

    await store.send(.binding(.set(\.portText, "99999")))
    await store.finish()
    #expect(saved.value.port == 9090)
    #expect(!store.state.isPortValid)
    #expect(store.state.portNote(isProxyRunning: true) == .invalid)

    await store.send(.binding(.set(\.portText, "")))
    await store.finish()
    #expect(saved.value.port == 9090)
    #expect(!store.state.isPortValid)
  }

  @Test
  func `once the proxy took a port, that is the one a wrong port goes back to`() async {
    var state = loaded(ProxyConfiguration())
    state.portText = "9191"
    state.configuration.port = 9191
    let store = TestStore(initialState: state) { CaptureSettingsFeature() }

    await store.send(.apply(.finished(error: "The port is taken."))) {
      $0.apply.error = "The port is taken."
    }
    await store.send(.apply(.finished(error: nil))) {
      $0.apply.error = nil
      $0.usedPort = 9191
    }
  }

  @Test
  func `the line under the port says when Lens listens elsewhere`() {
    var state = loaded(ProxyConfiguration())
    state.listeningPort = 9090
    #expect(state.portNote(isProxyRunning: true) == .applies)

    state.portText = "9091"
    state.configuration.port = 9091
    #expect(state.portNote(isProxyRunning: true) == .stillListens(on: 9090, saved: 9091))
    #expect(state.portNote(isProxyRunning: false) == .applies)
  }

  @Test
  func `adding a host saves it on top of the list as it is now`() async {
    var shown = ProxyConfiguration()
    shown.inspectedHosts = ["a.test"]
    var current = shown
    current.inspectedHosts = ["a.test", "b.test"]
    let saves = LockIsolated<[[String]]>([])
    let store = TestStore(initialState: loaded(shown)) { CaptureSettingsFeature() } withDependencies: {
      $0.proxyConfig.load = { [current] in current }
      $0.proxyConfig.save = { configuration in saves.withValue { $0.append(configuration.inspectedHosts) } }
    }

    await store.send(.binding(.set(\.hostInput, "https://API.lens.test/v1"))) {
      $0.hostInput = "https://API.lens.test/v1"
    }
    await store.send(.hostInputSubmitted) {
      $0.configuration.inspectedHosts = ["a.test", "api.lens.test"]
      $0.hostInput = ""
    }
    await store.finish()
    #expect(saves.value == [["a.test", "b.test", "api.lens.test"]])
  }

  @Test
  func `a paste adds every new host and skips the ones already covered`() async {
    var saved = ProxyConfiguration()
    saved.inspectedHosts = ["*.lens.test"]
    let saves = LockIsolated<[[String]]>([])
    let store = TestStore(initialState: loaded(saved)) { CaptureSettingsFeature() } withDependencies: {
      $0.proxyConfig.load = { [saved] in saved }
      $0.proxyConfig.save = { configuration in saves.withValue { $0.append(configuration.inspectedHosts) } }
    }

    let pasted = "api.lens.test, cdn.other.test\nadmin.other.test:8443"
    await store.send(.binding(.set(\.hostInput, pasted))) { $0.hostInput = pasted }
    await store.send(.hostInputSubmitted) {
      $0.configuration.inspectedHosts = ["*.lens.test", "cdn.other.test", "admin.other.test"]
      $0.hostInput = ""
    }
    await store.finish()
    #expect(saves.value == [["*.lens.test", "cdn.other.test", "admin.other.test"]])
  }

  @Test
  func `an entry that adds nothing says why and stays in the field`() async {
    var saved = ProxyConfiguration()
    saved.inspectedHosts = ["*.lens.test"]
    let store = TestStore(initialState: loaded(saved)) { CaptureSettingsFeature() }

    await store.send(.binding(.set(\.hostInput, "api.lens.test"))) { $0.hostInput = "api.lens.test" }
    await store.send(.hostInputSubmitted) { $0.hostInputProblem = .alreadyInspected }

    await store.send(.binding(.set(\.hostInput, "not a host!"))) {
      $0.hostInput = "not a host!"
      $0.hostInputProblem = nil
    }
    await store.send(.hostInputSubmitted) { $0.hostInputProblem = .notHosts(["host!"]) }

    await store.send(.binding(.set(\.hostInput, "  "))) {
      $0.hostInput = "  "
      $0.hostInputProblem = nil
    }
    await store.send(.hostInputSubmitted)
  }

  @Test
  func `removing a host saves the list as it is now without it`() async {
    var shown = ProxyConfiguration()
    shown.inspectedHosts = ["a.test", "b.test"]
    var current = shown
    current.inspectedHosts = ["a.test", "b.test", "c.test"]
    let saves = LockIsolated<[[String]]>([])
    let store = TestStore(initialState: loaded(shown)) { CaptureSettingsFeature() } withDependencies: {
      $0.proxyConfig.load = { [current] in current }
      $0.proxyConfig.save = { configuration in saves.withValue { $0.append(configuration.inspectedHosts) } }
    }

    await store.send(.removeHostButtonTapped("a.test")) { $0.configuration.inspectedHosts = ["b.test"] }
    await store.finish()
    #expect(saves.value == [["b.test", "c.test"]])
  }

  @Test
  func `the note goes when the list changes and when an entry is added`() async {
    let saved = ProxyConfiguration(inspectedHosts: ["a.test"])
    let current = LockIsolated(saved)
    let store = TestStore(initialState: loaded(saved)) { CaptureSettingsFeature() } withDependencies: {
      $0.proxyConfig.load = { current.value }
      $0.proxyConfig.save = { configuration in current.setValue(configuration) }
    }

    await store.send(.binding(.set(\.hostInput, "a.test"))) { $0.hostInput = "a.test" }
    await store.send(.hostInputSubmitted) { $0.hostInputProblem = .alreadyInspected }
    await store.send(.removeHostButtonTapped("a.test")) {
      $0.configuration.inspectedHosts = []
      $0.hostInputProblem = nil
    }
    await store.send(.hostInputSubmitted) {
      $0.configuration.inspectedHosts = ["a.test"]
      $0.hostInput = ""
    }
    await store.finish()
    #expect(current.value.inspectedHosts == ["a.test"])
  }

  @Test
  func `an entry with a piece that names no host adds nothing`() async {
    let store = TestStore(initialState: loaded(ProxyConfiguration())) { CaptureSettingsFeature() }

    await store.send(.binding(.set(\.hostInput, "a.test https://"))) { $0.hostInput = "a.test https://" }
    await store.send(.hostInputSubmitted) { $0.hostInputProblem = .notHosts(["https://"]) }
  }

  @Test
  func `the note names every piece that was refused, as typed and once`() async {
    let store = TestStore(initialState: loaded(ProxyConfiguration())) { CaptureSettingsFeature() }

    let pasted = "a.test, Bad!\nlens.test. https://b.test/v1;Bad! -한글.kr"
    await store.send(.binding(.set(\.hostInput, pasted))) { $0.hostInput = pasted }
    await store.send(.hostInputSubmitted) { $0.hostInputProblem = .notHosts(["Bad!", "lens.test.", "-한글.kr"]) }
  }

  @Test
  func `a host typed in its own script is saved the way requests name it`() async {
    let saved = ProxyConfiguration(inspectedHosts: ["bücher.example"])
    let current = LockIsolated(saved)
    let store = TestStore(initialState: loaded(saved)) { CaptureSettingsFeature() } withDependencies: {
      $0.proxyConfig.load = { current.value }
      $0.proxyConfig.save = { configuration in current.setValue(configuration) }
    }

    await store.send(.binding(.set(\.hostInput, "한글.kr *.München.de"))) { $0.hostInput = "한글.kr *.München.de" }
    await store.send(.hostInputSubmitted) {
      $0.configuration.inspectedHosts = ["bücher.example", "xn--bj0bj06e.kr", "*.xn--mnchen-3ya.de"]
      $0.hostInput = ""
    }
    await store.finish()
    #expect(current.value.isHostInspected("xn--bj0bj06e.kr"))
    #expect(current.value.isHostInspected("api.xn--mnchen-3ya.de"))

    await store.send(.binding(.set(\.hostInput, "xn--bj0bj06e.kr, münchen.de"))) {
      $0.hostInput = "xn--bj0bj06e.kr, münchen.de"
    }
    await store.send(.hostInputSubmitted) { $0.hostInputProblem = .alreadyInspected }

    await store.send(.removeHostButtonTapped("xn--bcher-kva.example")) {
      $0.configuration.inspectedHosts = ["xn--bj0bj06e.kr", "*.xn--mnchen-3ya.de"]
      $0.hostInputProblem = nil
    }
    await store.finish()
    #expect(current.value.inspectedHosts == ["xn--bj0bj06e.kr", "*.xn--mnchen-3ya.de"])
  }

  @Test(.timeLimit(.minutes(1)))
  func `a paste of thousands of hosts adds them in one save`() async {
    let hosts = (0 ..< 5000).map { "api\($0).lens.test" }
    let saved = ProxyConfiguration(inspectedHosts: ["*.covered.test"])
    let saves = LockIsolated<[[String]]>([])
    let store = TestStore(initialState: loaded(saved)) { CaptureSettingsFeature() } withDependencies: {
      $0.proxyConfig.load = { saved }
      $0.proxyConfig.save = { configuration in saves.withValue { $0.append(configuration.inspectedHosts) } }
    }
    store.exhaustivity = .off

    let pasted = (hosts + ["api.covered.test"] + hosts).joined(separator: "\n")
    await store.send(.binding(.set(\.hostInput, pasted)))
    await store.send(.hostInputSubmitted)
    await store.finish()
    #expect(store.state.hostInput.isEmpty)
    #expect(store.state.configuration.inspectedHosts == ["*.covered.test"] + hosts)
    #expect(saves.value == [["*.covered.test"] + hosts])
  }

  @Test
  func `removing a host removes every entry that names it`() async {
    var saved = ProxyConfiguration()
    saved.inspectedHosts = ["a.test", "https://A.test/v1", "b.test"]
    let saves = LockIsolated<[[String]]>([])
    let store = TestStore(initialState: loaded(saved)) { CaptureSettingsFeature() } withDependencies: {
      $0.proxyConfig.load = { [saved] in saved }
      $0.proxyConfig.save = { configuration in saves.withValue { $0.append(configuration.inspectedHosts) } }
    }

    await store.send(.removeHostButtonTapped("a.test")) { $0.configuration.inspectedHosts = ["b.test"] }
    await store.finish()
    #expect(saves.value == [["b.test"]])
  }

  @Test
  func `the list follows changes made elsewhere`() async {
    var saved = ProxyConfiguration()
    saved.inspectedHosts = ["a.test"]
    let store = TestStore(initialState: loaded(saved)) { CaptureSettingsFeature() }

    await store.send(.inspectedHostsChanged(["a.test"]))
    await store.send(.inspectedHostsChanged(["a.test", "b.test"])) {
      $0.configuration.inspectedHosts = ["a.test", "b.test"]
    }
  }

  @Test
  func `an edit saves its own value on top of what is saved now`() async {
    var current = ProxyConfiguration()
    current.mitmEnabled = false
    current.inspectedHosts = ["b.test"]
    let saves = LockIsolated<[ProxyConfiguration]>([])
    let store = TestStore(initialState: loaded(ProxyConfiguration())) { CaptureSettingsFeature() } withDependencies: {
      $0.proxyConfig.load = { [current] in current }
      $0.proxyConfig.save = { configuration in saves.withValue { $0.append(configuration) } }
    }

    await store.send(.binding(.set(\.portText, "8899"))) {
      $0.portText = "8899"
      $0.configuration.port = 8899
    }
    await store.finish()
    var expected = current
    expected.port = 8899
    #expect(saves.value == [expected])
  }

  @Test
  func `the Mac routing switch follows the route and saves the choice`() async {
    let routed = LockIsolated<[Bool]>([])
    let store = TestStore(initialState: CaptureSettingsFeature.State()) { CaptureSettingsFeature() } withDependencies: {
      $0.setup.setRoutesMacTraffic = { routes in
        routed.withValue { $0.append(routes) }
        return routes ? "The helper isn't approved." : nil
      }
    }

    await store.send(.routeChanged(SystemProxyRoute(isListening: true, routesMacTraffic: true))) {
      $0.routesMacTraffic = true
    }
    await store.send(.routesMacTrafficToggled(false)) { $0.routesMacTraffic = false }
    await store.send(.routesMacTrafficToggled(true)) { $0.routesMacTraffic = true }
    await store.receive(\.routingFinished) { $0.routingError = "The helper isn't approved." }
    await store.send(.routingErrorDismissed) { $0.routingError = nil }
    #expect(routed.value == [false, true])
  }

  @Test
  func `helper install and uninstall report failures`() async {
    let store = TestStore(initialState: loaded(ProxyConfiguration())) { CaptureSettingsFeature() } withDependencies: {
      $0.setup.installHelper = { "Lens couldn't register the helper." }
      $0.setup.uninstallHelper = { nil }
    }

    await store.send(.installHelperButtonTapped)
    await store.receive(\.helperFinished) { $0.helperError = "Lens couldn't register the helper." }
    await store.send(.helperErrorDismissed) { $0.helperError = nil }
    await store.send(.uninstallHelperButtonTapped)
  }

  @Test
  func `a settings link to the helper opens Advanced`() async {
    let store = TestStore(initialState: CaptureSettingsFeature.State()) { CaptureSettingsFeature() }
    await store.send(.advancedRevealed) { $0.showsAdvanced = true }
  }
}
