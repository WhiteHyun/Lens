import CommandBarFeature
import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import LensPersistence
import LensSync
import ProxyEngine
import SettingsFeature
import SettingsUI
import SpaceAccessClient
import SpacesFeature
import Testing
@testable import Lens

struct LocalizationTests {
  @Test
  func `app bundle carries korean`() {
    #expect(Bundle.main.localizations.contains("ko"))
  }

  @Test
  func `module keys resolve in the app catalog`() {
    var title = SettingsTab.general.titleResource
    title.locale = Locale(identifier: "ko")
    #expect(String(localized: title) == "일반")
    title.locale = Locale(identifier: "en")
    #expect(String(localized: title) == "General")
  }

  @Test
  func `settings search matches korean and english titles`() {
    let korean = Locale(identifier: "ko")
    #expect(SettingsDestination.matching("화면 모드", locale: korean) == [.appearance])
    #expect(SettingsDestination.matching("appearance", locale: korean) == [.appearance])
    #expect(SettingsDestination.matching("자동 업데이트", locale: korean) == [.updates])
    #expect(SettingsDestination.matching("automatic updates", locale: korean) == [.updates])
    #expect(SettingsDestination.matching("화면 모드", locale: Locale(identifier: "en")).isEmpty)
  }

  @Test
  func `device names are korean on screen and english for agents`() {
    let korean = Locale(identifier: "ko")
    #expect(TrafficClient(id: .thisMac).localizedName(locale: korean) == "이 Mac")
    #expect(TrafficClient(id: .thisMac).name == "This Mac")
    #expect(TrafficClient(id: .device("10.0.0.2")).localizedName(locale: korean) == "기기")
    #expect(TrafficClient(id: .unknown).localizedName(locale: korean) == "알 수 없음")
    #expect(TrafficClient(id: .device("10.0.0.2"), platform: .android).localizedName(locale: korean) == "Android")
    #expect(TrafficClient(id: .device("10.0.0.2"), platform: .apple).localizedName(locale: korean) == "Apple 기기")
    #expect(TrafficClient(id: .device("10.0.0.2"), platform: .windows).localizedName(locale: korean) == "Windows PC")
    #expect(TrafficOrigin.androidEmulator.localizedName(locale: korean) == "Android 에뮬레이터")
    #expect(TrafficOrigin.androidEmulator.displayName == "Android Emulator")
  }

  @Test
  func `commands keep their english title as a keyword`() {
    let korean = Locale(identifier: "ko")
    let start = Command(id: "proxy.start", title: "Start Proxy", kind: .action, symbol: "play.fill", locale: korean)
    #expect(start.title == "프록시 시작")
    #expect(start.keywords == ["Start Proxy"])
    #expect(CommandMatcher.score("proxy", for: start) != nil)

    let settings = Command(
      id: "settings.general",
      title: "\(SettingsTab.general.titleResource) Settings",
      kind: .settings,
      symbol: "gearshape",
      keywords: ["preferences"],
      locale: korean,
    )
    #expect(settings.title == "일반 설정")
    #expect(settings.keywords == ["preferences", "General Settings"])

    let english = Command(
      id: "proxy.start",
      title: "Start Proxy",
      kind: .action,
      symbol: "play.fill",
      locale: Locale(identifier: "en"),
    )
    #expect(english.title == "Start Proxy")
    #expect(english.keywords.isEmpty)
  }

  @Test
  func `workspace notices keep an english message for agents`() {
    let notice = WorkspaceMutationNotice.spaceUnavailable
    #expect(notice.englishMessage == "This Space is unavailable. Synchronize and try again.")
    #expect(WorkspaceMutationNotice.persistenceFailed("disk full").englishMessage.hasSuffix("disk full"))
  }

  @Test
  func `a key with a default value shows that value in english`() {
    var open = LocalizedStringResource("connection.open", defaultValue: "Open")
    open.locale = Locale(identifier: "en")
    #expect(String(localized: open) == "Open")
    open.locale = Locale(identifier: "ko")
    #expect(String(localized: open) == "열림")
  }

  @Test
  func `catalog text keeps each value and language apart`() {
    let korean = Locale(identifier: "ko")
    let english = Locale(identifier: "en")
    for count in [3, 4, 3] {
      let bytes = LocalizedStringResource("\(count) bytes")
      #expect(catalogText(bytes, in: korean) == "\(count)바이트")
      #expect(catalogText(bytes, in: english) == "\(count) bytes")
    }
    #expect(catalogText(SettingsTab.general.titleResource, in: korean) == "일반")
    #expect(catalogText(SettingsTab.general.titleResource, in: english) == "General")
  }

