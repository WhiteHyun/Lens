import Foundation
import Testing
@testable import WhatsNewUI

struct AppVersionTests {
  @Test
  func `versions compare number by number, not as text`() throws {
    #expect(try #require(AppVersion("1.10.0")) > #require(AppVersion("1.9.2")))
    #expect(try #require(AppVersion("2.0")) > #require(AppVersion("1.99.99")))
    #expect(try #require(AppVersion("1.6.1")) > #require(AppVersion("1.6")))
  }

  @Test
  func `a missing number is a zero`() {
    #expect(AppVersion("1.6") == AppVersion("1.6.0"))
    #expect(AppVersion("1.6") == AppVersion(1, 6))
    #expect(AppVersion("1") == AppVersion(1, 0, 0))
  }

  @Test
  func `anything but numbers between dots is unreadable`() {
    for text in ["", "1.6 beta", "1..2", "1.6.", ".1", "v1.6", "1.-6", "١.٦"] {
      #expect(AppVersion(text) == nil, "\(text)")
    }
    #expect(AppVersion(" 1.6.0 ") == AppVersion(1, 6))
  }

  @Test
  func `a title drops a trailing zero and keeps two numbers`() {
    #expect(AppVersion(1, 6).displayString == "1.6")
    #expect(AppVersion(1, 6, 1).displayString == "1.6.1")
    #expect(AppVersion(2, 0).displayString == "2.0")
    #expect(AppVersion("1.10.0")?.displayString == "1.10")
  }
}

struct WhatsNewScheduleTests {
  private let releases = [
    WhatsNewRelease(version: AppVersion(1, 6), items: [item("search")]),
    WhatsNewRelease(version: AppVersion(1, 4), items: [item("toasts")]),
  ]

  @Test
  func `a new install records the version without showing anything`() {
    let decision = WhatsNewSchedule.launchDecision(
      lastSeen: nil,
      wasSetUpBeforeLaunch: false,
      currentVersion: "1.6.0",
      releases: releases,
    )
    #expect(decision == .record("1.6.0"))
  }

  @Test
  func `a Mac that never finished onboarding records quietly even with an old record`() {
    let decision = WhatsNewSchedule.launchDecision(
      lastSeen: "1.5.1",
      wasSetUpBeforeLaunch: false,
      currentVersion: "1.6.0",
      releases: releases,
    )
    #expect(decision == .record("1.6.0"))
  }

  @Test
  func `a Mac back on an older Lens before finishing onboarding keeps its newer record`() {
    let decision = WhatsNewSchedule.launchDecision(
      lastSeen: "1.7.0",
      wasSetUpBeforeLaunch: false,
      currentVersion: "1.6.0",
      releases: releases,
    )
    #expect(decision == .nothing)
  }

  @Test
  func `an update from a Lens older than What's New shows the running version's news`() {
    let decision = WhatsNewSchedule.launchDecision(
      lastSeen: nil,
      wasSetUpBeforeLaunch: true,
      currentVersion: "1.6.0",
      releases: releases,
    )
    #expect(decision == .show(AppVersion(1, 6)))
  }

  @Test
  func `an update to a version with news shows it`() {
    let decision = WhatsNewSchedule.launchDecision(
      lastSeen: "1.5.1",
      wasSetUpBeforeLaunch: true,
      currentVersion: "1.6.0",
      releases: releases,
    )
    #expect(decision == .show(AppVersion(1, 6)))
  }

  @Test
  func `a patch with no news records the version quietly`() {
    let decision = WhatsNewSchedule.launchDecision(
      lastSeen: "1.6.0",
      wasSetUpBeforeLaunch: true,
      currentVersion: "1.6.1",
      releases: releases,
    )
    #expect(decision == .record("1.6.1"))
  }

  @Test
  func `skipping the version with news still shows it`() {
    let decision = WhatsNewSchedule.launchDecision(
      lastSeen: "1.5.1",
      wasSetUpBeforeLaunch: true,
      currentVersion: "1.6.1",
      releases: releases,
    )
    #expect(decision == .show(AppVersion(1, 6)))
  }

