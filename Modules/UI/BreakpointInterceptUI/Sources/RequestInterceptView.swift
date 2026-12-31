import DesignTokens
import MethodBadgeUI
import ProxyEngine
import SwiftUI
import TabStripUI
import TransactionDetailUI

struct RequestInterceptView: View {
  let interceptionID: UUID
  let editable: Bool
  let method: String
  let url: String
  let headers: [(String, String)]
  let bodyData: Data?

  @Bindable var editState: RequestEditState
  @Binding var selectedTab: RequestInterceptTab

  static let startLineHeight: CGFloat = 36

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 8) {
        if editable {
          TextField("Method", text: $editState.method)
            .textFieldStyle(.roundedBorder)
            .font(.system(.body, design: .monospaced))
            .frame(width: 80)
          TextField("URL", text: $editState.address.text)
            .textFieldStyle(.roundedBorder)
            .font(.system(.body, design: .monospaced))
        } else {
          MethodBadge(method: method)
            .fixedSize()
          Text(url)
            .font(.system(.body, design: .monospaced))
            .lineLimit(1)
            .truncationMode(.middle)
            .textSelection(.enabled)
        }
      }
      .padding(.horizontal, 12)
      .frame(maxWidth: .infinity, minHeight: Self.startLineHeight, alignment: .leading)

      tabs

      Divider()

      tabContent
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
  }

  @ViewBuilder
  private var tabs: some View {
    if editable {
      LensTabStrip(
        items: RequestInterceptTab.allCases,
        selection: $selectedTab,
        identifier: { "heldRequestSection-\($0.id)" },
        title: \.title,
        keepsCountRoom: true,
        badge: { content(of: $0).badge },
      )
      .padding(.horizontal, 12)
    } else {
      SectionStrip(
        title: String(localized: "Request"),
        identifier: "HeldRequest",
        segments: RequestInterceptTab.allCases,
        selection: $selectedTab,
        label: \.title,
        holding: { content(of: $0) },
      )
    }
  }

  private func content(of tab: RequestInterceptTab) -> SectionContent {
    if !editable, tab == .headers {
      return .items(headers.count)
    }
    return editState.content(of: tab)
  }

  @ViewBuilder
  private var tabContent: some View {
    switch selectedTab {
    case .body:
      if editable {
        EditableBodyView(edit: editState.body, interceptionID: interceptionID)
      } else {
        BodyView(
          bodyData: bodyData,
          contentType: ContentType(
            from: headers.first { $0.0.lowercased() == "content-type" }?.1
          ),
          contentTypeHeader: headers
            .first { $0.0.lowercased() == "content-type" }?.1,
          contentEncodingHeader: headers
            .first { $0.0.lowercased() == "content-encoding" }?.1,
          baseURL: URL(string: url),
        )
        .padding(AppLayout.Padding.sm)
      }

    case .headers:
      if editable {
        EditableHeadersView(
          headers: $editState.headers,
          changes: editState.headerChanges,
          onAdd: { editState.addHeader() },
          onRemove: { editState.removeHeader(at: $0) },
        )
      } else {
        ScrollView {
          HeadersView(headers: headers)
            .id(interceptionID)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(AppLayout.Padding.md)
        }
      }

    case .query:
      if editable {
        EditableQueryView(address: $editState.address)
      } else {
        let items = URLComponents(string: url)?.queryItems ?? []
        ReadOnlyQueryView(queryParams: items)
      }

    case .auth:
      ScrollView {
        Group {
          if editable {
            EditableAuthView(auth: $editState.auth)
          } else {
            ReadOnlyAuthView(headers: headers)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }

    case .raw:
      RawTextView(text: editState.buildRawText(), isDecompressed: editState.isShownDecompressed)
    }
  }
}
