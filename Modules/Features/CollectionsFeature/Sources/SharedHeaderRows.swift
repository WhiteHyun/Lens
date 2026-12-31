import ComposableArchitecture
import DesignTokens
import LensFoundation
import MotionUI
import SwiftUI
import VariableFieldUI

struct SharedHeaderRows: View {
  @Bindable var store: StoreOf<CollectionsFeature>
  let rows: FieldRows<HeaderField>

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(store.headerRows) { header in
        row(header)
          .padding(.vertical, AppLayout.Padding.xxs)
          .transition(.lensRow)
      }
    }
  }

  private func row(_ header: HeaderField) -> some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.xxs) {
      HStack(spacing: AppLayout.Padding.xs) {
        VariableTextField(
          "Name",
          text: $store.headerRows[row: header.id, \.name, gone: ""],
          row: rows.name(of: header.id),
        )
        .frame(maxWidth: 200)
        VariableTextField(
          "Value",
          text: $store.headerRows[row: header.id, \.value, gone: ""],
          row: rows.value(of: header.id),
        )
        RemoveRowButton("Remove Header") { rows.remove(header.id) }
      }
      note(on: OrderedRequestHeader(name: header.name, value: header.value))
    }
  }

  @ViewBuilder
  private func note(on typed: OrderedRequestHeader) -> some View {
    if SharedHeaders.isReserved(typed.name) {
      Text("Lens sets \(typed.name.trimmingCharacters(in: .whitespaces)) for each request, so a collection can’t share it.")
        .font(.appCaption)
        .foregroundStyle(Color.lensTextDanger)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("collectionHeaderReserved")
    } else if SharedHeaders.sharesCredential(typed) {
      Text("This value syncs with the Space. Write a variable such as {{token}}, and each Mac sends its own.")
        .font(.appCaption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("collectionHeaderCredentialHint")
    }
  }
}

struct SharedHeaderRowsSource: ViewModifier {
  let store: StoreOf<CollectionsFeature>
  let rows: FieldRows<HeaderField>

  func body(content: Content) -> some View {
    content.fieldRows(
      rows,
      list,
      source: store.access.canPersistWorkspaceChanges ? store.headersCollectionID : nil,
    )
  }

  private var list: FieldRows<HeaderField>.List {
    FieldRows.List(
      rows: { [store] in store.headerRows },
      isEmpty: { $0.name.isEmpty && $0.value.isEmpty },
      read: PastedFields.headers(in:),
      add: { [store] in store.send(.addHeaderButtonTapped) },
      remove: { [store] in store.send(.removeHeaderButtonTapped(id: $0)) },
      paste: { [store] in store.send(.headersPasted($0, into: $1)) },
      swap: { [store] in store.send(.headersUndone($0)) },
      removeName: "Remove Header",
    )
  }
}