  @Test
  func `skipping several versions with news shows the newest`() {
    let decision = WhatsNewSchedule.launchDecision(
      lastSeen: "1.3.0",
      wasSetUpBeforeLaunch: true,
      currentVersion: "1.7.0",
      releases: releases,
    )
    #expect(decision == .show(AppVersion(1, 6)))
  }

  @Test
  func `news for a version newer than the running one waits for it`() {
    let decision = WhatsNewSchedule.launchDecision(
      lastSeen: "1.5.0",
      wasSetUpBeforeLaunch: true,
      currentVersion: "1.5.1",
      releases: releases,
    )
    #expect(decision == .record("1.5.1"))
  }

  @Test
  func `the same version shows nothing again`() {
    let decision = WhatsNewSchedule.launchDecision(
      lastSeen: "1.6.0",
      wasSetUpBeforeLaunch: true,
      currentVersion: "1.6",
      releases: releases,
    )
    #expect(decision == .nothing)
  }

  @Test
  func `going back to an older Lens keeps the newer record`() {
    let decision = WhatsNewSchedule.launchDecision(
      lastSeen: "1.7.0",
      wasSetUpBeforeLaunch: true,
      currentVersion: "1.6.0",
      releases: releases,
    )
    #expect(decision == .nothing)
  }

  @Test
  func `an unreadable running version does nothing, not even record`() {
    let decision = WhatsNewSchedule.launchDecision(
      lastSeen: "1.5.1",
      wasSetUpBeforeLaunch: true,
      currentVersion: "1.6 beta",
      releases: releases,
    )
    #expect(decision == .nothing)
  }

  @Test
  func `an unreadable record counts as none`() {
    let setUp = WhatsNewSchedule.launchDecision(
      lastSeen: "garbage",
      wasSetUpBeforeLaunch: true,
      currentVersion: "1.6.0",
      releases: releases,
    )
    #expect(setUp == .show(AppVersion(1, 6)))
    let fresh = WhatsNewSchedule.launchDecision(
      lastSeen: "garbage",
      wasSetUpBeforeLaunch: false,
      currentVersion: "1.6.0",
      releases: releases,
    )
    #expect(fresh == .record("1.6.0"))
  }

  @Test
  func `Help opens the newest news up to the running version, seen or not`() {
    #expect(WhatsNewSchedule.latestRelease(upTo: "1.6.1", in: releases)?.version == AppVersion(1, 6))
    #expect(WhatsNewSchedule.latestRelease(upTo: "1.5.1", in: releases)?.version == AppVersion(1, 4))
    #expect(WhatsNewSchedule.latestRelease(upTo: "1.3.0", in: releases) == nil)
    #expect(WhatsNewSchedule.latestRelease(upTo: "1.6 beta", in: releases) == nil)
  }
}

struct WhatsNewReleasesTests {
  @Test
  func `upgrading from 1_14 introduces rules and traffic for each simulator and the chat pane once`() {
    func decision(after version: String) -> WhatsNewLaunchDecision {
      WhatsNewSchedule.launchDecision(
        lastSeen: version,
        wasSetUpBeforeLaunch: true,
        currentVersion: "1.15.0",
        releases: WhatsNewReleases.all,
      )
    }
    #expect(decision(after: "1.14.0") == .show(AppVersion(1, 15)))
    #expect(decision(after: "1.15.0") == .nothing)
    let release = WhatsNewSchedule.latestRelease(upTo: "1.15.0", in: WhatsNewReleases.all)
    #expect(release?.items.map(\.id) == ["rules-per-simulator", "traffic-per-simulator", "chat-motion"])
    #expect(release?.items.map(\.destination) == [.rules, .traffic, .traffic])
  }

