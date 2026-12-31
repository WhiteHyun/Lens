import CustomDump
import LensFoundation
import ProxyEngine
import Testing
@testable import Lens
@testable import ToastUI

@MainActor
struct InspectHostTests {
  @Test
  func `Inspect Host names the host, and Undo takes out only what it added`() throws {
    let appState = appState(inspecting: ["login.test"])
    expectDifference(appState.proxyConfiguration) {
      appState.inspectHostButtonTapped("https://API.inspect-1.test:443/orders")
    } changes: {
      $0.inspectedHosts.append("api.inspect-1.test")
    }

    let toast = try #require(shownToast("Inspecting api.inspect-1.test"))
    #expect(toast.actionTitle == "Undo")
    appState.inspectHost("cdn.inspect-1.test")
    ToastCenter.shared.performAction(of: toast.id)
    expectNoDifference(appState.proxyConfiguration.inspectedHosts, ["login.test", "cdn.inspect-1.test"])
  }

  @Test(arguments: ["api.inspect-2.test", "login.test:443", ""])
  func `a host with nothing to add has no toast`(host: String) {
    let appState = appState(inspecting: ["login.test", "*.inspect-2.test"])
    let toasts = ToastCenter.shared.queue.toasts
    appState.inspectHostButtonTapped(host)
    expectNoDifference(appState.proxyConfiguration.inspectedHosts, ["login.test", "*.inspect-2.test"])
    expectNoDifference(ToastCenter.shared.queue.toasts, toasts)
  }

  @Test
  func `Stop Inspecting takes out the host's own entry and leaves the wildcard`() {
    let appState = appState(inspecting: ["https://API.example.com/orders", "*.example.com", "cdn.test"])
    appState.stopInspecting("api.example.com:8443")
    expectNoDifference(appState.proxyConfiguration.inspectedHosts, ["*.example.com", "cdn.test"])

    appState.stopInspecting("api.example.com")
    expectNoDifference(appState.proxyConfiguration.inspectedHosts, ["*.example.com", "cdn.test"])
  }

  @Test
  func `views add a host with the toast and take it out again`() {
    let appState = appState(inspecting: [])
    appState.inspectedHostsContext.add("api.inspect-3.test")
    #expect(shownToast("Inspecting api.inspect-3.test") != nil)
    #expect(appState.inspectedHostsContext.canRemove("api.inspect-3.test"))

    appState.inspectedHostsContext.remove("api.inspect-3.test")
    #expect(appState.proxyConfiguration.inspectedHosts.isEmpty)
    #expect(appState.inspectedHostsContext.canAdd("api.inspect-3.test"))
    #expect(shownToast("Inspecting api.inspect-3.test") == nil)
    #expect(shownToast("Stopped inspecting api.inspect-3.test") != nil)
  }

  @Test
  func `Stop Inspecting can be undone, also while HTTPS inspection is off`() throws {
    let appState = appState(inspecting: ["login.test", "api.inspect-4.test"])
    appState.proxyConfiguration.mitmEnabled = false
    appState.inspectedHostsContext.remove("api.inspect-4.test")
    expectNoDifference(appState.proxyConfiguration.inspectedHosts, ["login.test"])

    let toast = try #require(shownToast("Stopped inspecting api.inspect-4.test"))
    #expect(toast.actionTitle == "Undo")
    ToastCenter.shared.performAction(of: toast.id)
    expectNoDifference(appState.proxyConfiguration.inspectedHosts, ["login.test", "api.inspect-4.test"])
  }

  private func appState(inspecting hosts: [String]) -> AppState {
    AppState(configuration: ProxyConfiguration(inspectedHosts: hosts))
  }

  private func shownToast(_ message: String) -> Toast? {
    ToastCenter.shared.queue.toasts.last { $0.message == message }
  }
}
