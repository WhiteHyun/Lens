import AppKit
import ButtonsUI
import DesignTokens
import LensAccountClient
import ProfileUI
import SwiftUI
import ToastUI
import TooltipUI

extension TeamState {
  nonisolated struct Person: Codable, Equatable, Identifiable {
    let id: UUID
    let role: Role
    var name: String?
    var emoji: String?
  }
}

nonisolated struct TeamRoster: Equatable {
  let people: [TeamState.Person]
  let user: UUID

  init?(_ team: TeamState, user: UUID) {
    self.user = user
    if let people = team.people {
      self.people = people
    } else if team.role == .owner, let members = team.members {
      people = [.init(id: user, role: .owner)] + members.map { .init(id: $0.id, role: $0.role) }
    } else {
      return nil
    }
  }

  static func name(of id: UUID, in roster: TeamRoster?) -> String {
    let start = String(id.uuidString.prefix(4))
    guard let roster, let person = roster.people.first(where: { $0.id == id }), let name = person.name else {
      return roster?.user == id ? String(localized: "You") : String(localized: "Member \(start)")
    }
    let shares = roster.people.contains { $0.id != id && $0.name?.caseInsensitiveCompare(name) == .orderedSame }
    return shares ? "\(name) · \(start)" : name
  }
}

struct TeamPeopleList: View {
  let roster: TeamRoster
  let changeAccess: ((UUID, String) -> Void)?
  let editProfile: (() -> Void)?
  @State private var removing: UUID?

  var body: some View {
    LazyVStack(spacing: 0) {
      ForEach(roster.people) { person in
        row(person)
      }
    }
    .onChange(of: roster) { _, _ in removing = nil }
  }

  private func row(_ person: TeamState.Person) -> some View {
    let name = TeamRoster.name(of: person.id, in: roster)
    return HStack(spacing: AppLayout.Padding.sm) {
      ProfileAvatar(name: person.name, emoji: person.emoji)
      Text(verbatim: name).lineLimit(1).truncationMode(.tail).lensTooltip(verbatim: name)
      if person.id == roster.user, person.name != nil {
        Text("You").foregroundStyle(.secondary).fixedSize()
      }
      Spacer(minLength: 0)
      trailing(person)
    }
    .frame(height: 36)
    .contentShape(Rectangle())
    .contextMenu { copyID(person.id) }
    .accessibilityElement(children: .contain)
  }

  @ViewBuilder
  private func trailing(_ person: TeamState.Person) -> some View {
    if person.id == roster.user {
      if let editProfile {
        Button(person.name == nil ? "Add Your Name" : "Edit", action: editProfile)
          .buttonStyle(.lensQuiet)
          .accessibilityIdentifier("team-edit-profile")
      }
      Text(person.role.displayName).foregroundStyle(.secondary).fixedSize()
    } else if let changeAccess, person.role != .owner {
      if removing == person.id {
        Button("Cancel") { removing = nil }.fixedSize()
        Button("Remove Access", role: .destructive) { changeAccess(person.id, "revoke") }.fixedSize()
      } else {
        Menu(person.role.displayName) {
          Button("Viewer") { changeAccess(person.id, "viewer") }.disabled(person.role == .viewer)
          Button("Editor") { changeAccess(person.id, "editor") }.disabled(person.role == .editor)
          Divider()
          copyID(person.id)
          Divider()
          Button("Remove Access", role: .destructive) { removing = person.id }
        }.fixedSize()
      }
    } else {
      Text(person.role.displayName).foregroundStyle(.secondary).fixedSize()
    }
  }

  private func copyID(_ id: UUID) -> some View {
    Button("Copy User ID") { copyUserIDButtonTapped(id) }
  }

  private func copyUserIDButtonTapped(_ id: UUID) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(id.uuidString, forType: .string)
    ToastCenter.shared.show(String(localized: "Copied User ID"), topic: .copied)
  }
}

struct TeamNameQuestion: View {
  @Binding var profile: LensProfile

  static var suggestion: LensProfile {
    LensProfile(name: NSFullUserName()).cleaned
  }

  var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.xs) {
      Text("Your Name").font(.appHeadline)
      ProfileFields(name: $profile.typedName, emoji: $profile.emoji)
      Text("Everyone in your teams sees it. You can change it in Settings.")
        .font(.appCaption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
  }
}

extension AppState {
  var needsProfileName: Bool {
    profile.map { $0.name == nil } ?? false
  }
}
