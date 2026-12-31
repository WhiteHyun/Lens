import LensPersistence
import SwiftUI
import TooltipUI

struct CaptureMetadataForm<DeviceExtra: View>: View {
  @Binding var metadata: CaptureMetadata
  let recentEnvironments: [String]
  @ViewBuilder var deviceExtra: () -> DeviceExtra

  @State private var newTag = ""

  var body: some View {
    Form {
      Section("Name") {
        TextField("Session name", text: $metadata.name)
      }

      Section("Tags") {
        tagEditor
      }

      Section("Environment") {
        environmentField
      }

      Section("Device") {
        deviceExtra()
        TextField("Device label (optional)", text: $metadata.deviceLabel)
      }

      Section("Notes") {
        TextField("Notes", text: $metadata.notes, axis: .vertical)
          .lineLimit(2 ... 4)
      }
    }
    .formStyle(.grouped)
  }

  private var tagEditor: some View {
    VStack(alignment: .leading, spacing: 8) {
      if !metadata.tags.isEmpty {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 6) {
            ForEach(metadata.tags, id: \.self) { tag in
              HStack(spacing: 4) {
                Text(tag)
                  .font(.caption)
                Button {
                  metadata.tags.removeAll { $0 == tag }
                } label: {
                  Image(systemName: "xmark.circle.fill")
                    .font(.caption2)
                }
                .buttonStyle(.plain)
                .allowsWindowActivationEvents(false)
                .foregroundStyle(.secondary)
              }
              .padding(.horizontal, 8)
              .padding(.vertical, 3)
              .background(Capsule().fill(Color.secondary.opacity(0.15)))
            }
          }
        }
      }

      HStack {
        TextField("Add tag", text: $newTag)
          .onSubmit(addTag)
        Button("Add", action: addTag)
          .allowsWindowActivationEvents(false)
          .disabled(newTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }
  }

  private func addTag() {
    let trimmed = newTag.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    if !metadata.tags.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
      metadata.tags.append(trimmed)
    }
    newTag = ""
  }

  private var environmentField: some View {
    HStack(spacing: 6) {
      TextField("Production, Staging, …", text: $metadata.environment)

      if !recentEnvironments.isEmpty {
        Menu {
          ForEach(recentEnvironments, id: \.self) { environment in
            Button(environment) { metadata.environment = environment }
          }
        } label: {
          Image(systemName: "chevron.down")
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(width: 20, height: 20)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .lensTooltip("Recent environments")
      }
    }
  }
}
