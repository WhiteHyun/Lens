import AlertUI
import AppKit
import ButtonsUI
import DesignTokens
import LensAccountClient
import SwiftUI

extension TeamInvite {
  @MainActor
  static var pasteboard: NSPasteboard {
    #if DEBUG
    let environment = ProcessInfo.processInfo.environment
    if
      environment["LENS_TEST_ISOLATION"] == "1",
      let name = environment["LENS_TEAM_TEST_BOARD"],
      let id = UUID(uuidString: name) {
      return NSPasteboard(name: .init("Lens.team-test." + id.uuidString))
    }
    #endif
    return .general
  }
}

struct TeamInviteReview: View {
  let invite: TeamInvite
  let model: TeamSpaceModel
  let close: (TeamState?) -> Void
  @Environment(AppState.self) private var app
  @State private var preview: TeamInvite.Preview?
  @State private var issue: String?
  @State private var profile: LensProfile = TeamNameQuestion.suggestion

  var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.lg) {
      VStack(alignment: .leading, spacing: AppLayout.Padding.md) {
        Text("Team invitation").font(.title2.weight(.semibold))
        details
        if let error = model.error {
          Text(error).foregroundStyle(.red).textSelection(.enabled)
        }
      }
      .fixedSize(horizontal: false, vertical: true)
      buttons
    }
    .padding(AppLayout.Padding.xl)
    .frame(width: 400)
    .disabled(model.busy)
    .interactiveDismissDisabled(model.busy)
    .task { await loadPreview() }
  }

  @ViewBuilder
  private var details: some View {
    if let issue {
      Text(issue).foregroundStyle(.red).textSelection(.enabled)
    } else if let preview {
      Text(preview.name).font(.headline)
      if let owner = preview.owner {
        Text("Invited by \(owner)").foregroundStyle(.secondary)
      }
      if preview.role == .editor {
        Text("You can edit this team’s draft and read published versions.")
      } else {
        Text("You can read this team’s draft and published versions.")
      }
      Text("Expires \(Date(timeIntervalSince1970: preview.expires).formatted())")
        .foregroundStyle(.secondary)
      if app.needsProfileName {
        TeamNameQuestion(profile: $profile)
      }
    } else {
      ProgressView().controlSize(.small)
    }
  }

  private var buttons: some View {
    HStack(spacing: AppLayout.Padding.sm) {
      if model.busy {
        ProgressView().controlSize(.small)
      }
      Spacer()
      Button("Cancel", role: .cancel) { close(nil) }
        .buttonStyle(.lensQuiet)
        .keyboardShortcut(.cancelAction)
      if let preview {
        Button("Join Team") { joinButtonTapped(preview) }
          .buttonStyle(.lensPrimary)
      }
    }
  }

  private func loadPreview() async {
    do { preview = try await model.previewInvite(invite) }
    catch {
      if !Task.isCancelled {
        issue = error.localizedDescription
      }
    }
  }

  private func joinButtonTapped(_ preview: TeamInvite.Preview) {
    Task {
      await model.run {
        if app.needsProfileName, profile.cleaned.name != nil {
          try await app.saveProfile(profile)
        }
        try await model.join(invite, preview: preview)
        close(model.state)
      }
    }
  }
}

struct TeamAccessActions: View {
  let model: TeamSpaceModel
  let state: TeamState
  @State private var transferTarget: UUID?
  @State private var transferring = false
  @State private var leaving = false
  @State private var deleting = false
  @State private var name = ""

  private var roster: TeamRoster? {
    TeamRoster(state, user: model.client.user)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      if state.role == .owner {
        TeamInviteControls(model: model, showRevoke: true)
          .frame(maxWidth: 340)
        HStack {
          if let members = state.members, !members.isEmpty {
            Menu("Transfer Ownership…") {
              ForEach(members) { member in
                Button(TeamRoster.name(of: member.id, in: roster)) {
                  transferTarget = member.id
                  transferring = true
                }
              }
            }.fixedSize()
          }
          Button("Delete Team…", role: .destructive) {
            name = ""
            deleting = true
          }
        }
      } else {
        Button("Leave Team…", role: .destructive) { leaving = true }
      }
      Divider()
    }
    .lensAlert(
      isPresented: $transferring,
      title: { "Transfer ownership?" },
      message: {
        "The new owner will be \(transferTarget.map { TeamRoster.name(of: $0, in: roster) } ?? ""). You’ll become an editor and the current invite link will expire."
      },
      primaryTitle: "Transfer",
      primaryRole: .destructive,
      cancelTitle: "Cancel",
      onPrimary: {
        if let transferTarget {
          run { try await model.transfer(to: transferTarget) }
        }
      },
    )
    .lensAlert(
      isPresented: $leaving,
      title: { "Leave this team?" },
      message: { "You’ll need a new invitation to return. Applied versions stay on this Mac." },
      primaryTitle: "Leave Team",
      primaryRole: .destructive,
      cancelTitle: "Cancel",
      onPrimary: { run { try await model.removeTeam(named: nil) } },
    )
    .lensInputAlert(
      isPresented: $deleting,
      title: { "Delete this team?" },
      message: {
        "Type “\(state.name)” to permanently delete the draft, history and releases for everyone. Copies on other Macs will remain."
      },
      text: $name,
      placeholder: "Team Space name",
      primaryTitle: "Delete Team",
      onPrimary: {
        let confirmation = name
        run {
          guard confirmation == state.name else { throw TeamSpaceClient.Failure.invalid }
          try await model.removeTeam(named: confirmation)
        }
      },
      onCancel: { name = "" },
    )
  }

  private func run(_ work: @escaping @MainActor () async throws -> Void) {
    Task {
      await model.run {
        guard model.state?.id == state.id else { throw TeamSpaceClient.Failure.stale }
        try await work()
      }
    }
  }
}

