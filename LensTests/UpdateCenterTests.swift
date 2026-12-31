import AppKit
import Sparkle
import SwiftUI
import Testing
import UpdaterClient
@testable import Lens

@MainActor
struct UpdateCenterTests {
  @Test
  func `a manual check always shows a Lens dialog and consumes each reply only once`() async {
    let center = UpdateCenter()
    var cancellations = 0
    var choices = [SPUUserUpdateChoice]()
    center.showUserInitiatedUpdateCheck { cancellations += 1 }
    #expect(center.showsDialog)
    center.offer(version: "1.8", ready: false, scheduled: false) { choices.append($0) }
    #expect(center.available == nil)
    await center.accept()
    await center.accept()
    #expect(choices == [.install])
    #expect(cancellations == 0)

    center.showDownloadInitiated { cancellations += 1 }
    center.showDownloadDidReceiveData(ofLength: 40)
    #expect(center.progress == nil)
    center.showDownloadDidReceiveExpectedContentLength(100)
    #expect(center.progress == 0.4)
    center.showDownloadDidReceiveExpectedContentLength(20)
    #expect(center.progress == 1)
    center.showDownloadDidStartExtractingUpdate()
    #expect(center.progress == nil)
    center.showExtractionReceivedProgress(0.75)
    #expect(center.progress == 0.75)
    center.showReady { choices.append($0) }
    #expect(center.showsDialog)
    await center.accept()
    #expect(choices == [.install, .install])
    #expect(cancellations == 0)
    center.dismissUpdateInstallation()
    #expect(!center.hasSession && !center.showsDialog)
  }

  @Test
  func `Check for Updates moves the same scheduled offer from sidebar to dialog`() {
    let center = UpdateCenter()
    let window = Self.offscreenWindow()
    defer { window.orderOut(nil) }
    window.orderFrontRegardless()
    center.reportSidebar(isOpen: true, in: window, reporter: UUID())
    var choices = [SPUUserUpdateChoice]()
    center.offer(version: "1.8", ready: false, scheduled: true) { choices.append($0) }
    #expect(center.available?.version == "1.8")
    #expect(!center.showsDialog)
    center.checkForUpdates()
    #expect(center.showsWindowDialog)
    #expect(center.available == nil)
    center.cancel()
    center.cancel()
    #expect(choices == [.dismiss])
    #expect(!center.hasSession)
  }

  @Test
  func `a check or download can be cancelled once and extraction can only be hidden`() {
    let center = UpdateCenter()
    var cancellations = 0
    center.showUserInitiatedUpdateCheck { cancellations += 1 }
    center.cancel()
    center.cancel()
    #expect(cancellations == 1)
    center.showDownloadInitiated { cancellations += 1 }
    center.cancel()
    center.cancel()
    #expect(cancellations == 2)
    center.showDownloadDidStartExtractingUpdate()
    center.checkForUpdates()
    center.cancel()
    #expect(!center.showsDialog && center.hasSession)
    center.checkForUpdates()
    #expect(center.showsDialog)
    #expect(cancellations == 2)
  }

  @Test
  func `the result keeps Sparkle compatibility details and acknowledges once`() {
    let center = UpdateCenter()
    var count = 0
    let error = NSError(domain: "test", code: 1, userInfo: [
      NSLocalizedDescriptionKey: "Incompatible version",
      NSLocalizedRecoverySuggestionErrorKey: "Requires a newer macOS",
    ])
    center.showUpdateNotFoundWithError(error) { count += 1 }
    if case let .result(title, message, _) = center.phase {
      #expect(title == "Incompatible version")
      #expect(message == "Requires a newer macOS")
    } else {
      Issue.record("Missing update result")
    }
    center.cancel()
    center.cancel()
    center.showUpdaterError(error) { count += 1 }
    #expect(center.showsDialog)
    center.cancel()
    center.cancel()
    #expect(count == 2)
  }

