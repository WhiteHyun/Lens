import AlertUI
import ButtonsUI
import CodeEditorUI
import ComposableArchitecture
import DesignTokens
import DockUI
import EnvironmentsFeature
import LensDatabase
import LensFoundation
import OAuthTokenFeature
import ProxyControlClient
import ProxyEngine
import SharedHeadersUI
import SwiftUI
import TabStripUI
import TooltipUI
import VariableFieldUI
import WorkspaceBannerUI

struct RequestEditorView<Response: View, SaveLocation: View>: View {
  @Bindable var store: StoreOf<RequestEditor>
  let variables: StoreOf<VariablesEditor>
  let environments: StoreOf<EnvironmentMenu>
  let place: RequestEditorPlace
  let isInTeamSpace: Bool
  let close: () -> Void
  let saveAs: ((RequestEditor.State) -> Void)?
  let pathOfRequest: (_ requestID: UUID) -> CollectionPath?
  let keepOpen: (() -> Void)?
  let response: (RequestEditor.LastSend) -> Response
  let shownSend: RequestEditor.LastSend?
  let hasResponse: (_ transactionID: UUID) -> Bool
  let saveLocation: () -> SaveLocation
  let showCollection: (UUID) -> Void

  @SharedReader(.proxyStatus) private var proxyStatus
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.isRequestInView) private var isInView
  @State private var isAddressFocused = false
  @State private var rows: RequestFieldRows = .init()
  @FocusState private var isNameFocused: Bool
  private var tab: RequestEditorTab {
    store.selectedSection ?? store.openingTab
  }

  @AppStorage("requestResponseDockFraction") private var dockFraction = 0.5
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  init(
    store: StoreOf<RequestEditor>,
    variables: StoreOf<VariablesEditor>,
    environments: StoreOf<EnvironmentMenu>,
    place: RequestEditorPlace = .window,
    isInTeamSpace: Bool = false,
    close: @escaping () -> Void = {
    },
    saveAs: ((RequestEditor.State) -> Void)? = nil,
    pathOfRequest: @escaping (_ requestID: UUID) -> CollectionPath?,
    keepOpen: (() -> Void)? = nil,
    response: @escaping (RequestEditor.LastSend) -> Response,
    shownSend: RequestEditor.LastSend?,
    hasResponse: @escaping (_ transactionID: UUID) -> Bool,
    saveLocation: @escaping () -> SaveLocation,
    showCollection: @escaping (UUID) -> Void,
  ) {
    self.store = store
    self.variables = variables
    self.environments = environments
    self.place = place
    self.isInTeamSpace = isInTeamSpace
    self.close = close
    self.saveAs = saveAs
    self.pathOfRequest = pathOfRequest
    self.keepOpen = keepOpen
    self.response = response
    self.shownSend = shownSend
    self.hasResponse = hasResponse
    self.saveLocation = saveLocation
    self.showCollection = showCollection
  }

  private static var sideBySideWidth: CGFloat {
    720
  }

  private static var requestColumnWidth: CGFloat {
    420
  }

  static var minimumSize: CGSize {
    CGSize(width: 480, height: 420)
  }

  private static var addressListGap: CGFloat {
    10
  }

  private static var addressFieldHeight: CGFloat {
    28
  }

  var body: some View {
    VStack(spacing: 0) {
      titleRow
      WorkspaceReadOnlyBanner(access: store.access)

      addressSection
        .templateVariables(variables.templateVariables)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding([.horizontal, .bottom], AppLayout.Padding.lg)

      GeometryReader { geometry in
        let isWide = place.isWindow && geometry.size.width >= Self.sideBySideWidth
        let layout = isWide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        layout {
          VStack(spacing: 0) {
            HStack(spacing: AppLayout.Padding.sm) {
              LensTabStrip(
                items: RequestEditorTab.allCases,
                selection: Binding(get: { tab }, set: { store.selectedSection = $0 }),
                title: \.title,
                identifierPrefix: "requestTab",
              ) { store.state.badge(of: $0) }
              if !isWide, !store.isResponseOpen, let lastSend = store.lastSend {
                responseSummaryButton(lastSend)
              }
            }
            .padding(.horizontal, AppLayout.Padding.lg)
            RequestTabPage { tabContent }
          }
          .frame(maxWidth: isWide ? Self.requestColumnWidth : .infinity, maxHeight: .infinity)

          responseArea(isDocked: !isWide)
            .modifier(ResponseDock(
              isDocked: !isWide,
              isOpen: store.isResponseOpen && store.lastSend != nil,
              hugsContent: shownSend?.isLine == true,
              availableHeight: geometry.size.height,
              fraction: $dockFraction,
              close: { store.send(.closeResponseButtonTapped) },
              reopen: { store.send(.responseDraggedBack) },
            ))
        }
      }
      .animation(reduceMotion ? nil : DockMotion.spring, value: store.isResponseOpen)
    }
    .frame(minWidth: Self.minimumSize.width, minHeight: Self.minimumSize.height)
    .modifier(RequestFieldRowsSource(store: store, rows: rows))
    .lensAlert(isInView ? $store.scope(state: \.alert, action: \.alert) : .constant(nil))
    .onAppear { editorAppeared() }
    .task(id: store.inheritedSource) { await store.send(.inheritedHeadersTask).finish() }
  }

  @ViewBuilder
  private var tabContent: some View {
    switch tab {
    case .params: paramsSection.templateVariables(variables.templateVariables)
    case .auth: authSection.templateVariables(variables.templateVariables)
    case .headers: headersSection.templateVariables(variables.templateVariables)
    case .body: bodySection.templateVariables(variables.templateVariables)
    case .captures: capturesSection
    }
  }

  private var titleRow: some View {
    HStack(alignment: .center, spacing: AppLayout.Padding.sm) {
      VStack(alignment: .leading, spacing: 2) {
        TextField("Request Name", text: $store.requestName, prompt: namePrompt)
          .textFieldStyle(.plain)
          .font(.title3.weight(.semibold))
          .focused($isNameFocused)
          .onChange(of: isNameFocused) {
            if isNameFocused {
              store.send(.nameFieldFocused)
            }
          }
          .onSubmit {
            if store.isEditingSavedRequest {
              store.send(.nameSubmitted)
            }
            isNameFocused = false
          }
          .onKeyPress(.escape) {
            store.send(.nameCancelled)
            isNameFocused = false
            return .handled
          }
          .accessibilityIdentifier("requestName")
        if let collectionPath {
          SavedRequestSubtitle(
            path: collectionPath,
            hasUnsavedChanges: store.hasUnsavedChanges,
            showCollection: showCollection,
          )
        } else {
          Text(subtitle).font(.caption).foregroundStyle(.secondary)
        }
      }
      .frame(minWidth: Self.titleMinWidth, maxWidth: .infinity, alignment: .leading)
      if store.access.canPersistWorkspaceChanges, !store.isEditingSavedRequest {
        saveLocation()
          .layoutPriority(1)
      }
      EnvironmentMenuButton(store: environments)
        .layoutPriority(2)
      if !place.isWindow {
        Button {
          close()
        } label: {
          Image(systemName: "xmark")
            .accessibilityLabel("Close")
        }
        .buttonStyle(.lensQuiet)
        .fixedSize()
        .lensTooltip("Close", shortcut: "⌘W")
        .disabled(store.isSaving)
        .accessibilityIdentifier("requestClose")
        .background { closeShortcut }
      }
    }
    .padding(.horizontal, AppLayout.Padding.lg)
    .padding(.top, AppLayout.Padding.sm)
    .padding(.bottom, AppLayout.Padding.md)
  }

  private var closeShortcut: some View {
    Button("Close", action: closeShortcutPressed)
      .keyboardShortcut("w", modifiers: .command)
      .buttonStyle(.plain)
      .focusable(false)
      .opacity(0)
      .accessibilityHidden(true)
  }

  private func closeShortcutPressed() {
    if let window = NSApp.currentEvent?.window, LensDialogPresence.isPresenting(in: window) {
      return
    }
    close()
  }

  @ViewBuilder
  private var saveButton: some View {
    if store.access.canPersistWorkspaceChanges {
      if store.isEditingSavedRequest {
        Button(store.isSaving ? "Saving…" : "Save") {
          store.send(.saveChangesButtonTapped)
        }
        .buttonStyle(.lensQuiet)
        .fixedSize()
        .keyboardShortcut("s", modifiers: .command)
        .disabled(!store.canSaveChanges || store.isSaving)
        .lensTooltip("Save Changes", shortcut: "⌘S")
        .accessibilityLabel(store.isSaving ? "Saving…" : "Save Changes")
        .accessibilityIdentifier("requestWindowSaveChanges")
      } else {
        Button("Save") {
          store.send(.saveToCollectionButtonTapped)
        }
        .buttonStyle(.lensQuiet)
        .fixedSize()
        .keyboardShortcut("s", modifiers: .command)
        .disabled(!store.canSubmit)
        .lensTooltip("Save", shortcut: "⌘S")
        .accessibilityIdentifier("requestWindowSave")
      }
    }
  }

  private static var titleMinWidth: CGFloat {
    100
  }

  @ViewBuilder
  private func responseArea(isDocked: Bool) -> some View {
    if let lastSend = store.lastSend {
      response(lastSend)
        .environment(\.showSaveFromResponse) { store.selectedSection = .captures }
        .frame(minHeight: isDocked ? nil : 240)
    } else if !isDocked {
      VStack(spacing: AppLayout.Padding.xs) {
        Text("No Response Yet")
          .font(.appBody.weight(.semibold))
        Text("Send the request (⌘↩) to see what comes back.")
          .font(.appCaption)
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.center)
      }
      .padding(AppLayout.Padding.lg)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .accessibilityIdentifier("requestNoResponse")
    }
  }

  private func responseSummaryButton(_ lastSend: RequestEditor.LastSend) -> some View {
    Button {
      store.send(.responseSummaryTapped)
    } label: {
      response(lastSend)
        .environment(\.showsResponseSummary, true)
        .fixedSize()
    }
    .buttonStyle(.plain)
    .lensTooltip("Show Response")
    .accessibilityIdentifier("requestShowResponse")
  }

  private var namePrompt: Text {
    store.request.url == nil ? Text("Untitled Request") : Text(verbatim: store.defaultName)
  }

  private var collectionPath: CollectionPath? {
    guard case let .saved(id) = store.source else { return nil }
    return pathOfRequest(id)
  }

  private var subtitle: String {
    let kind =
      switch store.source {
      case .new: String(localized: "New Request")
      case .saved: String(localized: "Saved request")
      default: String(localized: "Edit and Repeat")
      }
    return store.hasUnsavedChanges ? String(localized: "\(kind) · Unsaved changes") : kind
  }

  private func editorAppeared() {
    if case .new = store.source, store.curlImport == nil {
      Task { @MainActor in isAddressFocused = true }
    }
  }

  private var canSend: Bool {
    store.canSubmit && !store.isSending && !isStartingProxy
  }

  private var isStartingProxy: Bool {
    store.isStartingProxy || proxyStatus == .starting
  }

  private func sendButtonTapped() {
    guard canSend else { return }
    store.send(proxyStatus == .running ? .sendButtonTapped : .startProxyAndSendButtonTapped)
  }

  private func cancelSendButtonTapped() {
    store.send(.cancelSendButtonTapped(hasResponse: store.lastSend.map { hasResponse($0.transactionID) } ?? false))
    AccessibilityNotification.Announcement(String(localized: "Cancelled")).post()
  }

  private var addressSection: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.xs) {
      HStack(spacing: AppLayout.Padding.sm) {
        HStack(spacing: 0) {
          methodMenu
          VariableTextField(
            "Paste a URL or curl command",
            text: $store.urlString,
            style: .plain,
            isFocused: $isAddressFocused,
            listGap: Self.addressListGap,
            accessibilityIdentifier: "editRepeatURL",
          ) {
            sendButtonTapped()
          }
          .padding(.trailing, AppLayout.Padding.sm)
          .frame(maxWidth: .infinity)
        }
        .frame(height: Self.addressFieldHeight)
        .background(EditorStyle.surface, in: addressShape)
        .overlay(
          addressShape.strokeBorder(LensInk.color(isAddressFocused ? 0.3 : 0, scheme: colorScheme), lineWidth: 1)
        )
        sendButton
        saveButton
        RequestMoreMenu(
          variables: variables,
          appliesRules: $store.appliesRules,
          openInNewWindow: place.openInNewWindow,
          isSending: store.isBusy,
          keepOpen: keepOpen,
          saveAs: store.access.canPersistWorkspaceChanges ? saveAs.map { action in { action(store.state) } } : nil,
          canCopyAsCURL: store.canCopyAsCURL,
          copyAsCURL: { store.send(.copyAsCURLButtonTapped) },
        )
      }

      if !store.appliesRules {
        Label("Apply Rules is off: sent to the server as written", systemImage: "arrow.triangle.branch")
          .font(.appCaption)
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .accessibilityIdentifier("requestRulesOffNote")
      }

      if !store.usedVariables.isEmpty {
        variablesNote
      }

      if let name = store.effectiveAuth?.queryName(addedTo: store.urlString) {
        Label("Adds \(name) to the query", systemImage: "key")
          .font(.appCaption)
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .accessibilityIdentifier("requestAuthQueryNote")
      }

      if let curlImport = store.curlImport {
        Label(curlSummary(curlImport), systemImage: "checkmark.circle")
          .font(.appCaption)
          .foregroundStyle(.secondary)
          .accessibilityIdentifier("requestFilledFromCurl")
      }

      if !store.ignoredCurlOptions.isEmpty {
        Label(
          "Ignored curl options: \(store.ignoredCurlOptions.joined(separator: ", "))",
          systemImage: "info.circle",
        )
        .font(.appCaption)
        .foregroundStyle(.secondary)
        .lensTooltip("These options change how curl itself runs, not the request Lens sends.")
      }
    }
  }

  private var variablesNote: some View {
    let used = store.usedVariables
    return VariablesNote(set: used.filter(\.isSet).map(\.name), missing: used.filter { !$0.isSet }.map(\.name)) {
      variables.send(.setValueButtonTapped(name: $0))
    }
  }

  private var addressShape: RoundedRectangle {
    RoundedRectangle(cornerRadius: AppLayout.CornerRadius.lg, style: .continuous)
  }

  private var methodMenu: some View {
    Menu {
      ForEach(
        EditorStyle.methods.contains(store.method) ? EditorStyle.methods : EditorStyle.methods + [store.method],
        id: \.self,
      ) { method in
        Button(method) { store.send(.binding(.set(\.method, method))) }
      }
    } label: {
      Text(store.method)
        .font(.appMono.weight(.semibold))
        .foregroundStyle(Color.forHTTPMethod(store.method))
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .menuIndicator(.hidden)
    .fixedSize()
    .padding(.horizontal, AppLayout.Padding.md)
    .lensTooltip("Method")
    .accessibilityLabel("Method")
    .accessibilityValue(store.method)
  }

  private var sendButton: some View {
    SendButton(
      store: store,
      proxyStatus: proxyStatus,
      canSend: canSend,
      send: { sendButtonTapped() },
      cancel: { cancelSendButtonTapped() },
    )
  }

  private func curlSummary(_ curlImport: RequestEditor.CurlImport) -> String {
    let headers = curlImport.headerCount
    let parts = [
      headers == 0
        ? nil
        : headers == 1
          ? String(localized: "1 header")
          : String(localized: "\(String(headers)) headers"),
      curlImport.hasBody ? String(localized: "a body") : nil,
    ].compactMap(\.self)
    return parts.isEmpty
      ? String(localized: "Filled in from curl")
      : String(localized: "Filled in from curl: \(parts.formatted(.list(type: .and)))")
  }

  private var authSection: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      RequestAuthEditor(
        draft: $store.authDraft,
        inherited: store.inheritedAuth.map { row in
          AuthSource(
            kind: RequestAuthDraft(row.auth.auth).kind,
            collectionID: row.auth.collectionID,
            collectionName: row.collectionName,
            isOverridden: store.effectiveAuth?.isReplacedByHeader ?? false,
          )
        },
        canEdit: store.access.canPersistWorkspaceChanges,
        onShowCollection: showCollection,
      ) {
        if let setting = store.state.oauth2, let spaceID = store.variablesSpaceId {
          OAuthTokenView(
            store: store.scope(state: \.oauthToken, action: \.oauthToken),
            setting: setting,
            spaceID: spaceID,
          )
        }
      }
    }
    .accessibilityIdentifier("requestAuth")
  }

  @ViewBuilder
  private var authHeaderRow: some View {
    if let effective = store.effectiveAuth, let header = effective.header {
      AuthHeaderRow(
        name: header.name,
        value: header.value,
        source: AuthSource(effective, collectionName: store.inheritedAuth?.collectionName ?? ""),
        onShowCollection: showCollection,
      )
      .padding(.bottom, AppLayout.Padding.xs)
    }
  }

  private var paramsSection: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      PairRows(pairs: $store.query.rows, rows: rows.parameters, names: .parameter)
      teamNote(hasUnchecked: store.query.rows.contains { !$0.enabled })
    }
  }

  @ViewBuilder
  private func teamNote(hasUnchecked: Bool) -> some View {
    if isInTeamSpace, hasUnchecked {
      Text("Unchecked rows aren't shared with the team and stay only while this Space is open.")
        .font(.appCaption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private var headersSection: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      authHeaderRow
      if !inheritedRows.isEmpty {
        InheritedHeaderRows(
          rows: inheritedRows,
          onShowCollection: showCollection,
          onUseInherited: { store.send(.useInheritedHeaderButtonTapped(name: $0.name)) },
        )
        .padding(.bottom, AppLayout.Padding.xs)
      }
      if let refresh = store.inheritedRefresh {
        InheritedRefreshRow(
          row: InheritedRefresh(
            requestName: refresh.requestName,
            loginName: refresh.loginName,
            collectionID: refresh.collectionID,
            collectionName: refresh.collectionName,
          ),
          onShowCollection: showCollection,
        )
        .padding(.bottom, AppLayout.Padding.xs)
      }
      HeaderRows(store: store, rows: rows.headers)
      teamNote(hasUnchecked: store.headers.contains { !$0.enabled })

      Button {
        rows.headers.add()
      } label: {
        Label("Add Header", systemImage: "plus")
          .font(.appCaption)
      }
      .buttonStyle(.plain)
      .foregroundStyle(Color.accentColor)
    }
  }

  private var inheritedRows: [InheritedHeaderRow] {
    let effective = store.effectiveAuth
    return store.inheritedHeaders.enumerated().map { index, row in
      InheritedHeaderRow(
        id: index,
        name: row.header.name,
        value: row.header.value,
        collectionID: row.header.collectionID,
        collectionName: row.collectionName,
        isOverridden: store.state.overrides(row.header.name),
        isReplacedByAuth: effective?.replaces(header: row.header.name) ?? false,
      )
    }
  }

  @ViewBuilder
  private var bodySection: some View {
    if let body = store.binaryBodies.first {
      binaryBodyRow(body)
    } else {
      VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
        BodyEditor(
          text: $store.bodyString,
          format: $store.bodyFormat,
          height: nil,
          fields: store.showsFields ? formFields : nil,
        )
        if store.bodyFormat == .form, !store.showsFields {
          formNote
        }
      }
      .fillsRequestTab(!store.showsFields)
    }
  }

  private func binaryBodyRow(_ body: BinaryBody) -> some View {
    HStack(spacing: AppLayout.Padding.sm) {
      Label("Binary body · \(body.size)", systemImage: "doc.badge.lock")
        .font(.appCaption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
      Button("Remove Body") {
        rows.binaryBody.remove(body.id)
      }
      .buttonStyle(.lensQuiet)
      .allowsWindowActivationEvents(false)
      .accessibilityIdentifier("requestRemoveBody")
    }
    .padding(AppLayout.Padding.sm)
    .background(EditorStyle.surface)
    .clipShape(RoundedRectangle(cornerRadius: AppLayout.CornerRadius.md))
  }

  private var formFields: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      PairRows(pairs: $store.form.rows, rows: rows.fields, names: .field)
      teamNote(hasUnchecked: store.form.rows.contains { !$0.enabled })
    }
    .padding(.top, AppLayout.Padding.xs)
  }

  @ViewBuilder
  private var formNote: some View {
    if let problem = RequestForm.problem(in: store.bodyString) {
      Text(problem.note)
        .font(.appCaption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("requestFormNote")
    } else {
      Button("Show as Fields") { store.send(.showFieldsButtonTapped) }
        .buttonStyle(.lensQuiet)
        .accessibilityIdentifier("requestShowFields")
    }
  }

  private var capturesSection: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      Text("After each send, what these find in the response is saved as a variable, such as a login’s token.")
        .font(.appCaption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)

      CaptureRows(store: store, rows: rows.captures)

      Button {
        rows.captures.add()
      } label: {
        Label("Add Rule", systemImage: "plus")
          .font(.appCaption)
      }
      .buttonStyle(.plain)
      .foregroundStyle(Color.accentColor)
      .accessibilityIdentifier("requestAddCaptureRule")
    }
  }
}

private enum EditorStyle {
  static let methods = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]
  static let surface: Color = .init("AppSurfaceSecondary", bundle: .main)
}

extension RequestForm.Problem {
  fileprivate var note: LocalizedStringKey {
    switch self {
    case .document: "Shown as text: this looks like JSON or XML, not a form."
    case .lineBreaks: "Shown as text: a form has no line breaks."
    case .notUTF8: "Shown as text: some of its escapes aren’t UTF-8."
    case .tooLong: "Shown as text: too long for rows."
    }
  }
}

extension RequestEditorTab {
  fileprivate var title: String {
    switch self {
    case .params: String(localized: "Params")
    case .auth: String(localized: "Auth")
    case .headers: String(localized: "Headers")
    case .body: String(localized: "Body")
    case .captures: String(localized: "Save from Response")
    }
  }
}
