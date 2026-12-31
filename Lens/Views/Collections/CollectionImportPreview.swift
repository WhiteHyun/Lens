import AlertUI
import ButtonsUI
import LensFoundation
import MethodBadgeUI
import SwiftUI
import WorkspaceStoreClient

struct CollectionImportPreview: View {
  @Binding var selection: CollectionImportSelection
  let refreshed: Bool
  let cancel: () -> Void
  let approve: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 12) {
        Text(verbatim: selection.file.confirmationTitle)
          .font(.system(size: 18, weight: .semibold))
        if refreshed {
          Text("Collections changed. Review the updated selection before importing.")
            .font(.system(size: 13, weight: .medium))
        }
        if !selection.groups.isEmpty {
          controls
        }
      }
      .padding(.horizontal, 24)
      .padding(.top, 26)
      .padding(.bottom, 14)

      Divider()
      if !selection.groups.isEmpty {
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 8) {
            ForEach(selection.groups) { group in
              Text(verbatim: group.path.joined(separator: " / "))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.top, 8)
              ForEach(group.requests) { request in
                row(request)
              }
            }
          }
          .padding(.horizontal, 24)
          .padding(.bottom, 14)
        }
        .frame(minHeight: 80, idealHeight: 280, maxHeight: 320)
        Divider()
      }

      VStack(alignment: .leading, spacing: 10) {
        if let name = selection.environment {
          Toggle(isOn: $selection.includeEnvironment) {
            HStack {
              Text("Variables (\(selection.file.plan.values.count))")
              Text(verbatim: name).lineLimit(1).truncationMode(.middle)
              if selection.isEnvironmentCopy {
                Text("Import as copy").foregroundStyle(.secondary)
              }
            }
          }
          .accessibilityIdentifier("collectionImportEnvironment")
        }
        Text(verbatim: selection.file.summary)
          .font(.system(size: 12))
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 12) {
          Spacer()
          Button("Cancel", action: cancel)
            .lensDialogButton(role: .secondary, shortcut: .cancel)
          Button("Import", action: approve)
            .lensDialogButton(role: .primary, shortcut: .return)
            .disabled(!selection.canImport)
            .accessibilityIdentifier("collectionImportApprove")
        }
      }
      .padding(.horizontal, 24)
      .padding(.vertical, 16)
    }
    .toggleStyle(.lensCheckbox)
    .font(.system(size: 13))
    .lensDialogPanel(width: 720)
  }

  private var controls: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 12) {
        Text("Selected \(selection.selected.count) of \(selection.file.count) requests")
          .monospacedDigit()
          .accessibilityIdentifier("collectionImportCount")
        Spacer()
        if !selection.matches.isEmpty {
          Button("New Only") { selection.selected = selection.newIDs }
            .disabled(selection.selected == selection.newIDs)
        }
        Button("Select All") { selection.selected = selection.newIDs.union(selection.matches.keys) }
          .disabled(selection.selected.count == selection.file.count)
        Button("Select None") {
          selection.selected.removeAll()
          selection.includeEnvironment = false
        }
        .disabled(!selection.canImport)
        .accessibilityIdentifier("collectionImportSelectNone")
      }
      .buttonStyle(.link)
      if !selection.matches.isEmpty {
        Text("Same folder, name, method and URL count as a match, even if the body differs. Select a match to keep both.")
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .font(.system(size: 12))
  }

  private func row(_ request: RepeatableRequest) -> some View {
    let checked = selection.selected.contains(request.id)
    return Toggle(isOn: Binding(
      get: { selection.selected.contains(request.id) },
      set: { enabled in
        if enabled {
          selection.selected.insert(request.id)
        } else {
          selection.selected.remove(request.id)
          if selection.selected.isEmpty {
            selection.includeEnvironment = false
          }
        }
      },
    )) {
      HStack(spacing: 8) {
        MethodBadge(method: request.method)
        Text(verbatim: request.name).lineLimit(1).truncationMode(.middle)
        Spacer()
        if let match = selection.matches[request.id] {
          Group {
            if checked {
              Text("Import as copy")
            } else if match == .saved {
              Text("Already saved")
            } else {
              Text("Repeated in file")
            }
          }
          .font(.system(size: 12))
          .foregroundStyle(.secondary)
        }
      }
      .contentShape(Rectangle())
    }
    .accessibilityIdentifier("collectionImportRequest")
  }
}
