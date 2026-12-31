import ButtonsUI
import DesignTokens
import SwiftUI
import VariableFieldUI

struct EditableHeadersView: View {
  @Binding var headers: [EditableHeader]
  let changes: HeaderChanges
  let onAdd: () -> Void
  let onRemove: (IndexSet) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 0) {
        Text("")
          .frame(width: 30)
        Text("Name")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, alignment: .leading)
        Text("Value")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, alignment: .leading)
        Text("")
          .frame(width: 30)
      }
      .padding(.horizontal, 8)
      .padding(.vertical, 4)

      Divider()

      ScrollView {
        LazyVStack(spacing: 0) {
          ForEach($headers) { $header in
            HStack(spacing: 4) {
              Toggle("Include Header", isOn: $header.isEnabled)
                .toggleStyle(.lensCheckbox)
                .labelsHidden()
                .frame(width: 30)

              TextField("Header name", text: $header.name)
                .textFieldStyle(.plain)
                .font(.system(.body, design: .monospaced))
                .opacity(header.isEnabled ? 1 : 0.5)
                .struck(changes.struck.contains(header.id) ? header.name : nil)

              TextField("Value", text: $header.value)
                .textFieldStyle(.plain)
                .font(.system(.body, design: .monospaced))
                .opacity(header.isEnabled ? 1 : 0.5)
                .struck(changes.struck.contains(header.id) ? header.value : nil)

              RemoveRowButton("Remove Header") {
                if let index = headers.firstIndex(where: { $0.id == header.id }) {
                  onRemove(IndexSet(integer: index))
                }
              }
              .frame(width: 30)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)

            Divider()
          }
        }
      }

      HStack {
        Button {
          onAdd()
        } label: {
          Label("Add Header", systemImage: "plus")
            .font(.caption)
        }
        .buttonStyle(.borderless)
        .fixedSize()
        Spacer()
        if !changes.added.isEmpty {
          Text("Also sent: \(changes.added.joined(separator: " · "))")
            .font(.appCaption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
      }
      .padding(8)
    }
  }
}

extension View {
  fileprivate func struck(_ text: String?) -> some View {
    foregroundStyle(text == nil ? .primary : .tertiary)
      .overlay(alignment: .leading) {
        if let text {
          Text(text)
            .font(.system(.body, design: .monospaced))
            .lineLimit(1)
            .foregroundStyle(.clear)
            .strikethrough(color: .secondary)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
      }
      .accessibilityHint(text == nil ? Text(verbatim: "") : Text("Not sent"))
  }
}
