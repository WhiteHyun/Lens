import LensPersistence
import SwiftUI

struct StartRecordingSheet: View {
  let recentEnvironments: [String]
  var onStart: (CaptureMetadata) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var metadata: CaptureMetadata = .init()

  var body: some View {
    VStack(spacing: 0) {
      header
      Divider()
      CaptureMetadataForm(metadata: $metadata, recentEnvironments: recentEnvironments) {
        EmptyView()
      }
      Divider()
      CaptureSheetFooter(
        saveTitle: String(localized: "Start Recording"),
        onCancel: { dismiss() },
        onSave: { onStart(metadata) },
      )
    }
    .frame(width: 460, height: 560)
  }

  private var header: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        Image(systemName: "record.circle")
          .foregroundStyle(.red)
        Text("Start Recording")
          .font(.title2.weight(.semibold))
      }
      Text("Name this session, then Lens records matching traffic into it until you stop.")
        .font(.callout)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(20)
  }
}
