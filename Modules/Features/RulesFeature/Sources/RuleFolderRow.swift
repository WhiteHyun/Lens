import AppKit
import ButtonsUI
import DesignTokens
import LensFoundation
import MotionUI
import ProxyEngine
import RuleDevicesFeature
import SidebarUI
import SwiftUI
import TooltipUI

struct RuleFolderRow<MoveMenu: View, DeviceList: View>: View {
  let folder: RuleTree.Folder
  let ruleCount: Int
  var isAgentFolder = false
  let isExpanded: Bool
  var isHeldOpen = false
  let isUnderOffFolder: Bool
  var devices: [RuleDevice]?
  var deviceChoices: RuleDeviceChoices = .init()
  let canEdit: Bool
  let canSwitch: Bool
  let canChooseDevices: Bool
  let isRenaming: Bool
  @Binding var renameText: String
  let onToggleExpanded: () -> Void
  @Binding var isEnabled: Bool
  let onBeginRename: () -> Void
  let onCommitRename: () -> Void
  let onCancelRename: () -> Void
  let onNewFolder: () -> Void
  let onChooseDevices: () -> Void
  let onExport: () -> Void
  let onDelete: () -> Void
  @ViewBuilder var moveMenu: () -> MoveMenu
  @ViewBuilder var deviceList: () -> DeviceList

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var colorScheme
  @FocusState private var isNameFocused: Bool
  @State private var didEndRename = false
  @State private var isHovered = false

  private var canRename: Bool {
    canEdit && !isAgentFolder
  }

  private var countText: Text {
    Text(ruleCount == 1 ? "1 rule" : "\(ruleCount) rules")
  }

  private var spokenDetail: Text {
    guard let devices else { return countText }
    return Text("\(countText), \(Text(verbatim: RuleDeviceBadge.title(devices, choices: deviceChoices)))")
  }

  var body: some View {
    HStack(spacing: AppLayout.Padding.sm) {
      Image(systemName: "chevron.right")
        .font(.appCaption.weight(.semibold))
        .foregroundStyle(.secondary)
        .rotationEffect(.degrees(isExpanded ? 90 : 0))
        .animation(Animation.smooth(duration: 0.28).unlessReduced(reduceMotion), value: isExpanded)
        .frame(width: 16, height: 24)
        .headerLabel()

      Image(systemName: isAgentFolder ? "sparkles" : folder.isEnabled ? "folder" : "folder.badge.minus")
        .font(.appBody)
        .foregroundStyle(.secondary)
        .frame(width: 18)
        .headerLabel()

      if isRenaming {
        nameField
      } else {
        nameButton
      }

      countText
        .font(.appCaption)
        .foregroundStyle(.tertiary)
        .monospacedDigit()
        .headerLabel()
        .background { deviceList() }

      if let devices {
        Button(action: onChooseDevices) {
          RuleDeviceBadge(devices: devices, choices: deviceChoices)
        }
        .buttonStyle(.sidebarRow)
        .allowsHitTesting(canChooseDevices)
        .focusable(false)
        .accessibilityHidden(true)
      }

      Spacer(minLength: AppLayout.Padding.sm)

      Toggle("Enable \(folder.name)", isOn: $isEnabled)
        .toggleStyle(.lensSwitch)
        .controlSize(.small)
        .labelsHidden()
        .disabled(!canSwitch)
        .lensTooltip(folder.isEnabled
          ? "Turn off every rule in this folder; each keeps its own switch"
          : "Turn this folder's rules back on")

      Menu {
        menuItems
      } label: {
        Image(systemName: "ellipsis")
          .foregroundStyle(.secondary)
          .frame(width: 24, height: 24)
          .contentShape(Rectangle())
      }
      .menuStyle(.button)
      .buttonStyle(.plain)
      .menuIndicator(.hidden)
      .fixedSize()
      .accessibilityLabel("Actions for \(folder.name)")
    }
    .padding(.horizontal, AppLayout.Padding.md)
    .padding(.vertical, AppLayout.Padding.xs)
    .background { header }
    .contentShape(Rectangle())
    .onHover { isHovered = $0 }
    .sidebarSink()
    .opacity(isUnderOffFolder ? 0.5 : 1)
    .contextMenu { menuItems }
    .accessibilityElement(children: .contain)
  }

  private var header: some View {
    Button(action: headerClicked) {
      RoundedRectangle(cornerRadius: AppLayout.CornerRadius.lg, style: .continuous)
        .fill(LensInk.color(isHovered && !isHeldOpen ? 0.025 : 0, scheme: colorScheme))
        .animation(Animation.lensHover.unlessReduced(reduceMotion), value: isHovered)
        .contentShape(Rectangle())
    }
    .buttonStyle(.sidebarRow)
    .disabled(isHeldOpen && !isRenaming)
    .accessibilityLabel(isExpanded ? "Collapse \(folder.name)" : "Expand \(folder.name)")
    .accessibilityValue(spokenDetail)
    .accessibilityHint("Rules AI clients create over MCP land here", isEnabled: isAgentFolder)
    .accessibilitySortPriority(1)
  }

  private var nameButton: some View {
    Button(action: nameClicked) {
      Text(folder.name)
        .font(.appHeadline)
        .lineLimit(1)
        .contentShape(Rectangle())
    }
    .buttonStyle(.sidebarRow)
    .disabled(isHeldOpen && !canRename)
    .focusable(false)
    .lensTooltip(verbatim: isAgentFolder ? String(localized: "Rules AI clients create over MCP land here") : folder.name)
    .accessibilityHidden(true)
  }

  private var nameField: some View {
    TextField("Folder name", text: $renameText)
      .textFieldStyle(.plain)
      .font(.appHeadline)
      .focused($isNameFocused)
      .onSubmit { endRename(keepingName: true) }
      .onExitCommand { endRename(keepingName: false) }
      .onChange(of: isNameFocused) { _, focused in
        if !focused {
          endRename(keepingName: true)
        }
      }
      .task { await nameFieldAppeared() }
  }

  @ViewBuilder
  private var menuItems: some View {
    Button("Rename") { onBeginRename() }.disabled(!canRename)
    Button("New Folder Inside") { onNewFolder() }.disabled(!canEdit)
    Button("Sent From…") { onChooseDevices() }.disabled(!canChooseDevices)
    Button("Export Folder…") { onExport() }
    if !isAgentFolder {
      moveMenu()
    }
    Divider()
    Button("Delete Folder", role: .destructive) { onDelete() }.disabled(!canEdit)
  }

  private func headerClicked() {
    if isRenaming {
      endRename(keepingName: true)
    } else {
      onToggleExpanded()
    }
  }

  private func nameClicked() {
    guard canRename, NSApp.currentEvent?.endsDoubleClick == true else { return headerClicked() }
    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction) { onToggleExpanded() }
    onBeginRename()
  }

  private func nameFieldAppeared() async {
    didEndRename = false
    await Task.yield()
    guard !Task.isCancelled else { return }
    isNameFocused = true
  }

  private func endRename(keepingName: Bool) {
    guard !didEndRename else { return }
    didEndRename = true
    if keepingName {
      onCommitRename()
    } else {
      onCancelRename()
    }
  }
}

extension View {
  fileprivate func headerLabel() -> some View {
    allowsHitTesting(false).accessibilityHidden(true)
  }
}

extension NSEvent {
  fileprivate var endsDoubleClick: Bool {
    type == .leftMouseUp && clickCount == 2
  }
}
