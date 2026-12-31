import Testing
@testable import Lens

@MainActor
struct ProxyStartErrorTests {
  private struct Failure: Error, CustomStringConvertible {
    let description: String
  }

  @Test(arguments: [
    ("bind(descriptor:ptr:bytes:): address already in use) (errno: 48)", true),
    ("EADDRINUSE", true),
    ("bind(descriptor:ptr:bytes:): permission denied) (errno: 13)", true),
    ("EACCES", true),
    ("connection reset", false),
  ])
  func `a port that can't be used is changed in Settings`(description: String, isAboutPort: Bool) {
    let error = ProxyStartError(from: Failure(description: description), port: 9090)
    #expect(error.isAboutPort == isAboutPort)
  }

  @Test
  func `a system proxy failure isn't about the port`() {
    let failure = SystemProxyFailure(stage: .liveOwner, message: "address already in use")
    #expect(!ProxyStartError(from: failure, port: 9090).isAboutPort)
  }
}
