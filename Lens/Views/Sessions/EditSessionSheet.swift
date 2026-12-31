import LensDatabase
import LensFoundation
import LensPersistence
import SessionsFeature
import SwiftUI

struct EditSessionSheet: View {
  let run: CaptureRunSummary
  let digest: CaptureRunDigest?
  let recentEnvironments: [String]
  var onSave: (CaptureMetadata) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var metadata: CaptureMetadata

  init(
    run: CaptureRunSummary,
    digest: CaptureRunDigest?,
    recentEnvironments: [String],
    onSave: @escaping (CaptureMetadata) -> Void,
  ) {
    self.run = run
    self.digest = digest
    self.recentEnvironments = recentEnvironments
    self.onSave = onSave
    _metadata = State(initialValue: CaptureMetadata(
      name: run.name,
      tags: run.tags,
      environment: run.environment ?? "",
      deviceLabel: run.deviceLabel ?? "",
      notes: run.notes ?? "",
    ))
  }

  var body: some View {
    VStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 6) {
        Text("Edit Session Details")
          .font(.title2.weight(.semibold))
        Text(SessionFormat.metaLabel(for: run, digest: digest))
          .font(.callout)
          .foregroundStyle(.secondary)
          .lineLimit(2)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(20)
      Divider()
      CaptureMetadataForm(metadata: $metadata, recentEnvironments: recentEnvironments) {
        if let clients = run.clientSummary, !clients.isEmpty {
          LabeledContent("Clients", value: CaptureClientDigest.displaySummary(clients))
        }
      }
      Divider()
      CaptureSheetFooter(saveTitle: String(localized: "Save"), onCancel: { dismiss() }, onSave: { onSave(metadata) })
    }
    .frame(width: 460, height: 560)
  }
}
