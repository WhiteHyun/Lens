import Foundation
import LensCoreKit
import UserNotifications

@MainActor
final class ApprovalNotifications: NSObject, UNUserNotificationCenterDelegate {
  private static let category = "lens.replay-approval"
  private static let everyTimeCategory = "lens.replay-approval.every-time"
  private static let identifier = "lens.replay-approval.pending"
  private enum Action: String {
    case once = "lens.allow-once"
    case always = "lens.allow-always"
    case deny = "lens.deny"
  }

  private let center: UNUserNotificationCenter = .current()
  private var respond: (@MainActor (MCPNetworkApproval.Answer?) -> Void)?

  override init() {
    super.init()
    center.delegate = self
    let once = UNNotificationAction(identifier: Action.once.rawValue, title: "Allow Once")
    let always = UNNotificationAction(identifier: Action.always.rawValue, title: "Always Allow")
    let deny = UNNotificationAction(identifier: Action.deny.rawValue, title: "Deny", options: [.destructive])
    center.setNotificationCategories([
      Self.category(Self.category, actions: [once, always, deny]),
      Self.category(Self.everyTimeCategory, actions: [once, deny]),
    ])
  }

  private static func category(_ identifier: String, actions: [UNNotificationAction]) -> UNNotificationCategory {
    UNNotificationCategory(
      identifier: identifier,
      actions: actions,
      intentIdentifiers: [],
      options: [.customDismissAction],
    )
  }

  func requestPermission() {
    center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
  }

  nonisolated func canAsk() async -> Bool {
    let settings = await UNUserNotificationCenter.current().notificationSettings()
    return settings.authorizationStatus == .authorized && settings.alertSetting == .enabled
  }

  var presenter: MCPNetworkApproval.Presenter {
    MCPNetworkApproval.Presenter(
      present: { [weak self] prompt, respond in
        guard let self else { return }
        self.respond = respond
        let content = UNMutableNotificationContent()
        content.title = prompt.title
        content.body = prompt.message
        content.categoryIdentifier = prompt.offersAlways ? Self.category : Self.everyTimeCategory
        content.sound = .default
        center.add(UNNotificationRequest(identifier: Self.identifier, content: content, trigger: nil))
      },
      dismiss: { [weak self] in
        self?.respond = nil
        self?.center.removeDeliveredNotifications(withIdentifiers: [Self.identifier])
        self?.center.removePendingNotificationRequests(withIdentifiers: [Self.identifier])
      },
    )
  }

  nonisolated func userNotificationCenter(
    _: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
  ) async {
    let action = response.actionIdentifier
    await MainActor.run {
      let answer: MCPNetworkApproval.Answer? =
        switch Action(rawValue: action) {
        case .once: .once
        case .always: .always
        case .deny: .deny
        case nil: action == UNNotificationDismissActionIdentifier ? .deny : nil
        }
      guard let answer else { return }
      respond?(answer)
    }
  }

  nonisolated func userNotificationCenter(
    _: UNUserNotificationCenter,
    willPresent _: UNNotification,
  ) async -> UNNotificationPresentationOptions {
    [.banner, .sound]
  }
}
