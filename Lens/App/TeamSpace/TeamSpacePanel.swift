import AlertUI
import AppFeature
import AppKit
import ButtonsUI
import CodeEditorUI
import ComposableArchitecture
import DesignTokens
import LensDatabase
import LensFoundation
import LensPersistence
import ProxyEngine
import RequestWindowFeature
import SQLiteData
import SwiftUI
import TabStripUI
import TooltipUI

extension TeamState.Role {
  var displayName: String {
    switch self {
    case .owner: String(localized: "Owner")
    case .editor: String(localized: "Editor")
    case .viewer: String(localized: "Viewer")
    }
  }
}

extension TeamState {
  var summary: String {
    latest == 1
      ? String(localized: "\(role.displayName) · 1 version")
      : String(localized: "\(role.displayName) · \(latest) versions")
  }
}

nonisolated enum TeamPanelExit: Equatable {
  case done(isEnabled: Bool)
  case saveOnMac(isEnabled: Bool)

  init(isDirty: Bool, isSaving: Bool, showsSource: Bool, canEdit: Bool) {
    self =
      if isDirty, !showsSource, canEdit {
        .saveOnMac(isEnabled: !isSaving)
      } else {
        .done(isEnabled: !isDirty && !showsSource && !isSaving)
      }
  }
}

struct TeamSpacePanel: View {
  enum Page: CaseIterable, Hashable {
    case draft
    case versions
    case local
    case members
    var title: String {
      switch self {
      case .draft: String(localized: "Draft")
      case .versions: String(localized: "Versions")
      case .local: String(localized: "On This Mac")
      case .members: String(localized: "Members")
      }
    }
  }