  @Test
  func `upgrading from 1_13 introduces OAuth tokens, undoing deletes and failure reasons once`() {
    func decision(after version: String) -> WhatsNewLaunchDecision {
      WhatsNewSchedule.launchDecision(
        lastSeen: version,
        wasSetUpBeforeLaunch: true,
        currentVersion: "1.14.0",
        releases: WhatsNewReleases.all,
      )
    }
    #expect(decision(after: "1.13.0") == .show(AppVersion(1, 14)))
    #expect(decision(after: "1.14.0") == .nothing)
    let release = WhatsNewSchedule.latestRelease(upTo: "1.14.0", in: WhatsNewReleases.all)
    #expect(release?.items.map(\.id) == ["oauth-tokens", "undo-deletes", "failure-reasons"])
    #expect(release?.items.map(\.destination) == [.collections, .rules, .traffic])
  }

  @Test
  func `upgrading from 1_12 introduces the sidebar, keeping your place and compressed bodies once`() {
    func decision(after version: String) -> WhatsNewLaunchDecision {
      WhatsNewSchedule.launchDecision(
        lastSeen: version,
        wasSetUpBeforeLaunch: true,
        currentVersion: "1.13.0",
        releases: WhatsNewReleases.all,
      )
    }
    #expect(decision(after: "1.12.0") == .show(AppVersion(1, 13)))
    #expect(decision(after: "1.13.0") == .nothing)
    let release = WhatsNewSchedule.latestRelease(upTo: "1.13.0", in: WhatsNewReleases.all)
    #expect(release?.items.map(\.id) == ["sidebar-tiles", "keep-your-place", "edit-compressed-bodies"])
    #expect(release?.items.map(\.destination) == [nil, .traffic, .rules])
  }

  @Test
  func `upgrading from 1_11 introduces batch saves, comparisons and tab renaming once`() {
    func decision(after version: String) -> WhatsNewLaunchDecision {
      WhatsNewSchedule.launchDecision(
        lastSeen: version,
        wasSetUpBeforeLaunch: true,
        currentVersion: "1.12.0",
        releases: WhatsNewReleases.all,
      )
    }
    #expect(decision(after: "1.11.0") == .show(AppVersion(1, 12)))
    #expect(decision(after: "1.12.0") == .nothing)
    let release = WhatsNewSchedule.latestRelease(upTo: "1.12.0", in: WhatsNewReleases.all)
    #expect(release?.items.map(\.id) == ["drag-traffic-to-collections", "compare-in-peek", "rename-request-tab"])
    #expect(release?.items.compactMap(\.destination) == [.traffic, .traffic, .collections])
  }

  @Test
  func `upgrading from 1_10 introduces chat, one-time mocks and markers once`() {
    func decision(after version: String) -> WhatsNewLaunchDecision {
      WhatsNewSchedule.launchDecision(
        lastSeen: version,
        wasSetUpBeforeLaunch: true,
        currentVersion: "1.11.0",
        releases: WhatsNewReleases.all,
      )
    }
    #expect(decision(after: "1.10.0") == .show(AppVersion(1, 11)))
    #expect(decision(after: "1.11.0") == .nothing)
    let release = WhatsNewSchedule.latestRelease(upTo: "1.11.0", in: WhatsNewReleases.all)
    #expect(release?.items.map(\.id) == ["traffic-chat", "chat-mock-once", "move-traffic-markers"])
    #expect(release?.items.allSatisfy { $0.destination == .traffic } == true)
  }

  @Test
  func `upgrading from 1_9_1 introduces team saves and local switches once`() {
    func decision(after version: String) -> WhatsNewLaunchDecision {
      WhatsNewSchedule.launchDecision(
        lastSeen: version,
        wasSetUpBeforeLaunch: true,
        currentVersion: "1.10.0",
        releases: WhatsNewReleases.all,
      )
    }
    #expect(decision(after: "1.9.1") == .show(AppVersion(1, 10)))
    #expect(decision(after: "1.10.0") == .nothing)
    let release = WhatsNewSchedule.latestRelease(upTo: "1.10.0", in: WhatsNewReleases.all)
    #expect(release?.items.compactMap(\.destination) == [.collections, .rules])
  }

