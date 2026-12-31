import AppKit
import ButtonsUI
import DesignTokens
import LensAccountClient
import LensDatabase
import LensFoundation
import LensPersistence
import ProfileUI
import ProxyEngine
import SQLiteData
import SwiftUI
import TooltipUI

extension AppState {
  func teamCopy(of host: UUID) async throws -> TeamDocument {
    guard let persistence, activeSpaceId == host, spaceAccess(for: host) == .personal else {
      throw TeamSpaceClient.Failure.unavailable
    }
    return try await persistence.database.read { db in try TeamDocument.seed(space: host, db: db) }
  }
}

extension TeamDocument {
  func reviewJSON() throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return try String(decoding: encoder.encode(self), as: UTF8.self)
  }
}

struct TeamSpacePopover: View {
  private enum Page { case home, review, members, invite, profile }

  @Environment(AppState.self) private var app
  @Environment(\.colorScheme) private var scheme
  @Environment(\.dismiss) private var dismiss
  @State private var model: TeamSpaceModel
  @State private var page: Page = .home
  @State private var name: String
  @State private var seed: TeamDocument?
  @State private var memberID = ""
  @State private var editor = false
  @State private var profile: LensProfile = TeamNameQuestion.suggestion
  private let workspace: TeamWorkspace?
  private let empty: Bool
  private let open: (TeamSpacePanel.Page) -> Void
  private let editTheme: () -> Void
  private let created: (TeamState) -> Void

  init(
    space: Space,
    user: UUID,
    session: AuthSessionStore,
    workspace: TeamWorkspace?,
    empty: Bool,
    open: @escaping (TeamSpacePanel.Page) -> Void,
    editTheme: @escaping () -> Void,
    created: @escaping (TeamState) -> Void,
  ) {
    self.empty = empty
    self.workspace = workspace
    self.open = open
    self.editTheme = editTheme
    self.created = created
    _model = State(initialValue: workspace?.model ?? TeamSpaceModel(user: user, host: space.id, session: session))
    _name = State(initialValue: empty ? "" : space.name)
  }

  private var title: String {
    switch page {
    case .home: workspace == nil ? String(localized: "Create Team Space") : model.state?.name ?? name
    case .review: String(localized: "Review Shared Content")
    case .members: String(localized: "Members")
    case .invite: String(localized: "Invite by User ID")
    case .profile: String(localized: "Your Name")
    }
  }

  private var roster: TeamRoster? {
    model.state.flatMap { TeamRoster($0, user: model.client.user) }
  }

  private var locked: Bool {
    model.busy || model.dirty || model.saving || model.offline || model.incoming != nil
  }

