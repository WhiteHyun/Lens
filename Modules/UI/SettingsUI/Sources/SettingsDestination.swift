import Foundation
import LensFoundation

public nonisolated enum SettingsTab: String, CaseIterable, Hashable, Sendable {
  case general
  case capture
  case https
  case devices
  case account
  case mcp
  case privacy
  case shortcuts

  public var title: String {
    catalogText(titleResource)
  }

  public var titleResource: LocalizedStringResource {
    switch self {
    case .general: "General"
    case .capture: "Capture"
    case .https: "HTTPS"
    case .devices: "Connect a device"
    case .account: "Account & Sync"
    case .mcp: "MCP"
    case .privacy: "Privacy"
    case .shortcuts: "Shortcuts"
    }
  }

  public var systemImage: String {
    switch self {
    case .general: "gearshape"
    case .capture: "dot.radiowaves.left.and.right"
    case .https: "lock.shield"
    case .devices: "iphone"
    case .account: "person.crop.circle"
    case .mcp: "point.3.connected.trianglepath.dotted"
    case .privacy: "hand.raised"
    case .shortcuts: "command"
    }
  }
}

public nonisolated enum SettingsDestination: String, CaseIterable, Identifiable, Sendable {
  case appearance
  case alternatingRows
  case smoothScrolling
  case codeColors
  case updates
  case port
  case macTraffic
  case bodyCaptureSize
  case inspectedHosts
  case bindAddress
  case helper
  case httpsInspection
  case macCertificate
  case simulatorCertificate
  case deviceSetup
  case deviceGuides
  case exportCertificate
  case rotateCertificate
  case accountIdentity
  case sync
  case syncActivity
  case security
  case diagnostics
  case mcpServer
  case mcpTools
  case mcpRedaction
  case mcpClients
  case mcpControl
  case shareAnalytics
  case shareCrashReports
  case shortcuts = "keyboardShortcuts"

  public var id: String {
    rawValue
  }

  public var tab: SettingsTab {
    switch self {
    case .appearance, .alternatingRows, .smoothScrolling, .codeColors, .updates: .general
    case .port, .macTraffic, .bodyCaptureSize, .inspectedHosts, .bindAddress, .helper: .capture
    case .httpsInspection, .macCertificate, .simulatorCertificate, .exportCertificate, .rotateCertificate: .https
    case .deviceSetup, .deviceGuides: .devices
    case .accountIdentity, .sync, .syncActivity, .security, .diagnostics: .account
    case .mcpServer, .mcpTools, .mcpRedaction, .mcpClients, .mcpControl: .mcp
    case .shareAnalytics, .shareCrashReports: .privacy
    case .shortcuts: .shortcuts
    }
  }

  public var title: String {
    catalogText(titleResource)
  }

  public var titleResource: LocalizedStringResource {
    switch self {
    case .appearance: "Appearance"
    case .alternatingRows: "Alternate row backgrounds"
    case .smoothScrolling: "Smooth mouse wheel scrolling"
    case .codeColors: "Code colors"
    case .updates: "Automatic updates"
    case .port: "Proxy port"
    case .macTraffic: "Route this Mac's traffic"
    case .bodyCaptureSize: "Maximum body capture size"
    case .inspectedHosts: "Inspected hosts"
    case .bindAddress: "Bind address"
    case .helper: "System proxy helper"
    case .httpsInspection: "HTTPS inspection"
    case .macCertificate: "Certificate trust on this Mac"
    case .simulatorCertificate: "iOS Simulator certificate"
    case .deviceSetup: "Device proxy setup"
    case .deviceGuides: "Certificate installation guides"
    case .exportCertificate: "Export CA certificate"
    case .rotateCertificate: "Rotate certificate authority"
    case .accountIdentity: "Lens account"
    case .sync: "iCloud sync"
    case .syncActivity: "Sync activity"
    case .security: "Account security"
    case .diagnostics: "Account ID"
    case .mcpServer: "MCP server for AI clients"
    case .mcpTools: "Full MCP tool set"
    case .mcpRedaction: "Redact credentials for AI clients"
    case .mcpClients: "Connect an AI client"
    case .mcpControl: "Let AI clients change Lens"
    case .shareAnalytics: "Share anonymous usage statistics"
    case .shareCrashReports: "Share crash reports"
    case .shortcuts: "Keyboard shortcuts"
    }
  }

  private var aliases: String {
    switch self {
    case .appearance: "theme light dark system 테마 화면 모양 다크 라이트"
    case .alternatingRows: "stripe stripes striped zebra alternating shade traffic list 줄무늬 줄 행 배경 번갈아 목록 트래픽"
    case .smoothScrolling: "scroll 마우스 휠 부드러운 스크롤 스무스 스크롤링"
    case .codeColors: "color colour syntax highlighting theme Xcode JSON 코드 색 색상 구문 강조 테마 엑스코드"
    case .updates: "download install 업데이트 자동 다운로드 설치"
    case .port: "server listen 포트 프록시 서버"
    case .macTraffic: "system proxy macOS devices only 시스템 프록시 맥 트래픽 기기만 경유"
    case .bodyCaptureSize: "bytes limit response request body 크기 제한 바디 본문 캡처"
    case .inspectedHosts: "inspect decrypt include allow SSL proxying domain 검사 복호화 허용 호스트 도메인"
    case .bindAddress: "IP network bind 바인드 주소 네트워크"
    case .helper: "install uninstall approval helper 헬퍼 도우미 시스템 프록시 승인 설치"
    case .httpsInspection: "SSL TLS MITM interception 암호화 가로채기 검사 HTTPS"
    case .macCertificate: "SSL TLS CA trust install uninstall macOS 인증서 맥 신뢰 설치"
    case .simulatorCertificate: "SSL TLS CA Xcode simulator install reinstall 인증서 시뮬레이터 설치"
    case .deviceSetup: "iPhone iOS iPad Android emulator phone Wi-Fi proxy 기기 장치 아이폰 아이패드 안드로이드 에뮬레이터 연결 프록시 설정"
    case .deviceGuides: "iOS Android CA trust 인증서 안드로이드 설치 가이드"
    case .exportCertificate: "SSL TLS PEM CA 인증서 내보내기 저장"
    case .rotateCertificate: "SSL TLS CA private key security 인증서 재발급 교체 키 보안"
    case .accountIdentity: "login sign in email 계정 로그인 이메일"
    case .sync: "cloud spaces iCloud 동기화 클라우드 공간"
    case .syncActivity: "last sync status refresh 동기화 최근 상태 새로고침"
    case .security: "sign out everywhere delete reauthenticate logout 계정 삭제 로그아웃 재인증 보안"
    case .diagnostics: "UUID support diagnostics 계정 아이디 지원 진단"
    case .mcpServer: "AI agent Claude Code Codex Cursor model context protocol 에이전트 인공지능 서버"
    case .mcpTools: "AI agent tools sessions recording proxy curl websocket full core 에이전트 도구 세션 녹화 프록시"
    case .mcpRedaction: "AI agent secret token cookie authorization mask privacy 에이전트 마스킹 비밀 토큰 쿠키 개인정보"
    case .mcpClients: "AI agent Claude Code Codex Cursor VS Code setup install command 에이전트 연결 설정 명령"
    case .mcpControl: "AI agent control write rules breakpoint map local rewrite permission activity 에이전트 제어 룰 쓰기 권한 기록"
    case .shareAnalytics: "privacy analytics usage statistics telemetry amplitude anonymous 개인정보 분석 사용 통계 익명"
    case .shareCrashReports: "privacy crash report sentry hang diagnostics 개인정보 크래시 충돌 보고 진단"
    case .shortcuts: "command keyboard keys 단축키 키보드"
    }
  }

  public var keywords: [String] {
    aliases.split(separator: " ").map(String.init)
  }

  public static func matching(_ query: String, locale: Locale = .current) -> [Self] {
    let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
    guard !terms.isEmpty else { return [] }
    return allCases.filter { destination in
      let titles = [destination.titleResource, destination.tab.titleResource].flatMap { title in
        var localized = title
        localized.locale = locale
        return [catalogText(localized), title.key]
      }
      let text = "\(titles.joined(separator: " ")) \(destination.aliases)"
      let words = text.components(separatedBy: CharacterSet.alphanumerics.inverted)
      return terms.allSatisfy { term in
        if term.count <= 2, term.unicodeScalars.allSatisfy(\.isASCII) {
          return words.contains { $0.caseInsensitiveCompare(term) == .orderedSame }
        }
        return text.localizedStandardContains(term)
      }
    }
  }
}
