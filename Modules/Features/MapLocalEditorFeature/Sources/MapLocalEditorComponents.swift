import ButtonsUI
import CodeEditorUI
import ComposableArchitecture
import DesignTokens
import DisclosureRowUI
import LensFoundation
import ProxyEngine
import RuleDevicesFeature
import RuleEditorUI
import SwiftUI
import TooltipUI

struct MapLocalWhenCard: View {
  @Bindable var store: StoreOf<MapLocalEditorFeature>
  let source: RuleSourceRequest?
  @Binding var isExpanded: Bool
  let focusedField: FocusState<RuleEditorField?>.Binding
  var isDisabled = false
  var matchesUsed: (used: Int, limit: Int)?
  var onResetMatchCount: (() -> Void)?

  var body: some View {
    let rule = store.draft.makeRule()
    RuleWhenSection(
      matcher: RuleMatchTest(pattern: rule.matchPattern, method: rule.matchMethod, mode: rule.matchMode),
      devices: store.sentFrom.whenDevices,
      source: source,
      needsPattern: true,
      spacing: AppLayout.Padding.md,
      isExpanded: $isExpanded,
    ) {
      conditions
        .disabled(isDisabled)
      RuleSentFromRow(
        store: store.scope(state: \.sentFrom, action: \.sentFrom),
        isDisabled: store.isSaving,
      )
      appliesRow
        .disabled(isDisabled)
      usedCount
    }
  }

  @ViewBuilder
  private var conditions: some View {
    RuleMatchFields(
      pattern: $store.draft.matchPattern,
      method: $store.draft.matchMethod,
      mode: $store.draft.matchMode,
      allowsEmptyPattern: false,
      focusedField: focusedField,
    )

    if let error = store.draft.regexValidationError {
      Label(error, systemImage: "exclamationmark.circle.fill")
        .font(.appCaption)
        .foregroundStyle(Color.lensTextDanger)
    } else if store.draft.shouldShowURLValidation, let error = store.draft.urlValidationError {
      Label(error, systemImage: "exclamationmark.circle.fill")
        .font(.appCaption)
        .foregroundStyle(Color.lensTextDanger)
    }
  }

  @ViewBuilder
  private var usedCount: some View {
    if let matchesUsed, matchesUsed.used > 0 {
      HStack(spacing: AppLayout.Padding.sm) {
        Text("\(matchesUsed.used) of \(matchesUsed.limit) used")
          .font(.appCaption)
          .foregroundStyle(.secondary)
        if let onResetMatchCount {
          Button("Reset Count", action: onResetMatchCount)
            .buttonStyle(.lensQuiet)
            .allowsWindowActivationEvents(false)
            .controlSize(.small)
        }
      }
    }
  }