  @Test
  func `os words keep their own korean`() throws {
    let english = try table("en")
    let korean = try table("ko")
    let words = [
      ("ios.off", "Off", "끔"),
      ("ios.on", "On", "켬"),
      ("ios.password", "Password", "암호"),
      ("android.off", "Off", "사용 안함"),
      ("android.saved", "Saved", "저장됨"),
      ("android.privacy", "Privacy", "개인 정보 보호"),
    ]
    for (key, englishText, koreanText) in words {
      #expect(english.localizedString(forKey: key, value: nil, table: nil) == englishText)
      #expect(korean.localizedString(forKey: key, value: nil, table: nil) == koreanText)
    }
    #expect(korean.localizedString(forKey: "Off", value: nil, table: nil) == "꺼짐")
  }

  @Test
  func `stored names are english and shown in korean`() {
    let korean = Locale(identifier: "ko")
    let english = Locale(identifier: "en")

    var pause = BreakpointRule(
      name: "",
      matchPattern: "api.example.com/*",
      matchMethod: "GET",
      interceptRequest: true,
      interceptResponse: false,
    )
    pause.name = BreakpointRuleSummary.generatedName(for: pause)
    #expect(pause.name == "GET api.example.com/* → Pause request")
    #expect(BreakpointRuleSummary.displayName(for: pause, locale: korean) == "요청 일시 정지")
    #expect(BreakpointRuleSummary.displayName(for: pause, locale: english) == "Pause request")
    #expect(RuleMatchSummary.displayPatternText(nil, mode: .glob, locale: korean) == "모든 URL")
    #expect(RuleMatchSummary.displayPatternText("^a", mode: .regex, locale: korean) == "정규식: ^a")

    let rewrite = RewriteRule(name: "", matchPattern: "a.com", actions: [
      RewriteAction(type: .setStatusCode, phase: .response, statusCode: 503),
      RewriteAction(type: .addHeader, headerName: "X-Env"),
    ])
    #expect(RewriteRuleSummary.displayAction(rewrite, locale: korean) == "503 반환 외 1개")
    #expect(RewriteRuleSummary.displayAction(rewrite, locale: english) == "Return 503 + 1 more")

    let summary = "iOS Sim, macOS App +1"
    #expect(CaptureClientDigest.displaySummary(summary, locale: korean) == "iOS 시뮬레이터, macOS 앱 +1")
    #expect(CaptureClientDigest.displaySummary(summary, locale: english) == summary)
    #expect(CaptureClientDigest.displaySummary("203.0.113.7", locale: korean) == "203.0.113.7")
  }

  @Test
  func `catalog errors are korean on screen and english for agents`() {
    let korean = Locale(identifier: "ko")
    let readOnly = WorkspaceMutationError.readOnly
    #expect(
      englishDescription(of: readOnly)
        == "This shared Space is read-only. Refresh access before making shared changes."
    )
    #expect(readOnly.description(in: korean) == "이 공유 Space는 읽기 전용입니다. 공유된 내용을 바꾸려면 먼저 접근 권한을 새로 고치세요.")
    #expect(englishDescription(of: SpacePersistenceError.spaceUnavailable) == "The Space is no longer available.")
    #expect(SpacePersistenceError.spaceUnavailable.description(in: korean) == "이 Space는 더 이상 사용할 수 없습니다.")
    #expect(englishDescription(of: ProxyRuntimeAccessError.unavailable).hasPrefix("The proxy is off"))
    let stale = TeamSpaceClient.Failure.stale
    #expect(englishDescription(of: stale).hasPrefix("Someone saved a newer draft."))
    #expect(stale.description(in: korean).hasPrefix("다른 팀원이 새 초안을 저장했습니다."))

