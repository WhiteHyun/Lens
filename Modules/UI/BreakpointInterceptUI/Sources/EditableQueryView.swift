import ButtonsUI
import LensFoundation
import SwiftUI
import VariableFieldUI

struct EditableQueryView: View {
  @Binding var address: HeldAddress

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 0) {
        Text("")
          .frame(width: 30)
        Text("Key")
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
          ForEach($address.rows) { $param in
            HStack(spacing: 4) {
              Toggle("Include Parameter", isOn: $param.enabled)
                .toggleStyle(.lensCheckbox)
                .labelsHidden()
                .frame(width: 30)

              TextField("Key", text: $param.key)
                .textFieldStyle(.plain)
                .font(.system(.body, design: .monospaced))
                .opacity(param.enabled ? 1 : 0.5)

              TextField("Value", text: $param.value)
                .textFieldStyle(.plain)
                .font(.system(.body, design: .monospaced))
                .opacity(param.enabled ? 1 : 0.5)

              RemoveRowButton("Remove Parameter") {
                address.rows.removeAll { $0.id == param.id }
              }
              .frame(width: 30)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)

            Divider()
          }
        }
      }

      if address.rows.isEmpty {
        Text("No query parameters")
          .foregroundStyle(.secondary)
          .italic()
          .frame(maxWidth: .infinity)
          .padding()
      }

      HStack {
        Button {
          address.appendRow()
        } label: {
          Label("Add Parameter", systemImage: "plus")
            .font(.caption)
        }
        .buttonStyle(.borderless)
        Spacer()
      }
      .padding(8)
    }
  }
}

struct ReadOnlyQueryView: View {
  let queryParams: [URLQueryItem]

  var body: some View {
    if queryParams.isEmpty {
      Text("No query parameters")
        .foregroundStyle(.secondary)
        .italic()
        .frame(maxWidth: .infinity, alignment: .center)
        .padding()
    } else {
      ScrollView {
        Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 6) {
          ForEach(Array(queryParams.enumerated()), id: \.offset) { _, item in
            GridRow {
              Text(item.name)
                .font(.system(.body, design: .monospaced))
                .fontWeight(.bold)
                .textSelection(.enabled)
                .gridColumnAlignment(.trailing)

              Text(item.value ?? "")
                .font(.system(.body, design: .monospaced))
                .textSelection(.enabled)
                .gridColumnAlignment(.leading)
            }
          }
        }
        .padding()
      }
    }
  }
}