  @Environment(AppState.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var model: TeamSpaceModel
  @State private var cursors: TeamCursors = .init()

  private var cursorRoom: UUID? {
    guard
      model.live, !model.offline, page == .draft, !creating, !showSource,
      model.state?.role != .viewer, model.incoming == nil
    else { return nil }
    return model.state?.cursorRoom
  }

  @State private var page: Page = .draft
  @State private var creating = false
  @State private var teamName = ""
  @State private var confirmed = false
  @State private var inspected = false
  @State private var credentialWarning = false
  private let initialPage: Page?
  @State private var seed: TeamDocument?
  @State private var member = ""
  @State private var editor = false
  @State private var preview: TeamPin?
  @State private var review: String?
  @State private var showSource = false
  @State private var source = ""
  @State private var sourceBase: TeamDocument?
  @State private var resolving: TeamState?
  @State private var selection: UUID?

  private let workspace: TeamWorkspace?
  @State private var openOnDone = false

  init(user: UUID, host: UUID, session: AuthSessionStore, initialPage: Page? = nil, workspace: TeamWorkspace? = nil) {
    self.workspace = workspace
    self.initialPage = initialPage
    _model = State(initialValue: workspace?.model ?? TeamSpaceModel(user: user, host: host, session: session))
  }

  private var panelExit: TeamPanelExit {
    TeamPanelExit(
      isDirty: model.dirty,
      isSaving: model.saving,
      showsSource: showSource,
      canEdit: model.incoming?.role != .viewer,
    )
  }

  private var pages: [Page] {
    guard workspace != nil else { return Page.allCases }
    if page == .draft || model.incoming != nil || model.error != nil || (model.dirty && !model.live) {
      return [.members, .versions, .draft]
    }
    return [.members, .versions]
  }

  var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.md) {
      HStack {
        Text("Team Spaces").font(.title2.weight(.semibold))
        if model.busy {
          ProgressView().controlSize(.small)
        }
        Spacer()
        if workspace != nil {
          Text(model.state?.name ?? "").font(.headline)
        } else {
          Menu(model.state?.name ?? String(localized: "Choose Team")) {
            ForEach(model.teams) { team in
              Button(team.name) { run { try await model.select(team.id); creating = false; page = .draft } }
            }
            Button("Refresh Teams") { run { try await model.load(prefer: model.state?.id) } }
          }
          .frame(maxWidth: 220)
          .disabled(model.dirty || showSource || model.saving)
          Button("Paste Invite Link") { pasteInviteButtonTapped() }
            .disabled(creating || showSource || model.saving || model.dirty)
          Button("New Team") { startCreating() }
            .disabled(model.dirty || showSource || creating || model.saving)
        }
      }
      if workspace != nil {
        Text("Rules and Collections sync with your team. Rule switches are local to this Mac.")
          .font(.callout).foregroundStyle(.secondary)
      } else if let pin = app.teamPin {
        Text("Running \(pin.name) v\(pin.version) · \(pin.enabled.count) rules on · Personal rules paused")
          .font(.callout)
      } else {
        Text("This Mac is using the rules in \(app.activeSpace?.name ?? "").").font(.callout).foregroundStyle(.secondary)
      }
      if creating {
        createForm
      } else {
        LensTabStrip(items: pages, selection: $page, title: { $0.title }, selectedTitleColor: .primary)
          .disabled(showSource)
        switch page {
        case .draft: draftView
        case .versions: versions
        case .local: local
        case .members: members
        }
      }
      Spacer(minLength: 0)
      if let error = model.error {
        Text(error).font(.callout).foregroundStyle(.red).textSelection(.enabled)
      }
      if model.offline {
        Text(model.live ? "Offline · Live edits will sync when reconnected." : "Offline · Changes stay on this Mac.")
          .foregroundStyle(.orange)
      }
      HStack {
        if let state = model.state {
          Text(verbatim: state.summary).foregroundStyle(.secondary)
        }
        Spacer()
        if workspace == nil, let team = model.state, !creating {
          Button("Open Team Space") {
            dismiss()
            app.openTeamSpace(team)
          }
          .disabled(model.dirty || model.saving || showSource || model.incoming != nil)
        }
        exitButton
      }
    }
    .padding(AppLayout.Padding.xl)
    .frame(width: 720, height: 560)
    .buttonStyle(.lensQuiet)
    .disabled(model.busy)
    .interactiveDismissDisabled(model.dirty || model.busy || model.saving || showSource)
    .sheet(isPresented: Binding(get: { review != nil }, set: {
      if !$0 {
        review = nil
      }
    })) {
      VStack(alignment: .leading, spacing: AppLayout.Padding.md) {
        Text("Rules and Collections").font(.headline)
        ScrollView {
          Text(review ?? "").font(.appMonoSmall).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        Button("Done") { review = nil }
          .buttonStyle(.lensQuiet)
          .keyboardShortcut(.cancelAction)
          .accessibilityIdentifier("team-copy-preview-done")
      }.padding(AppLayout.Padding.xl).frame(width: 640, height: 480)
        .buttonsIgnoreActivatingClick()
    }
    .task(id: model.draft) {
      do {
        try await Task.sleep(for: .milliseconds(350))
        if !model.busy {
          try model.checkpoint()
        }
      } catch is CancellationError { return }
      catch { model.error = error.localizedDescription }
    }
    .onChange(of: model.live) { _, _ in
      do { try model.checkpoint() } catch { model.error = error.localizedDescription }
    }
    .onDisappear {
      workspace?.reconcile()
      Task { await app.refreshTeamSpaces() }
      do { try model.checkpoint() } catch { model.error = error.localizedDescription }
    }
    .task(id: cursorRoom) {
      await cursors.connect(room: cursorRoom, model: model)
    }
    .task(id: model.live) {
      guard workspace == nil else { return }
      while model.live, !Task.isCancelled {
        try? await Task.sleep(for: .seconds(1))
        if !Task.isCancelled {
          await model.sendLiveEdits()
        }
      }
    }
    .task {
      if workspace != nil {
        page = initialPage ?? (model.incoming == nil && model.error == nil && (!model.dirty || model.live) ? .members : .draft)
        return
      }
      if app.teamPin != nil {
        page = .local
      }
      await model.run { try await model.load(prefer: app.teamPin?.team) }
    }
    .onChange(of: model.state?.id) { _, next in
      if next == nil, let workspace {
        workspace.reconcile(); dismiss()
      }
      showSource = false
      source = ""
      sourceBase = nil
      resolving = nil
      review = nil
      preview = nil
      selection = nil
      member = ""
      editor = false
    }
    .onChange(of: app.pendingTeamInvite) { inviteOpened() }
    .onChange(of: app.teamUserID) { _, _ in dismiss() }
    .onChange(of: app.activeSpaceId) { _, _ in dismiss() }
    .task(id: model.state?.id) {
      guard workspace == nil, let team = model.state?.id else { return }
      while !Task.isCancelled {
        do { try await model.client.watch(team) { await model.refresh(team) } }
        catch {
          if Task.isCancelled {
            return
          }
        }
        try? await Task.sleep(for: .seconds(5))
      }
    }
    .task(id: model.state?.id) {
      guard workspace == nil, let team = model.state?.id else { return }
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(10))
        if !Task.isCancelled {
          await model.refresh(team)
        }
      }
    }
  }

  private func run(_ work: @escaping @MainActor () async throws -> Void) {
    Task { await model.run(work) }
  }

  @ViewBuilder
  private var exitButton: some View {
    switch panelExit {
    case let .done(isEnabled):
      Button("Done") { doneButtonTapped() }
        .keyboardShortcut(.cancelAction)
        .disabled(!isEnabled)

    case let .saveOnMac(isEnabled):
      Button("Close & Save on Mac") { run { try model.checkpoint(); dismiss() } }
        .keyboardShortcut(.cancelAction)
        .disabled(!isEnabled)
    }
  }

  private func doneButtonTapped() {
    dismiss()
    if openOnDone, workspace == nil, let team = model.state, app.teamPin == nil {
      app.openTeamSpace(team)
    }
  }

  private func inviteOpened() {
    guard
      app.pendingTeamInvite != nil, review == nil,
      !creating, !showSource, !model.dirty, !model.saving, !model.busy
    else { return }
    dismiss()
  }

  private func pasteInviteButtonTapped() {
    guard
      let text = TeamInvite.pasteboard.string(forType: .string),
      let invite = TeamInvite(in: text)
    else {
      model.error = TeamSpaceClient.Failure.invalidInvite.localizedDescription
      return
    }
    model.error = nil
    app.pendingTeamInvite = invite
    dismiss()
  }

  private func startCreating() {
    creating = true
    confirmed = false
    inspected = false
    seed = nil
    teamName = app.activeSpace?.name ?? ""
  }

  private func prepareCopy() async throws {
    let copy = try await app.teamCopy(of: model.host)
    credentialWarning = copy.needsCredentialReview
    inspected = false
    confirmed = false
    seed = copy
  }

  private func json(_ document: TeamDocument) throws -> String {
    try document.reviewJSON()
  }

  private var createForm: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.md) {
      TextField("Team Space name", text: $teamName)
      Text("Start empty or make a one-time copy of this Space’s rules and request templates. Changes won’t sync back to iCloud.")
      if let seed {
        Text("\(seed.ruleIDs.count) rules · \(seed.collections.count) collections")
        Button("Preview Copy") { run { review = try json(seed); inspected = true } }
        if credentialWarning {
          Label(
            "Possible credentials found. Check URLs, headers and bodies before sharing.",
            systemImage: "exclamationmark.triangle",
          )
          .foregroundStyle(.orange)
        }
        Text(
          "Everyone you add can read response bodies, URLs, headers and request bodies. Remove secrets first. Auth settings, environment values and file bindings stay here."
        )
        Toggle("I’ve reviewed this content for credentials and private data", isOn: $confirmed).toggleStyle(.lensCheckbox)
          .disabled(!inspected)
        Button("Use Empty Draft") { self.seed = nil; confirmed = false }
      } else if app.spaceAccess(for: model.host) == .personal {
        Button("Copy Rules and Collections from This Space") {
          run { try await prepareCopy() }
        }
      }
      HStack {
        Button("Cancel") { creating = false }
        Button("Create Team Space") {
          run {
            try await model.create(name: teamName, document: seed ?? TeamDocument())
            seed = nil
            creating = false
            openOnDone = true
            page = .members
          }
        }.buttonStyle(.lensPrimary)
          .disabled(teamName.trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty || (seed != nil && (!inspected || !confirmed)))
      }
    }
  }

  @ViewBuilder
  private var draftView: some View {
    if let state = model.state {
      HStack {
        Text("\(model.draft.ruleIDs.count) rules · \(model.draft.collections.count) collections")
        Spacer()
        if !showSource {
          if state.role != .viewer {
            Toggle("Available offline", isOn: Binding(get: { model.keepOffline }, set: { enabled in
              model.keepOffline = enabled
              do { try model.checkpoint() }
              catch { model.keepOffline = !enabled; model.error = error.localizedDescription }
            })).toggleStyle(.lensCheckbox)
              .lensTooltip("Keep a copy on this Mac to edit while disconnected. Pending edits are always kept.")
              .disabled(model.incoming != nil || model.saving)
            Toggle("Live edits", isOn: $model.live).toggleStyle(.lensSwitch)
              .lensTooltip(
                "Save changes to the shared draft every second. Everyone on the team can read them. Editors using Live edits can see your cursor."
              )
              .disabled(model.saving || model.incoming != nil)
          }
          Button("Space JSON") {
            run {
              model.live = false
              resolving = nil
              sourceBase = model.draft
              source = try json(model.draft)
              showSource = true
            }
          }
          if state.role != .viewer {
            Button("Add Mock") {
              let rule = MapLocalRule(
                isEnabled: false,
                name: "New Mock",
                matchPattern: "https://example.invalid/*",
                matchMethod: "GET",
                responseSource: .inlineBody,
                responseBody: "{}",
                responseContentType: "application/json",
              )
              model.draft.mapLocal.append(rule)
              selection = rule.id
            }
          }
        }
      }
      if showSource {
        BodyEditor(text: $source, format: .constant(.json), formats: [.json], height: nil, accessibilityLabel: Text("Space JSON"))
          .disabled(state.role == .viewer)
        HStack {
          Button("Cancel") { showSource = false }
          if state.role != .viewer {
            if let remote = resolving?.document {
              Button("View Server Draft") { run { review = try json(remote) } }
            }
            Button(resolving == nil ? "Update Draft Locally" : "Use Edited JSON Locally") {
              run {
                let doc = try JSONDecoder().decode(TeamDocument.self, from: Data(source.utf8))
                try doc.validate(publishing: false)
                guard sourceBase == model.draft else { throw TeamSpaceClient.Failure.stale }
                if let resolving {
                  try model.resolve(doc, against: resolving.revision)
                } else {
                  model.draft = doc
                }
                showSource = false
              }
            }
          }
        }
      } else {
        HStack(alignment: .top, spacing: AppLayout.Padding.md) {
          List(model.draft.mapLocal, selection: $selection) { rule in
            Text(rule.name).lineLimit(1).tag(rule.id)
          }.listStyle(.inset).frame(width: 190)
          if let id = selection, model.draft.mapLocal.contains(where: { $0.id == id }) {
            TeamMockEditor(
              rule: Binding(
                get: { model.draft.mapLocal.first(where: { $0.id == id }) ?? MapLocalRule(name: "") },
                set: { model.updateMock($0) },
              ),
              peerCarets: cursors.offsets(rule: id, model: model),
              onCaret: { offset, composing in
                if composing {
                  model.composingRule = id
                } else if model.composingRule == id {
                  model.composingRule = nil
                }
                cursors.select(rule: id, offset: offset)
              },
            )
            .id(id).disabled(state.role == .viewer || model.incoming?.role == .viewer)
          } else {
            Text("Select a mock to edit its response. Open Space JSON to see all rules and collection templates.")
              .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
          }
        }
        if let next = model.incoming, let remote = next.document {
          HStack {
            Text(next.role == .viewer
              ? "You no longer have editing access. Copy your changes before reloading."
              : "Overlapping edits. Compare both drafts before choosing.").foregroundStyle(.orange)
            Button("View Server Draft") { run { review = try json(remote) } }
            Button("View My Draft") { run { review = try json(model.draft) } }
          }
        }
        HStack {
          if model.saving {
            Text("Saving draft…")
          } else if model.dirty || model.incoming != nil {
            Button(model.incoming == nil ? "Discard Edits" : "Use Remote Draft") { run { try model.reload() } }
            Spacer()
            if model.incoming?.role != .viewer, model.incoming != nil {
              Button("Resolve in Space JSON") {
                run {
                  model.live = false
                  resolving = model.incoming
                  sourceBase = model.draft
                  source = try json(model.draft)
                  showSource = true
                }
              }
            }
            Button("Save Draft") { run { try await model.save() } }
              .buttonStyle(.lensPrimary).disabled(model.incoming != nil || state.role == .viewer || model.offline)
          } else if state.role == .owner, !model.offline {
            Text("Publishing leaves all running versions unchanged.").foregroundStyle(.secondary)
            Spacer()
            Button("Publish Space") { run { try await model.publish(); page = .versions } }.buttonStyle(.lensPrimary)
          }
        }
      }
    } else {
      Text("Create a Team Space or ask an owner to add your Lens user ID.").foregroundStyle(.secondary)
    }
  }

  @ViewBuilder
  private var versions: some View {
    if workspace != nil, model.state?.role == .owner {
      Button("Publish Space") { run { try await model.publish() } }
        .disabled(model.saving || model.offline || model.dirty || model.incoming != nil)
    }
    if let state = model.state, state.role != .viewer {
      TeamDraftHistory(model: model) { page = .draft }
        .id(state.id)
        .disabled(model.saving || model.offline || model.dirty || model.incoming != nil)
    }
    if let state = model.state, state.latest > 0 {
      HStack(alignment: .top) {
        List {
          ForEach((1 ... state.latest).reversed(), id: \.self) { version in
            Button("Version \(version)") {
              run { preview = try await model.release(version, replacing: app.teamPin) }
            }
          }
        }.listStyle(.inset).frame(width: 150)
        if let preview, preview.team == state.id {
          VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
            Text("\(preview.name) v\(preview.version)").font(.headline)
            if workspace == nil {
              Text("This pauses personal rules. Existing switches carry over within this team. New rules start off.")
                .foregroundStyle(.secondary)
            }
            Button("Preview Version JSON") { run { review = try json(preview.document) } }
            ScrollView { contents(preview, editable: false) }
            if workspace == nil {
              Button("Apply Version") {
                run {
                  try app.applyTeamPin(
                    TeamPin(
                      team: preview.team,
                      name: preview.name,
                      version: preview.version,
                      document: preview.document,
                      replacing: app.teamPin,
                    ),
                    in: model.host,
                    user: model.client.user,
                  )
                  page = .local
                }
              }.buttonStyle(.lensPrimary)
            }
          }
        } else {
          if workspace == nil {
            Text("Select a version to preview it before applying.").foregroundStyle(.secondary)
          }
        }
      }
    } else {
      Text("Published versions will appear here.")
    }
  }

  @ViewBuilder
  private var local: some View {
    if let pin = app.teamPin {
      Button("Preview Applied JSON") { run { review = try json(pin.document) } }
      ScrollView { contents(pin, editable: true) }
      Button("Resume Personal Rules") { run { try app.applyTeamPin(nil, in: model.host, user: model.client.user) } }
    } else {
      Text("Select a published version to run on this Mac.")
    }
  }

  private func contents(_ pin: TeamPin, editable: Bool) -> some View {
    let doc = pin.document
    return LazyVStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      ForEach(doc.mapLocal) { item in
        row(pin, item.id, "\(item.statusCode) · \(item.name)", editable)
        Text(item.matchPattern ?? "").font(.appMonoSmall).foregroundStyle(.secondary)
      }
      ForEach(doc.rewrite) { item in row(pin, item.id, "Rewrite · \(item.name)", editable) }
      ForEach(doc.breakpoints) { item in row(pin, item.id, "Breakpoint · \(item.name)", editable) }
      ForEach(doc.collections) { collection in
        Text(collection.name).font(.headline)
        ForEach(collection.requests) { item in
          HStack {
            Text("\(item.method) · \(item.name)")
            if editable {
              Button("Open Copy") {
                app.appStore.send(.requestWindow(.open(item.copy)))
              }
            }
          }
        }
      }
    }
  }

  @ViewBuilder
  private func row(_ pin: TeamPin, _ id: UUID, _ name: String, _ editable: Bool) -> some View {
    if editable {
      Toggle(name, isOn: Binding(get: { app.teamPin?.enabled.contains(id) == true }, set: { on in
        guard var next = app.teamPin, next.team == pin.team, next.version == pin.version else { return }
        if on {
          next.enabled.insert(id)
        } else {
          next.enabled.remove(id)
        }
        do { try app.applyTeamPin(next, in: model.host, user: model.client.user) }
        catch { model.error = error.localizedDescription }
      })).toggleStyle(.lensSwitch)
    } else {
      Text(name)
    }
  }

  private var members: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: AppLayout.Padding.md) {
        if let state = model.state {
          let locked = model.dirty || model.offline || model.saving || model.incoming != nil
          TeamAccessActions(model: model, state: state)
            .id(state.id)
            .disabled(locked)
          if let roster = TeamRoster(state, user: model.client.user) {
            TeamPeopleList(
              roster: roster,
              changeAccess: state.role == .owner ? { changeAccess($0, to: $1) } : nil,
              editProfile: nil,
            ).disabled(locked)
          }
          if state.role == .owner {
            Text(
              "Team members can read the draft and all versions. Editors can also save changes. Removing access keeps existing copies on their Mac."
            ).foregroundStyle(.secondary)
            HStack {
              TextField("Member’s Lens user ID", text: $member)
              TeamAccessPicker(editor: $editor)
              Button("Invite") { inviteButtonTapped() }
                .disabled(UUID(uuidString: member) == nil || UUID(uuidString: member) == model.client.user || locked)
            }
          }
        }
        CopyButton("Copy My User ID") { model.client.user.uuidString }
      }.frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private func inviteButtonTapped() {
    guard let id = UUID(uuidString: member) else { return }
    changeAccess(id, to: editor ? "editor" : "viewer")
  }

  private func changeAccess(_ id: UUID, to role: String) {
    run {
      try await model.member(id.uuidString, role: role)
      member = ""
    }
  }
}

