import ButtonsUI
import LensFoundation
import LensPersistence
import ProxyEngine
import SwiftUI

struct SaveCaptureSheet: View {
  let transactions: [HttpTransaction]
  let recentEnvironments: [String]
  var onSave: (CaptureMetadata) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var metadata: CaptureMetadata

  init(
    transactions: [HttpTransaction],
    segmentName: String? = nil,
    recentEnvironments: [String],
    onSave: @escaping (CaptureMetadata) -> Void,
  ) {
    self.transactions = transactions
    self.recentEnvironments = recentEnvironments
    self.onSave = onSave
    let name = segmentName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    _metadata =
      State(initialValue: CaptureMetadata(name: name.isEmpty ? CaptureRunLibrary.defaultCaptureName(for: Date()) : name))
  }

  var body: some View {
    VStack(spacing: 0) {
      CaptureSummaryHeader(
        title: String(localized: "Save Capture"),
        requestCount: transactions.count,
        errorCount: errorCount,
        byteCount: totalBytes,
      )
      Divider()
      CaptureMetadataForm(metadata: $metadata, recentEnvironments: recentEnvironments) {
        clientList
      }
      Divider()
      CaptureSheetFooter(saveTitle: String(localized: "Save"), onCancel: { dismiss() }, onSave: { onSave(metadata) })
    }
    .frame(width: 460, height: 560)
  }

  @ViewBuilder
  private var clientList: some View {
    if clients.isEmpty {
      Text("No client information observed")
        .font(.caption)
        .foregroundStyle(.secondary)
    } else {
      ForEach(clients) { client in
        HStack(spacing: 8) {
          Image(systemName: client.symbolName)
            .foregroundStyle(.secondary)
            .frame(width: 20)
          VStack(alignment: .leading, spacing: 1) {
            Text(client.displayLabel())
            if let detail = client.detail {
              Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
          }
          Spacer()
          Text("\(client.count)")
            .font(.caption)
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
      }
    }
  }

  private var errorCount: Int {
    transactions.count(where: { ($0.statusCode ?? 0) >= 400 || $0.connectionState == .failed })
  }

  private var totalBytes: Int {
    transactions.reduce(0) { $0 + ($1.responseSize ?? $1.requestSize) }
  }

  private var clients: [CaptureClientDigest.Client] {
    CaptureClientDigest.clients(from: transactions)
  }
}

struct CaptureSummaryHeader: View {
  let title: String
  let requestCount: Int
  let errorCount: Int
  let byteCount: Int

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(title)
        .font(.title2.weight(.semibold))

      HStack(spacing: 24) {
        item("\(requestCount)", String(localized: "Requests"))
        item("\(errorCount)", String(localized: "Errors"))
        item(ByteCountFormatter.string(fromByteCount: Int64(byteCount), countStyle: .file), String(localized: "Data"))
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(20)
  }

  private func item(_ value: String, _ label: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(value)
        .font(.title3.weight(.semibold))
        .monospacedDigit()
      Text(label)
        .font(.caption)
        .foregroundStyle(.secondary)
    }
  }
}

struct CaptureSheetFooter: View {
  let saveTitle: String
  var onCancel: () -> Void
  var onSave: () -> Void

  var body: some View {
    HStack {
      Button("Cancel", role: .cancel, action: onCancel)
        .buttonStyle(.lensQuiet)
        .keyboardShortcut(.cancelAction)
      Spacer()
      Button(saveTitle, action: onSave)
        .keyboardShortcut(.defaultAction)
        .buttonStyle(.lensPrimary)
    }
    .padding(20)
  }
}