  var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.md) {
      HStack(spacing: AppLayout.Padding.sm) {
        if page != .home {
          Button { backButtonTapped() } label: {
            Label("Back", systemImage: "chevron.left")
          }.accessibilityIdentifier("team-back")
        }
        Text(title).font(.headline).lineLimit(1).lensTooltip(verbatim: title)
        Spacer()
        if model.busy {
          ProgressView().controlSize(.small)
        }
        if let workspace, page == .home {
          Menu {
            Button("Edit Theme Color…", systemImage: "paintpalette", action: editTheme)
            Button("Version History", systemImage: "clock.arrow.circlepath") { open(.versions) }
            if model.state?.role == .owner {
              Button("Invite by User ID", systemImage: "person.badge.plus") { page = .invite }
            }
            Divider()
            Button("Advanced Settings", systemImage: "gearshape") { open(.draft) }
            Button("Manage Access", systemImage: "person.2") { open(.members) }
          } label: {
            Label("Team Settings", systemImage: "ellipsis")
              .frame(width: 22, height: 22)
              .contentShape(Rectangle())
          }
          .menuStyle(.button)
          .buttonStyle(.plain)
          .menuIndicator(.hidden)
          .fixedSize()
          .padding(.vertical, -4)
          .accessibilityIdentifier("team-options")
          .disabled(workspace.closed)
        }
        Button { dismiss() } label: { Label("Close", systemImage: "xmark") }
          .keyboardShortcut(.cancelAction)
          .accessibilityIdentifier("team-close")
      }
      .labelStyle(.iconOnly)
      .buttonStyle(.plain)
      .disabled(model.busy)

      if let workspace, let team = model.state {
        if workspace.hasIssue {
          Button { open(.draft) } label: {
            Label(workspace.status, systemImage: "exclamationmark.triangle")
              .lineLimit(2).truncationMode(.middle)
          }.buttonStyle(.lensQuiet)
        }
        switch page {
        case .home, .review: home(team)
        case .members: members(team)
        case .invite: invitation
        case .profile: ownName
        }
      } else if workspace == nil {
        copyForm
      }
      if let error = model.error {
        Text(error).foregroundStyle(.red).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
      }
    }
    .font(.appBody)
    .buttonStyle(.plain)
    .padding(AppLayout.Padding.lg)
    .frame(width: 344, alignment: .leading)
    .fixedSize(horizontal: false, vertical: true)
    .background(LensInk.panel(scheme).ignoresSafeArea())
    .interactiveDismissDisabled(model.busy)
    .task {
      if app.profile == nil {
        Task { await app.refreshProfile() }
      }
      if let workspace {
        await workspace.refresh(includeMembers: true)
      } else if !empty {
        await model.run { seed = try await app.teamCopy(of: model.host) }
      }
    }
    .onChange(of: model.state?.role) { _, _ in page = .home }
  }

  private func backButtonTapped() {
    page = page == .invite || page == .profile ? .members : .home
  }

  private var trimmedName: String {
    name.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private func create(_ document: TeamDocument) {
    Task {
      await model.run {
        guard
          app.teamUserID == model.client.user, app.activeSpaceId == model.host,
          empty || app.spaceAccess(for: model.host) == .personal
        else { throw TeamSpaceClient.Failure.denied }
        if app.needsProfileName, profile.cleaned.name != nil {
          try await app.saveProfile(profile)
        }
        try await model.create(name: trimmedName, document: document)
        guard let team = model.state, app.teamUserID == model.client.user else { return }
        if app.activeSpaceId == model.host {
          created(team)
        } else {
          await app.refreshTeamSpaces()
        }
      }
    }
  }

  @ViewBuilder
  private var copyForm: some View {
    if let seed, page == .review {
      TeamCopyReview(document: seed) { create(seed) }.disabled(model.busy)
    } else {
      TextField("Team Space name", text: $name).textFieldStyle(.roundedBorder)
      if let seed {
        VStack(alignment: .leading, spacing: AppLayout.Padding.xs) {
          Text("\(seed.ruleIDs.count) rules · \(seed.collections.count) collections").font(.appHeadline)
          Text("Your personal Space stays unchanged.").foregroundStyle(.secondary)
        }
      }
      if app.needsProfileName {
        TeamNameQuestion(profile: $profile)
      }
      HStack {
        Spacer()
        Button("Cancel") { dismiss() }.buttonStyle(.lensQuiet)
        if empty {
          Button("Create") { create(TeamDocument()) }.buttonStyle(.lensPrimary)
            .disabled(trimmedName.isEmpty || model.busy)
        } else {
          Button("Review Shared Content") { page = .review }
            .buttonStyle(.lensPrimary)
            .disabled(seed == nil || trimmedName.isEmpty || model.busy)
        }
      }.disabled(model.busy)
    }
  }

  @ViewBuilder
  private func home(_ team: TeamState) -> some View {
    if team.role == .owner {
      TeamInviteControls(model: model).disabled(locked)
    } else {
      Label(team.role.displayName, systemImage: "person").foregroundStyle(.secondary)
    }
    Divider()
    if let roster {
      Button { page = .members } label: {
        HStack {
          Label("Members (\(roster.people.count))", systemImage: "person.2")
          Spacer()
          Image(systemName: "chevron.right").foregroundStyle(.secondary)
        }.padding(.vertical, AppLayout.Padding.xs).contentShape(Rectangle())
      }.hoverHighlight().accessibilityIdentifier("team-members")
    }
    if team.role != .owner {
      Button("Edit Theme Color…", systemImage: "paintpalette", action: editTheme)
      Button("Version History", systemImage: "clock.arrow.circlepath") { open(.versions) }
    }
  }

  @ViewBuilder
  private func members(_ team: TeamState) -> some View {
    if let roster {
      ScrollView {
        TeamPeopleList(
          roster: roster,
          changeAccess: team.role == .owner ? { changeAccess($0, to: $1) } : nil,
          editProfile: app.profile == nil ? nil : { editProfileButtonTapped() },
        ).disabled(locked)
      }
      .frame(height: min(216, CGFloat(roster.people.count) * 36))
    }
    if team.role == .owner {
      Divider()
      Button("Invite by User ID", systemImage: "person.badge.plus") { page = .invite }
    }
  }

  @ViewBuilder
  private var invitation: some View {
    TextField("Member’s Lens user ID", text: $memberID).textFieldStyle(.roundedBorder)
    Text("They can copy it in Settings › Account & Sync.")
      .font(.appCaption).foregroundStyle(.secondary)
    HStack {
      TeamAccessPicker(editor: $editor)
      Spacer()
      Button("Invite") {
        guard let id = UUID(uuidString: memberID) else { return }
        changeAccess(id, to: editor ? "editor" : "viewer")
      }.buttonStyle(.lensPrimary)
        .disabled(locked || UUID(uuidString: memberID) == nil || UUID(uuidString: memberID) == model.client.user)
    }
  }

  @ViewBuilder
  private var ownName: some View {
    ProfileFields(name: $profile.typedName, emoji: $profile.emoji) { saveProfileButtonTapped() }
    Text("Shown to everyone in your Team Spaces.").font(.appCaption).foregroundStyle(.secondary)
    HStack {
      Spacer()
      Button("Cancel") { page = .members }.buttonStyle(.lensQuiet)
      Button("Save") { saveProfileButtonTapped() }.buttonStyle(.lensPrimary)
        .disabled(profile.cleaned == app.profile)
    }.disabled(model.busy)
  }

  private func editProfileButtonTapped() {
    profile = app.needsProfileName ? TeamNameQuestion.suggestion : app.profile ?? LensProfile()
    page = .profile
  }

  private func saveProfileButtonTapped() {
    guard profile.cleaned != app.profile else { return }
    Task {
      await model.run {
        try await app.saveProfile(profile)
        page = .members
      }
    }
  }

  private func changeAccess(_ id: UUID, to role: String) {
    Task {
      await model.run {
        try await model.member(id.uuidString, role: role)
        workspace?.reconcile()
        memberID = ""
        page = .members
      }
    }
  }
}