private struct TeamMockEditor: View {
  @Binding var rule: MapLocalRule
  let peerCarets: [Int]
  let onCaret: (Int?, Bool) -> Void

  private var format: Binding<CodeEditorFormat> {
    Binding(get: {
      let type = rule.responseContentType
      return .detect(body: type == nil ? rule.responseBody ?? "" : "", contentType: type)
    }, set: { value in
      rule.responseContentType = value.contentType ?? "text/plain"
    })
  }

  var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      TextField("Mock name", text: $rule.name)
      HStack {
        TextField("Method", text: Binding(get: { rule.matchMethod ?? "" }, set: { rule.matchMethod = $0.isEmpty ? nil : $0 }))
          .frame(width: 80)
        TextField("URL pattern", text: Binding(get: { rule.matchPattern ?? "" }, set: { rule.matchPattern = $0 }))
        TextField("Status", value: $rule.statusCode, format: .number.grouping(.never)).frame(width: 64)
      }
      BodyEditor(
        text: Binding(get: { rule.responseBody ?? "" }, set: { rule.responseBody = $0 }),
        format: format,
        height: nil,
        accessibilityLabel: Text("Mock response"),
        peerCarets: peerCarets,
        onCaret: onCaret,
        detectsJSON: false,
      )
      if !peerCarets.isEmpty {
        Label("Other cursors in this response · \(peerCarets.count)", systemImage: "person.2")
          .font(.callout).foregroundStyle(.secondary)
      }
    }
    .onDisappear { onCaret(nil, false) }
  }
}