  @Test
  func `upgrading from 1_8 shows Traffic tools once and keeps the previous release available`() {
    func decision(after version: String) -> WhatsNewLaunchDecision {
      WhatsNewSchedule.launchDecision(
        lastSeen: version,
        wasSetUpBeforeLaunch: true,
        currentVersion: "1.9.0",
        releases: WhatsNewReleases.all,
      )
    }
    #expect(decision(after: "1.8.0") == .show(AppVersion(1, 9)))
    #expect(decision(after: "1.9.0") == .nothing)
    let release = WhatsNewSchedule.latestRelease(upTo: "1.9.0", in: WhatsNewReleases.all)
    #expect(release?.items.map(\.id) == ["peek-traffic", "watch-json", "mark-traffic"])
    #expect(release?.items.allSatisfy { $0.destination == .traffic } == true)
    #expect(WhatsNewSchedule.latestRelease(upTo: "1.8.0", in: WhatsNewReleases.all)?.version == AppVersion(1, 8))
  }

  @Test
  func `users upgrading from 1_7_2 see the team release once`() {
    func decision(after version: String) -> WhatsNewLaunchDecision {
      WhatsNewSchedule.launchDecision(
        lastSeen: version,
        wasSetUpBeforeLaunch: true,
        currentVersion: "1.8.0",
        releases: WhatsNewReleases.all,
      )
    }
    #expect(decision(after: "1.7.2") == .show(AppVersion(1, 8)))
    #expect(decision(after: "1.8.0") == .nothing)
  }

  @Test
  func `every release has its own version and one to three features`() {
    let versions = WhatsNewReleases.all.map(\.version)
    #expect(Set(versions).count == versions.count)
    for release in WhatsNewReleases.all {
      #expect((1 ... 3).contains(release.items.count), "\(release.version)")
      #expect(Set(release.items.map(\.id)).count == release.items.count, "\(release.version)")
    }
  }

  @Test
  func `All Release Notes opens the website's release notes page`() {
    #expect(WhatsNewReleases.releaseNotesURL?.absoluteString == "https://lens.whitehyun.com/releases/")
  }
}

struct WhatsNewGateTests {
  @Test
  func `a shown, active window with nothing over it lets What's New show`() {
    #expect(gate().canPresent)
  }

  @Test
  func `What's New waits while onboarding is up`() {
    let blocked = gate(isOnboardingPresented: true, isMainWindowShown: false)
    #expect(blocked.blocker == .onboarding)
  }

  @Test
  func `What's New waits for the window and for Lens to come forward`() {
    #expect(gate(isMainWindowShown: false).blocker == .windowNotShown)
    #expect(gate(isAppActive: false).blocker == .appInactive)
  }

  @Test
  func `What's New waits for whatever covers the window`() {
    #expect(gate(isDialogPresented: true).blocker == .dialog)
    #expect(gate(hasSheet: true).blocker == .sheet)
    #expect(gate(isOverlayPresented: true).blocker == .overlay)
  }

  @Test
  func `the privacy notice goes first`() {
    let blocked = gate(isDialogPresented: true, isPrivacyNoticePending: true)
    #expect(blocked.blocker == .privacyNotice)
  }
}

private func item(_ id: String) -> WhatsNewRelease.Item {
  WhatsNewRelease.Item(id: id, symbol: "star", title: "Title", message: "Message")
}

private func gate(
  isOnboardingPresented: Bool = false,
  isMainWindowShown: Bool = true,
  isAppActive: Bool = true,
  isDialogPresented: Bool = false,
  hasSheet: Bool = false,
  isOverlayPresented: Bool = false,
  isPrivacyNoticePending: Bool = false,
) -> WhatsNewGate {
  WhatsNewGate(
    isOnboardingPresented: isOnboardingPresented,
    isMainWindowShown: isMainWindowShown,
    isAppActive: isAppActive,
    isDialogPresented: isDialogPresented,
    hasSheet: hasSheet,
    isOverlayPresented: isOverlayPresented,
    isPrivacyNoticePending: isPrivacyNoticePending,
  )
}