private struct TeamCopyReview: View {
  let document: TeamDocument
  let create: () -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var expanded = false
  @State private var content: String?
  @State private var showJSON = false
  @State private var confirmed = false

  var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      Text("Members can see URLs, headers and request and response bodies.")
      Text("Auth settings, environment values and file bindings stay here.").foregroundStyle(.secondary)
      if document.needsCredentialReview {
        Label(
          "Possible credentials found. Check URLs, headers and bodies before sharing.",
          systemImage: "exclamationmark.triangle",
        )
        .foregroundStyle(.orange)
      }
      Button {
        expanded.toggle()
        if expanded {
          content = try? document.reviewJSON()
        }
      } label: {
        HStack {
          Image(systemName: expanded ? "chevron.down" : "chevron.right")
          Text("\(document.ruleIDs.count) rules · \(document.collections.count) collections")
          Spacer()
        }.padding(.vertical, AppLayout.Padding.xs).contentShape(Rectangle())
      }.hoverHighlight().accessibilityIdentifier("team-copy-details")
      if expanded {
        if document.ruleIDs.isEmpty, document.collections.isEmpty {
          Text("This Space has no rules or collections.").foregroundStyle(.secondary)
        } else {
          ScrollView {
            Text(showJSON ? content ?? "" : document.reviewSummary).font(.appMonoSmall).textSelection(.enabled)
              .frame(maxWidth: .infinity, alignment: .leading)
          }.frame(height: 160)
          Toggle("Show full JSON", isOn: $showJSON).toggleStyle(.lensCheckbox)
        }
      }
      Toggle("I’ve reviewed this content for credentials and private data", isOn: $confirmed)
        .toggleStyle(.lensCheckbox).disabled(content == nil)
      HStack {
        Spacer()
        Button("Cancel") { dismiss() }.buttonStyle(.lensQuiet)
        Button("Create Team Copy", action: create).buttonStyle(.lensPrimary)
          .disabled(!confirmed || content == nil)
      }
    }
    .fixedSize(horizontal: false, vertical: true)
  }
}
