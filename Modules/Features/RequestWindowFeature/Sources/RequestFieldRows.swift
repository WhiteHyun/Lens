import ButtonsUI
import ComposableArchitecture
import DesignTokens
import LensFoundation
import MotionUI
import SwiftUI
import VariableFieldUI

@MainActor
final class RequestFieldRows {
  let parameters: FieldRows<RequestQuery.Row> = .init()
  let headers: FieldRows<HeaderField> = .init()
  let fields: FieldRows<RequestQuery.Row> = .init()
  let captures: FieldRows<VariableCapture> = .init()
  let binaryBody: FieldRows<BinaryBody> = .init()
}

public struct BinaryBody: Equatable, Identifiable, Sendable {
  public let id = 0
  public let data: Data

  var size: String {
    ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
  }
}

struct RequestFieldRowsSource: ViewModifier {
  let store: StoreOf<RequestEditor>
  let rows: RequestFieldRows

  func body(content: Content) -> some View {
    content
      .fieldRows(rows.parameters, parameters, source: [store.rowsReplaced, store.parametersReplaced])
      .fieldRows(rows.headers, headers, source: store.rowsReplaced)
      .fieldRows(rows.fields, fields, source: [store.rowsReplaced, store.fieldsReplaced])
      .fieldRows(rows.captures, captures, source: store.rowsReplaced)
      .fieldRows(rows.binaryBody, binaryBody, source: store.rowsReplaced)
  }

  private var parameters: FieldRows<RequestQuery.Row>.List {
    FieldRows.List(
      rows: { [store] in store.query.rows },
      isEmpty: { $0.key.isEmpty && $0.value.isEmpty },
      read: PastedFields.parameters(in:),
      add: { [store] in store.send(.addParameterButtonTapped) },
      remove: { [store] in store.send(.removeParameterButtonTapped(id: $0)) },
      paste: { [store] in store.send(.parametersPasted($0, into: $1)) },
      swap: { [store] in store.send(.parametersUndone($0)) },
      removeName: "Remove Parameter",
    )
  }

  private var headers: FieldRows<HeaderField>.List {
    FieldRows.List(
      rows: { [store] in store.headers },
      isEmpty: { $0.name.isEmpty && $0.value.isEmpty },
      read: PastedFields.headers(in:),
      add: { [store] in store.send(.addHeaderButtonTapped) },
      remove: { [store] in store.send(.removeHeaderButtonTapped(id: $0)) },
      paste: { [store] in store.send(.headersPasted($0, into: $1)) },
      swap: { [store] in store.send(.headersUndone($0)) },
      removeName: "Remove Header",
    )
  }

  private var fields: FieldRows<RequestQuery.Row>.List {
    FieldRows.List(
      rows: { [store] in store.form.rows },
      isEmpty: { $0.key.isEmpty && $0.value.isEmpty },
      read: PastedFields.parameters(in:),
      add: { [store] in store.send(.addFieldButtonTapped) },
      remove: { [store] in store.send(.removeFieldButtonTapped(id: $0)) },
      paste: { [store] in store.send(.fieldsPasted($0, into: $1)) },
      swap: { [store] in store.send(.fieldsUndone($0)) },
      removeName: "Remove Field",
    )
  }

  private var captures: FieldRows<VariableCapture>.List {
    FieldRows.List(
      rows: { [store] in store.captures },
      isEmpty: { $0.variable.isEmpty && $0.expression.isEmpty },
      read: PastedFields.captures(in:),
      add: { [store] in store.send(.addCaptureButtonTapped) },
      remove: { [store] in store.send(.removeCaptureButtonTapped(id: $0)) },
      paste: { [store] in store.send(.capturesPasted($0, into: $1)) },
      swap: { [store] in store.send(.capturesUndone($0)) },
      removeName: "Remove Rule",
    )
  }

  private var binaryBody: FieldRows<BinaryBody>.List {
    FieldRows.List(
      rows: { [store] in store.binaryBodies },
      isEmpty: { _ in false },
      read: { _ in nil },
      add: {
      },
      remove: { [store] _ in store.send(.removeBodyButtonTapped) },
      paste: { _, _ in },
      swap: { [store] in store.send(.bodyRemovalUndone($0)) },
      removeName: "Remove Body",
    )
  }
}

struct PairRows: View {
  struct Names {
    let add: LocalizedStringResource
    let include: LocalizedStringResource
    let remove: LocalizedStringResource

