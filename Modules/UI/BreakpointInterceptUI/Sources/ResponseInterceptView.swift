import DesignTokens
import Foundation
import MethodBadgeUI
import ProxyEngine
import SwiftUI
import TransactionDetailUI

struct ResponseInterceptView: View {
  let interceptionID: UUID
  @Bindable var editState: ResponseEditState
  @Binding var selectedTab: ResponseInterceptTab

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 8) {
        StatusBadge(statusCode: Int(editState.statusCode))
        TextField("Status Code", text: $editState.statusCode)
          .textFieldStyle(.roundedBorder)
          .font(.system(.body, design: .monospaced))
          .frame(width: 60)
        TextField("Status Message", text: $editState.statusMessage)
          .textFieldStyle(.roundedBorder)
          .font(.system(.body, design: .monospaced))
      }
      .padding(.horizontal, 12)
      .frame(minHeight: RequestInterceptView.startLineHeight)

      SectionStrip(
        title: String(localized: "Response"),
        identifier: "HeldResponse",
        segments: ResponseInterceptTab.allCases,
        selection: $selectedTab,
        label: \.title,
        holding: { editState.content(of: $0) },
      )

      Divider()

      tabContent
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
  }

  @ViewBuilder
  private var tabContent: some View {
    switch selectedTab {
    case .body:
      if editState.held.isStreaming {
        bodyHint {
          Text("This event stream is paused before its body starts.")
          Text("Edit the response headers, then resume to receive events as they arrive.")
        }
      } else if case let .response(status, method) = editState.start, !editState.start.allowsBody {
        bodyHint {
          if method == "HEAD" {
            Text("A response to HEAD has no body.")
          } else {
            Text("A \(String(status)) response has no body.")
          }
        }
      } else {
        EditableBodyView(edit: editState.body, interceptionID: interceptionID)
      }

    case .headers:
      EditableHeadersView(
        headers: $editState.headers,
        changes: editState.headerChanges,
        onAdd: { editState.addHeader() },
        onRemove: { editState.removeHeader(at: $0) },
      )

    case .raw:
      RawTextView(text: editState.buildRawText(), isDecompressed: editState.isShownDecompressed)
    }
  }

  private func bodyHint(@ViewBuilder lines: () -> some View) -> some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      lines()
      Spacer()
    }
    .font(.appCaption)
    .foregroundStyle(.secondary)
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(AppLayout.Padding.md)
  }
}