  private var appliesRow: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.xs) {
      HStack(spacing: AppLayout.Padding.sm) {
        Text("Applies").font(.appCaption)
        Picker("Applies", selection: $store.draft.matchLimitChoice) {
          Text("Every Time").tag(MatchLimitChoice.everyTime)
          Text("Once").tag(MatchLimitChoice.once)
          Text("Several Times").tag(MatchLimitChoice.several)
        }
        .labelsHidden()
        .frame(width: 150)
        if store.draft.matchLimitChoice == .several {
          TextField("Number of times", text: $store.draft.severalTimes, prompt: Text(verbatim: "2"))
            .textFieldStyle(.roundedBorder)
            .focused(focusedField, equals: .matchLimit)
            .frame(width: 58)
            .accessibilityLabel("Number of times")
          Text("times").font(.appCaption).foregroundStyle(.secondary)
        }
      }
      if let error = store.draft.matchLimitValidationError {
        Label(error, systemImage: "exclamationmark.circle.fill")
          .font(.appCaption)
          .foregroundStyle(Color.lensTextDanger)
      }
      if store.draft.matchLimit != nil {
        Text("After that, matching requests go to the next matching rule or to the server.")
          .font(.appCaption)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        if store.draft.matchMethod == "Any" {
          Text("Any method also counts CORS preflight (OPTIONS) requests.")
            .font(.appCaption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
    }
    .ruleEditorPart(.field(.matchLimit))
  }
}

struct MapLocalRespondCard: View {
  @Bindable var store: StoreOf<MapLocalEditorFeature>
  let focusedField: FocusState<RuleEditorField?>.Binding
  @State private var showsHeaders = false

  var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.lg) {
      ViewThatFits(in: .horizontal) {
        HStack {
          Text("Then respond with").font(.appBody.weight(.semibold)).foregroundStyle(.secondary)
          Spacer(minLength: AppLayout.Padding.md)
          sourcePicker
        }
        VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
          Text("Then respond with").font(.appBody.weight(.semibold)).foregroundStyle(.secondary)
          sourcePicker
        }
      }

      responseMetadataRow

      switch store.draft.responseSource {
      case .localFile:
        localFileEditor
      case .inlineBody:
        inlineBodyEditor
      }

      LensDisclosureRow(
        title: String(localized: "Response headers"),
        count: store.draft.headers.count,
        isExpanded: $showsHeaders,
      ) {
        responseHeaders.padding(.leading, AppLayout.Padding.md + AppLayout.Padding.xs)
      }
    }
  }

  private var sourcePicker: some View {
    Picker("Response source", selection: $store.draft.responseSource) {
      Text("Inline Body").tag(ResponseSource.inlineBody)
      Text("Local File").tag(ResponseSource.localFile)
    }
    .pickerStyle(.segmented)
    .labelsHidden()
    .controlSize(.small)
    .fixedSize()
  }

  private var responseMetadataRow: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: AppLayout.Padding.lg) {
          statusPicker
          contentTypePicker
        }
        VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
          statusPicker
          contentTypePicker
        }
      }
      if let error = store.draft.statusValidationError {
        Text(error)
          .font(.appCaption)
          .foregroundStyle(Color.lensTextDanger)
      }
    }
    .ruleEditorPart(.field(.status))
  }

  private var statusPicker: some View {
    HStack(spacing: AppLayout.Padding.sm) {
      Text("Status").font(.appCaption)
      TextField("200", text: $store.draft.statusCode)
        .textFieldStyle(.roundedBorder)
        .focused(focusedField, equals: .status)
        .frame(width: 58)
        .accessibilityLabel("Response status")
      Menu {
        ForEach(Self.commonStatuses, id: \.code) { status in
          Button("\(status.code) \(status.phrase)") { store.send(.statusChosen(status.code)) }
        }
      } label: {
        Image(systemName: "chevron.down")
          .font(.appCaption.weight(.semibold))
          .foregroundStyle(.secondary)
          .frame(width: 22, height: 22)
          .contentShape(Rectangle())
      }
      .menuStyle(.button)
      .buttonStyle(.plain)
      .menuIndicator(.hidden)
      .fixedSize()
      .lensTooltip("Choose response status")
      .accessibilityLabel("Choose response status")
    }
    .fixedSize()
  }

  private var contentTypePicker: some View {
    HStack(spacing: AppLayout.Padding.sm) {
      Text("Content type").font(.appCaption)
      Menu {
        Button("Auto") { store.send(.contentTypeChosen(nil)) }
        Divider()
        ForEach(MapLocalEditorDraft.contentTypePresets, id: \.self) { contentType in
          Button(contentType) { store.send(.contentTypeChosen(contentType)) }
        }
      } label: {
        HStack(spacing: AppLayout.Padding.xs) {
          Text(store.draft.resolvedResponseMetadata.contentType)
            .font(.appMonoSmall)
            .lineLimit(1)
          Image(systemName: "chevron.down")
            .font(.appBadge)
            .foregroundStyle(.secondary)
        }
        .frame(height: 22)
        .contentShape(Rectangle())
      }
      .menuStyle(.button)
      .buttonStyle(.plain)
      .menuIndicator(.hidden)
      .accessibilityLabel("Response content type")
      Text(store.draft.resolvedResponseMetadata.contentTypeSource.isAutomatic ? "Auto" : "Custom")
        .font(.appCaption)
        .foregroundStyle(.secondary)
    }
  }

  private var responseHeaders: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      ForEach($store.draft.headers) { $header in
        HStack(spacing: AppLayout.Padding.sm) {
          TextField("Header name", text: $header.name)
            .textFieldStyle(.roundedBorder)
          TextField("Value", text: $header.value)
            .textFieldStyle(.roundedBorder)
          Button {
            store.send(.removeHeaderTapped(header.id))
          } label: {
            Image(systemName: "minus.circle")
              .foregroundStyle(Color.lensTextDanger)
          }
          .buttonStyle(.plain)
          .allowsWindowActivationEvents(false)
          .lensTooltip("Remove header")
          .accessibilityLabel("Remove header")
        }
      }
      Button {
        store.send(.addHeaderTapped)
      } label: {
        Label("Add Header", systemImage: "plus")
      }
      .buttonStyle(.borderless)
      .ignoresActivatingClickInSheet()
    }
  }

  private var localFileEditor: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      Text("Local File")
        .font(.appCaption.weight(.medium))

      HStack(spacing: AppLayout.Padding.sm) {
        TextField("Choose a file", text: $store.draft.localPath)
          .textFieldStyle(.roundedBorder)
          .font(.appMonoSmall)
          .focused(focusedField, equals: .localPath)

        Button("Browse…") { store.send(.browseFileTapped) }
          .buttonStyle(.lensQuiet)
      }

      switch store.draft.fileInspection.state {
      case .unavailable:
        if store.draft.hasAttemptedSave, let error = store.draft.responseValidationError {
          statusLabel(error, color: .lensTextDanger, symbol: "exclamationmark.circle.fill")
        } else {
          Text("The file binding stays on this Mac.")
            .font(.appCaption)
            .foregroundStyle(.secondary)
        }

      case .missing:
        statusLabel(
          String(localized: "File not found on this Mac"),
          color: .lensTextWarning,
          symbol: "exclamationmark.triangle.fill",
        )

      case .available:
        let size = store.draft.fileInspection.byteCount.map {
          ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file)
        } ?? String(localized: "Available")
        statusLabel(
          "\(size) · \(store.draft.resolvedResponseMetadata.contentType)",
          color: .lensTextSuccess,
          symbol: "checkmark.circle.fill",
        )
      }
    }
    .ruleEditorPart(.field(.localPath))
  }

  private var inlineBodyEditor: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      BodyEditor(
        text: $store.draft.responseBody,
        format: $store.draft.inlineFormat,
        formats: [.json, .text],
        height: 240,
        resizableAs: .mapLocal,
        jsonButton: BodyEditorButton(
          title: "Model",
          tooltip: store.showsModel ? "Hide the model" : "Show this body as a Swift or Kotlin model",
          isOn: store.showsModel,
          onlyReads: true,
          identifier: "mapLocalModel",
        ) {
          store.send(.modelButtonTapped)
        },
      )
      if store.draft.hasAttemptedSave, let error = store.draft.responseValidationError {
        Label(error, systemImage: "exclamationmark.circle.fill")
          .font(.appCaption)
          .foregroundStyle(Color.lensTextDanger)
      }
    }
  }

  private func statusLabel(_ text: String, color: Color, symbol: String) -> some View {
    Label(text, systemImage: symbol)
      .font(.appCaption)
      .foregroundStyle(color)
  }

  private static let commonStatuses: [(code: Int, phrase: String)] = [
    (200, "OK"),
    (201, "Created"),
    (204, "No Content"),
    (400, "Bad Request"),
    (401, "Unauthorized"),
    (403, "Forbidden"),
    (404, "Not Found"),
    (422, "Unprocessable Content"),
    (429, "Too Many Requests"),
    (500, "Internal Server Error"),
    (502, "Bad Gateway"),
    (503, "Service Unavailable"),
  ]
}