    static var parameter: Self {
      Self(add: "Add Parameter", include: "Include Parameter", remove: "Remove Parameter")
    }

    static var field: Self {
      Self(add: "Add Field", include: "Include Field", remove: "Remove Field")
    }
  }

  @Binding var pairs: [RequestQuery.Row]
  let rows: FieldRows<RequestQuery.Row>
  let names: Names

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(pairs) { pair in
        row(pair)
          .padding(.bottom, AppLayout.Padding.sm)
          .transition(.lensRow)
      }
      Button {
        rows.add()
      } label: {
        Label(names.add, systemImage: "plus").font(.appCaption)
      }
      .buttonStyle(.plain)
      .foregroundStyle(Color.accentColor)
    }
  }

  private func row(_ pair: RequestQuery.Row) -> some View {
    HStack(spacing: AppLayout.Padding.xs) {
      Toggle(names.include, isOn: $pairs[row: pair.id, \.enabled, gone: pair.enabled])
        .labelsHidden()
        .toggleStyle(.lensCheckbox)
      VariableTextField(
        "Name",
        text: $pairs[row: pair.id, \.key, gone: ""],
        row: rows.name(of: pair.id),
      )
      .leftOut(!pair.enabled)
      VariableTextField(
        "Value",
        text: $pairs[row: pair.id, \.value, gone: ""],
        row: rows.value(of: pair.id),
      )
      .leftOut(!pair.enabled)
      RemoveRowButton(names.remove) { rows.remove(pair.id) }
    }
  }
}

extension View {
  fileprivate func leftOut(_ isLeftOut: Bool) -> some View {
    opacity(isLeftOut ? 0.5 : 1)
  }
}

struct HeaderRows: View {
  @Bindable var store: StoreOf<RequestEditor>
  let rows: FieldRows<HeaderField>

  var body: some View {
    VStack(spacing: 0) {
      ForEach(store.headers) { header in
        HStack(spacing: AppLayout.Padding.xs) {
          Toggle("Include Header", isOn: $store.headers[row: header.id, \.enabled, gone: header.enabled])
            .labelsHidden()
            .toggleStyle(.lensCheckbox)
          VariableTextField(
            "Name",
            text: $store.headers[row: header.id, \.name, gone: ""],
            row: rows.name(of: header.id),
          )
          .leftOut(!header.enabled)
          VariableTextField(
            "Value",
            text: $store.headers[row: header.id, \.value, gone: ""],
            row: rows.value(of: header.id),
          )
          .leftOut(!header.enabled)
          RemoveRowButton("Remove Header") { rows.remove(header.id) }
        }
        .padding(.vertical, AppLayout.Padding.xxs)
        .transition(.lensRow)
      }
    }
  }
}

struct CaptureRows: View {
  @Bindable var store: StoreOf<RequestEditor>
  let rows: FieldRows<VariableCapture>

  var body: some View {
    VStack(spacing: 0) {
      ForEach(store.captures) { capture in
        row(capture)
          .padding(.vertical, AppLayout.Padding.xxs)
          .transition(.lensRow)
      }
    }
  }

  private func row(_ capture: VariableCapture) -> some View {
    HStack(spacing: AppLayout.Padding.xs) {
      VariableTextField(
        "Variable",
        text: $store.captures[row: capture.id, \.variable, gone: ""],
        prompt: "token",
        row: rows.name(of: capture.id),
      )
      .frame(width: 104)
      Picker("Source", selection: $store.captures[row: capture.id, \.kind, gone: capture.kind]) {
        ForEach(VariableCapture.Kind.allCases, id: \.self) { kind in
          Text(kind.title).tag(kind)
        }
      }
      .labelsHidden()
      .fixedSize()
      VariableTextField(
        "Source",
        text: $store.captures[row: capture.id, \.expression, gone: ""],
        prompt: capture.kind.prompt,
        row: rows.value(of: capture.id),
      )
      RemoveRowButton("Remove Rule") { rows.remove(capture.id) }
    }
  }
}

extension VariableCapture.Kind {
  fileprivate var title: LocalizedStringKey {
    switch self {
    case .jsonPath: "JSON Path"
    case .header: "Header"
    case .cookie: "Cookie"
    }
  }

  fileprivate var prompt: String {
    switch self {
    case .jsonPath: "$.data.token"
    case .header: String(localized: "Header name")
    case .cookie: String(localized: "Cookie name")
    }
  }
}
