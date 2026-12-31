import SettingsUI
import SwiftUI

public struct ShortcutsSettingsView: View {
  let commands: [Command]

  public init(commands: [Command]) {
    self.commands = commands
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: 24) {
      ForEach(ShortcutList.groups(commands: commands), id: \.title) { group in
        SettingsSection(verbatimTitle: group.title) {
          ForEach(group.items, id: \.keys) { item in
            HStack {
              Text(item.action)
              Spacer()
              Text(item.keys)
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(.secondary)
            }
          }
        }
      }
    }
    .settingsAnchor(.shortcuts)
  }
}