struct TeamDraftHistory: View {
  let model: TeamSpaceModel
  let restored: () -> Void
  @State private var revisions: [TeamRevision] = []
  @State private var expanded = false

  private var roster: TeamRoster? {
    model.state.flatMap { TeamRoster($0, user: model.client.user) }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      Button("Recent Drafts") {
        if expanded {
          expanded = false
        } else {
          Task {
            await model.run {
              revisions = try await model.history()
              expanded = true
            }
          }
        }
      }
      if expanded {
        Text("Up to five earlier drafts. Restoring turns off Live edits. Review your draft before saving.")
          .font(.callout).foregroundStyle(.secondary)
        if revisions.isEmpty {
          Text("No earlier drafts.").foregroundStyle(.secondary)
        }
        ForEach(revisions) { item in
          HStack {
            Text("Revision \(item.revision)")
            if let author = item.author {
              Text(verbatim: TeamRoster.name(of: author, in: roster)).lineLimit(1)
            }
            Spacer()
            if let saved = item.saved {
              Text(Date(timeIntervalSince1970: saved), style: .time).font(.callout)
            }
            Button("Restore Locally") {
              Task {
                await model.run {
                  try await model.restoreDraft(item)
                  restored()
                }
              }
            }
          }
        }
      }
    }
  }
}

struct TeamAccessPicker: View {
  @Binding var editor: Bool

  var body: some View {
    Picker("Link access", selection: $editor) {
      Text("Can view").tag(false)
      Text("Can edit").tag(true)
    }
    .pickerStyle(.menu)
    .labelsHidden()
    .buttonStyle(.automatic)
    .tint(.primary)
    .frame(width: 114)
  }
}

struct TeamInviteControls: View {
  let model: TeamSpaceModel
  var showRevoke = false
  @State private var editor = false
  private var copied: Bool {
    model.issuedInviteFor != nil && model.issuedInviteFor == model.state?.id
  }

  @State private var replacing = false
  @State private var status = ""

  var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      if replacing {
        Text("The previous link will stop working.")
        HStack {
          Spacer()
          Button("Cancel") { replacing = false }.buttonStyle(.lensQuiet)
          Button("Copy New Link", action: copy).buttonStyle(.lensPrimary)
        }
      } else {
        HStack(spacing: AppLayout.Padding.sm) {
          TeamAccessPicker(editor: $editor)
          Button {
            if copied {
              replacing = true
            } else {
              copy()
            }
          } label: {
            HStack {
              Image(systemName: "link")
              if copied {
                Text("Copy New Link")
              } else {
                Text("Copy Invite Link")
              }
            }.frame(maxWidth: .infinity)
          }.buttonStyle(.lensPrimary)
        }
        HStack(alignment: .firstTextBaseline) {
          Group {
            if status.isEmpty {
              Text("One use · 24 hours · Replaces the last link")
            } else {
              Text(status)
            }
          }
          .fixedSize(horizontal: false, vertical: true)
          Spacer(minLength: 0)
          if copied || showRevoke {
            Button("Revoke Link") {
              Task {
                await model.run {
                  try await model.cancelInvite()
                  model.issuedInviteFor = nil
                  status = String(localized: "Invite link revoked")
                }
              }
            }.buttonStyle(.plain).hoverHighlight().allowsWindowActivationEvents(false)
          }
        }.font(.appCaption).foregroundStyle(.secondary)
      }
    }
  }

  private func copy() {
    Task {
      await model.run {
        let invite = try await model.invite(editor: editor)
        model.issuedInviteFor = model.state?.id
        let board = TeamInvite.pasteboard
        board.clearContents()
        guard board.setString(invite.link, forType: .string) else { throw TeamSpaceClient.Failure.unavailable }
        replacing = false
        status = String(
          localized: "Copied. If it can't be clicked, use Team Spaces… › Paste Invite Link in a personal Space's menu."
        )
      }
    }
  }
}
