import AppFeature
import ButtonsUI
import ComposableArchitecture
import DesignTokens
import LensCoreKit
import LensFoundation
import ProxyEngine
import SettingsFeature
import SettingsUI
import SwiftUI
import TooltipUI

struct ChatApprovalCard: View {
  @Environment(AppState.self) private var appState
  @Environment(\.openSettings) private var openSettings
  let chat: TrafficChat
  let action: ChatProposal
  let mcp: MCPController
  @State private var preview = false

  private var organizationRefusal: String? {
    action.refusal(by: mcp)
  }

  private var refusal: String? {
    if let organizationRefusal {
      return organizationRefusal
    }
    if action.space != appState.activeSpaceId || mcp.toolbox == nil {
      return String(localized: "The Space changed or Lens isn't ready yet. Nothing was run.")
    }
    if let target = action.permission?.target {
      guard let current = appState.trafficMirror.transaction(byId: target.id), target.matches(current) else {
        return String(localized: "The attached request is no longer available.")
      }
    }
    return nil
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 8) {
        Image(systemName: action.intent == .mockOnce ? "square.3.layers.3d" : "slider.horizontal.3")
          .foregroundStyle(action.intent == .mockOnce ? Color.purple : Color.secondary)
        Text(verbatim: action.intent == .mockOnce ? String(localized: "Map Local · One-time mock") : action.title)
          .font(.appHeadline)
        Spacer(minLength: 0)
        HStack(spacing: 4) {
          if organizationRefusal == nil {
            Circle().fill(.orange).frame(width: 6, height: 6)
          }
          Text(organizationRefusal == nil ? "Awaiting approval" : "Not Available")
            .font(.appCaption).foregroundStyle(.secondary)
        }
        .fixedSize()
      }
      if let target = action.permission?.target {
        Button { preview = true } label: { ChatRoute(target: target, includeNumber: false) }
          .buttonStyle(.plain)
          .clipShape(RoundedRectangle(cornerRadius: 8))
          .lensTooltip("Preview URL and response")
          .accessibilityIdentifier("previewChatMock")
          .popover(isPresented: $preview) { ChatMockPreview(target: target) }
        Text("The full URL and response body of #\(target.number) will be saved in this Space.")
          .fixedSize(horizontal: false, vertical: true)
          .foregroundStyle(.secondary)
      } else {
        Text(verbatim: action.explanation).fixedSize(horizontal: false, vertical: true)
      }
      if let refusal {
        Text(verbatim: refusal).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 8) { options }
        VStack(alignment: .leading, spacing: 8) { options }
      }
      if action.permission != nil, organizationRefusal == nil {
        HStack(alignment: .top, spacing: 5) {
          Image(systemName: "checkmark.shield")
          Text("Always allow applies only to one-time mocks for this method and exact URL in this chat.")
            .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(.secondary)
        .font(.appCaption)
      }
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.1)))
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("chatApproval")
  }

  @ViewBuilder
  private var options: some View {
    if organizationRefusal == nil {
      approvals
    } else {
      Button("Open MCP Settings", action: openMCPSettingsButtonTapped)
        .buttonStyle(.lensQuiet)
        .fixedSize()
        .accessibilityIdentifier("openMCPSettings")
    }
    Button("Cancel") { chat.decline() }
      .buttonStyle(.plain)
      .allowsWindowActivationEvents(false)
      .foregroundStyle(.secondary)
      .padding(.horizontal, 4)
      .fixedSize()
      .accessibilityIdentifier("declineChatAction")
  }

  @ViewBuilder
  private var approvals: some View {
    Button("Approve once") { chat.approve(action.id, execute: appState.executeChatProposal) }
      .buttonStyle(.lensPrimary)
      .allowsWindowActivationEvents(false)
      .fixedSize()
      .disabled(refusal != nil)
      .accessibilityIdentifier("approveChatAction")
    if action.permission != nil {
      Button("Always allow in this chat") {
        chat.approve(action.id, continuing: true, execute: appState.executeChatProposal)
      }
      .buttonStyle(.lensQuiet)
      .allowsWindowActivationEvents(false)
      .fixedSize()
      .disabled(refusal != nil)
      .accessibilityIdentifier("allowChatMock")
    }
  }

  private func openMCPSettingsButtonTapped() {
    appState.appStore.send(.settings(.select(.mcp)))
    openSettings()
  }
}

private struct ChatMockPreview: View {
  @Environment(AppState.self) private var appState
  let target: ChatAttachment
  @State private var bodyText: String?
  @State private var loaded = false

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("One-time mock preview").font(.headline)
      ChatFullURL(target: target)
      Text("The first matching request receives this response. The rule then turns off.")
        .font(.appBody).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      if let bodyText {
        ScrollView {
          Text(verbatim: bodyText).font(.appMono).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 180)
      } else if loaded {
        Text("Response preview unavailable.").foregroundStyle(.secondary)
      } else {
        ProgressView().controlSize(.small)
      }
    }
    .padding(16)
    .frame(width: 370)
    .task(id: target.id) {
      defer { loaded = true }
      guard let bodies = await appState.core.bodies(for: target.id), !Task.isCancelled else { return }
      let row = HttpTransaction(copying: bodies)
      guard target.matches(row), let text = MapLocalRule(replaying: row).responseBody else { return }
      bodyText = text.isEmpty
        ? String(localized: "Empty response body")
        : String(text.prefix(4096)) + (text.count > 4096 ? "…" : "")
    }
  }
}

private struct ChatFullURL: View {
  let target: ChatAttachment

  var body: some View {
    ViewThatFits(in: .vertical) {
      fullURL
      ScrollView { fullURL }
    }
    .frame(maxHeight: 104, alignment: .topLeading)
  }

  private var fullURL: some View {
    Text(verbatim: "\(target.method) \(target.url.absoluteString)").font(.appMono)
      .fixedSize(horizontal: false, vertical: true)
      .textSelection(.enabled)
  }
}

struct ChatPermissionBar: View {
  @State private var showsScope = false
  let chat: TrafficChat
  let permission: ChatMockPermission

  var body: some View {
    HStack(spacing: 6) {
      Button { showsScope = true } label: {
        HStack(spacing: 6) {
          Label("Auto-approve one-time mocks", systemImage: "checkmark.shield")
            .font(.appCaption.weight(.medium)).foregroundStyle(.tint)
          Text(verbatim: "\(permission.target.method) \(permission.target.route)")
            .font(.appMonoSmall).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            .frame(maxWidth: .infinity, alignment: .leading)
          Image(systemName: "info.circle").font(.appCaption).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("chatPermissionScope")
      .popover(isPresented: $showsScope) {
        VStack(alignment: .leading, spacing: 12) {
          Label("Auto-approve one-time mocks", systemImage: "checkmark.shield").font(.appHeadline)
          ChatFullURL(target: permission.target)
          Text("Always allow applies only to one-time mocks for this method and exact URL in this chat.")
          Text("Switching or closing chats ends this permission. Revoking it keeps existing rules.")
            .foregroundStyle(.secondary)
          Button("Revoke") { showsScope = false; chat.revoke() }.buttonStyle(.lensQuiet)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .frame(width: 350)
      }
      Button("Revoke") { chat.revoke() }
        .buttonStyle(.plain)
        .allowsWindowActivationEvents(false)
        .font(.appCaption.weight(.medium))
        .fixedSize()
        .accessibilityIdentifier("revokeChatPermission")
    }
    .padding(.horizontal, 4)
  }
}