  @Test
  func `automatic downloads stay quiet and opening the menu never loses the restart handler`() async {
    let center = UpdateCenter()
    let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: center, delegate: center)
    let item = SUAppcastItem.empty()
    let request = NSMutableURLRequest(url: Bundle.main.bundleURL)
    let delegate: any SPUUpdaterDelegate = center
    delegate.updater?(updater, willDownloadUpdate: item, with: request)
    #expect(center.hasSession && !center.showsDialog)
    center.checkForUpdates()
    #expect(center.showsDialog)
    delegate.updater?(updater, didDownloadUpdate: item)
    var installs = 0
    let handled = center.updater(updater, willInstallUpdateOnQuit: item) { installs += 1 }
    #expect(handled)
    #expect(center.showsDialog && center.available == nil)
    center.cancel()
    #expect(center.available?.isReadyToInstall == true)
    center.checkForUpdates()
    await center.accept()
    await center.accept()
    #expect(installs == 1)
    center.updater(updater, didFinishUpdateCycleFor: .updatesInBackground, error: nil)
    #expect(!center.hasSession)
    await center.accept()
    #expect(installs == 1)
  }

  @Test
  func `a pending launch offer moves to the dialog if the first window has no sidebar`() {
    let center = UpdateCenter()
    center.offer(version: "1.8", ready: false, scheduled: true) { _ in }
    #expect(center.available != nil)
    let window = Self.offscreenWindow()
    let reporter = UUID()
    center.reportSidebar(isOpen: false, in: window, reporter: reporter)
    #expect(center.showsDialog)
    #expect(center.available == nil)
    center.cancel()
    center.offer(version: "1.9", ready: true, scheduled: true) { _ in }
    #expect(center.showsDialog)
  }

  @Test
  func `a dialog nobody asked for in that moment is known by it`() {
    let center = UpdateCenter()
    let window = Self.offscreenWindow()
    center.reportSidebar(isOpen: false, in: window, reporter: UUID())
    center.offer(version: "1.8", ready: false, scheduled: true) { _ in }
    #expect(center.showsDialog && center.opensByItself)
    center.cancel()
    #expect(!center.opensByItself)

    center.show(SPUUpdatePermissionRequest(systemProfile: [])) { _ in }
    #expect(center.showsDialog && center.opensByItself)
    center.cancel()

    center.showUserInitiatedUpdateCheck {
    }
    #expect(center.showsDialog && !center.opensByItself)
    center.offer(version: "1.8", ready: false, scheduled: false) { _ in }
    #expect(center.showsDialog && !center.opensByItself)
    center.showUpdaterError(CocoaError(.fileNoSuchFile)) {
    }
    #expect(center.showsDialog && !center.opensByItself)
    center.cancel()

    center.showDownloadInitiated {
    }
    center.showDownloadDidStartExtractingUpdate()
    center.cancel()
    #expect(!center.showsDialog)
    center.showUpdaterError(CocoaError(.fileNoSuchFile)) {
    }
    #expect(center.showsDialog && center.opensByItself)
    withExtendedLifetime(window) {
    }
  }

  @Test
  func `Return in a dialog nobody asked for starts nothing, and closes what says it failed`() async {
    let center = UpdateCenter()
    let window = Self.offscreenWindow()
    center.reportSidebar(isOpen: false, in: window, reporter: UUID())
    var replies = [SPUUserUpdateChoice]()
    center.offer(version: "1.8", ready: true, scheduled: true) { replies.append($0) }
    await center.returnPressed()
    #expect(center.showsDialog)
    #expect(replies == [])
    center.cancel()

    var permissions = [Bool]()
    center.show(SPUUpdatePermissionRequest(systemProfile: [])) { permissions.append($0.automaticUpdateChecks) }
    await center.returnPressed()
    #expect(center.showsDialog)
    #expect(permissions == [])
    center.cancel()

    var isAcknowledged = false
    center.showUpdaterError(CocoaError(.fileNoSuchFile)) { isAcknowledged = true }
    #expect(center.showsDialog)
    await center.returnPressed()
    #expect(!center.showsDialog)
    #expect(isAcknowledged)
    withExtendedLifetime(window) {
    }
  }

  @Test
  func `Return in a dialog that was asked for presses its button`() async {
    let center = UpdateCenter()
    let window = Self.offscreenWindow()
    center.reportSidebar(isOpen: true, in: window, reporter: UUID())
    center.showUserInitiatedUpdateCheck {
    }
    await center.returnPressed()
    #expect(center.showsDialog)

    var replies = [SPUUserUpdateChoice]()
    center.offer(version: "1.8", ready: false, scheduled: false) { replies.append($0) }
    await center.returnPressed()
    #expect(replies == [.install])
    withExtendedLifetime(window) {
    }
  }

  @Test
  func `only the current sidebar can withdraw its window`() {
    let center = UpdateCenter()
    let window = Self.offscreenWindow()
    defer { window.orderOut(nil) }
    let old = UUID()
    let new = UUID()
    window.orderFrontRegardless()
    center.reportSidebar(isOpen: true, in: window, reporter: old)
    center.reportSidebar(isOpen: true, in: window, reporter: new)
    center.reportSidebar(isOpen: false, in: window, reporter: old, leaving: true)
    #expect(center.canShowNotice)
    window.orderOut(nil)
    #expect(!center.canShowNotice)
    window.orderFrontRegardless()
    center.reportSidebar(isOpen: false, in: window, reporter: new)
    #expect(!center.canShowNotice)
  }

  @Test
  func `the sidebar action starts a download and hands progress to the Lens dialog`() async {
    let center = UpdateCenter()
    var choices = [SPUUserUpdateChoice]()
    center.offer(version: "1.8", ready: false, scheduled: true) { choices.append($0) }
    #expect(center.available != nil)
    let start = await center.install(stopsRecording: false, appState: nil)
    #expect(start == .started)
    #expect(center.showsDialog && center.available == nil)
    #expect(choices == [.install])
    center.showDownloadInitiated {
    }
    center.showDownloadDidReceiveExpectedContentLength(0)
    center.showDownloadDidReceiveData(ofLength: 100)
    #expect(center.progress == nil)
    center.showDownloadDidStartExtractingUpdate()
    center.showExtractionReceivedProgress(1.1)
    #expect(center.progress == 1)
    center.cancel()
    center.showReady { choices.append($0) }
    #expect(center.available?.isReadyToInstall == true)
    #expect(!center.showsDialog)
  }

  @Test
  func `the update dialog fits the minimum window in either appearance`() {
    let center = UpdateCenter()
    center.offer(version: "1.8", ready: false, scheduled: false) { _ in }
    for scheme in [ColorScheme.dark, .light] {
      let view = NSHostingView(rootView: UpdateDialog(center: center).environment(\.colorScheme, scheme))
      let size = view.fittingSize
      let panelWidth: CGFloat = 426 + 2 * 32
      #expect(abs(size.width - panelWidth) < 0.5)
      #expect(size.height > 100 && size.height < 500)
    }
  }

  private static func offscreenWindow() -> NSWindow {
    let window = NSWindow(
      contentRect: NSRect(x: -20000, y: -20000, width: 200, height: 200),
      styleMask: .borderless,
      backing: .buffered,
      defer: true,
    )
    window.isReleasedWhenClosed = false
    return window
  }
}