    let other = CocoaError(.fileNoSuchFile)
    #expect(englishDescription(of: other) == other.localizedDescription)
  }

  @Test
  func `catalog errors are recognised off the main actor`() async {
    let seen = await Task.detached {
      let errors: [any Error] = [
        WorkspaceMutationError.readOnly,
        SpacePersistenceError.workspaceReadOnly,
        ProxyRuntimeAccessError.unavailable,
      ]
      return (errors.map { $0 is any CatalogError }, englishDescription(of: LocaleEcho()))
    }.value
    #expect(seen.0 == [true, true, true])
    #expect(seen.1 == "en")
    #expect(LocaleEcho().localizedDescription == Locale.current.identifier)
  }

  @Test @MainActor
  func `proxy start guidance keeps the port ungrouped`() {
    let message = ProxyStartError(from: PortInUse(), port: 19090).message
    #expect(message.contains("19090"))
    #expect(!message.contains("19,090"))
  }

  @Test
  func `duplicate command and traffic status use different Korean words`() throws {
    let en = try table("en")
    let ko = try table("ko")
    #expect(en.localizedString(forKey: "collection.duplicate", value: nil, table: nil) == "Duplicate")
    #expect(ko.localizedString(forKey: "collection.duplicate", value: nil, table: nil) == "복제")
    #expect(ko.localizedString(forKey: "Duplicate", value: nil, table: nil) == "중복")
    #expect(ko.localizedString(forKey: "Reveal Current Filter", value: nil, table: nil) == "현재 필터 보기")
    #expect(ko.localizedString(forKey: "(unnamed)", value: nil, table: nil) == "(이름 없음)")
  }

  @Test @MainActor
  func `team roles keep RPC values when their labels change`() throws {
    let korean = Bundle.main.preferredLocalizations.first == "ko"
    let roles: [(TeamState.Role, String, String)] = [
      (.owner, "Owner", "소유자"),
      (.editor, "Editor", "편집자"),
      (.viewer, "Viewer", "뷰어"),
    ]
    for (role, en, ko) in roles {
      #expect(role.rawValue == en.lowercased())
      #expect(role.displayName == (korean ? ko : en))
    }
    let denied = try #require(TeamSpaceClient.Failure.denied.errorDescription)
    #expect(denied.hasPrefix(korean ? "이 계정" : "This account"))
  }

  @Test
  func `typed store errors survive the core connection and keep English for MCP`() throws {
    let ko = Locale(identifier: "ko")
    let errors: [any CatalogError] = [
      CollectionsError.requestNeedsCollection,
      RequestEnvironmentError.nameInUse("Stage"),
      RequestVariableError.invalidName("a b"),
      TrafficVariableSourceError.incompleteSource("token"),
      CollectionHeaderError.reservedName("Host"),
      RulePersistenceError.ruleFolderUnavailable,
      StoreUnavailable.incompleteSnapshot,
    ]
    for error in errors {
      let data = try JSONEncoder().encode(StoreFailure(error))
      let received = try #require(JSONDecoder().decode(StoreFailure.self, from: data).error as? any CatalogError)
      let korean = received.description(in: ko)
      #expect(korean == error.description(in: ko))
      #expect(korean.range(of: "[가-힣]", options: .regularExpression) != nil)
      #expect(englishDescription(of: received) == englishDescription(of: error))
      #expect(englishDescription(of: received).range(of: "[가-힣]", options: .regularExpression) == nil)
    }
    let failure = RulePersistenceError.ruleFolderUnavailable
    #expect(WorkspaceMutationNotice.persistenceFailure(failure).englishMessage.hasSuffix(englishDescription(of: failure)))
    #expect(TeamDocument.Issue.invalidJSON("My Rule").description(in: ko).contains("“My Rule” 규칙"))
  }

  @Test
  func `sync and sharing errors arrive in the language of the app`() throws {
    let issue = PersonalSyncConfigurationError.syncDisabled
    let ko = Locale(identifier: "ko")
    let reason = issue.description(in: ko)
    #expect(reason == "먼저 개인 Space 동기화를 켜세요.")
    let english = englishDescription(of: issue)
    let settlement = WorkspaceMutationSettlement.pending(reason, english: english)
    #expect(settlement.pendingMessage(in: ko)?.hasSuffix(reason) == true)
    #expect(WorkspaceMutationNotice.pending(settlement)?.englishMessage.hasSuffix("Turn on Personal Space sync first.") == true)

    let data = try JSONEncoder().encode(CoreFailure(issue))
    let reply = try JSONDecoder().decode(CoreFailure.self, from: data)
    #expect(reply.errorDescription == issue.localizedDescription)
  }

  private func table(_ language: String) throws -> Bundle {
    let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"))
    return try #require(Bundle(path: path))
  }
}

private nonisolated struct LocaleEcho: CatalogError {
  func description(in locale: Locale) -> String {
    locale.identifier
  }
}

private nonisolated struct PortInUse: Error, CustomStringConvertible {
  var description: String {
    "bind(descriptor:ptr:bytes:): Address already in use (errno: 48) EADDRINUSE"
  }
}
