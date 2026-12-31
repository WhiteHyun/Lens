import ComposableArchitecture
import Foundation
import LensFoundation
import SpaceAccessClient
import ThemeUI

private nonisolated struct WorkspaceMutationEffectID: Hashable, Sendable {
  var spaceID: UUID
}

public nonisolated enum WorkspaceMutationNotice: Equatable, Sendable {
  case accessChangedToViewer
  case persistenceFailed(String, english: String? = nil)
  case sharedSpaceCannotBeDeleted
  case spaceUnavailable
  case synchronizationPending(String, english: String? = nil)

  public static func pending(_ settlement: WorkspaceMutationSettlement) -> Self? {
    guard let message = settlement.pendingMessage else { return nil }
    let english = settlement.pendingMessage(in: Locale(identifier: "en"))
    return .synchronizationPending(message, english: english == message ? nil : english)
  }

  public static func persistenceFailure(_ error: any Error) -> Self {
    let message = error.localizedDescription
    let english = englishDescription(of: error)
    return .persistenceFailed(message, english: english == message ? nil : english)
  }

  public var title: String {
    switch self {
    case .synchronizationPending:
      String(localized: "Workspace Change Pending")
    case .accessChangedToViewer, .persistenceFailed, .sharedSpaceCannotBeDeleted, .spaceUnavailable:
      String(localized: "Workspace Change Not Saved")
    }
  }

  public var message: String {
    message(in: .current)
  }

  public var englishMessage: String {
    message(in: Locale(identifier: "en"))
  }

  private func message(in locale: Locale) -> String {
    func text(_ resource: LocalizedStringResource) -> String {
      var resource = resource
      resource.locale = locale
      return catalogText(resource)
    }
    let inEnglish = locale.language.languageCode == .english
    return switch self {
    case .accessChangedToViewer:
      text("Your access changed to Viewer. Lens restored the latest saved version.")
    case let .persistenceFailed(localized, english):
      text("The change was not saved. Lens restored the latest saved version. \(inEnglish ? (english ?? localized) : localized)")
    case .sharedSpaceCannotBeDeleted:
      text("A shared Space cannot be deleted directly. Leave it or stop sharing instead.")
    case .spaceUnavailable:
      text("This Space is unavailable. Synchronize and try again.")
    case let .synchronizationPending(message, english):
      inEnglish ? (english ?? message) : message
    }
  }
}

@Reducer
public struct SpaceFeature {
  @ObservableState
  public struct State: Equatable {
    public var activeSpaceId: UUID
    public var mutationNotice: WorkspaceMutationNotice?
    public var spaces: [Space]
    public var spaceThemes: [UUID: ThemeManager.ThemeSnapshot]

    public init(
      activeSpaceId: UUID = Space.defaultID,
      mutationNotice: WorkspaceMutationNotice? = nil,
      spaces: [Space] = [.makeDefault()],
      spaceThemes: [UUID: ThemeManager.ThemeSnapshot] = [:],
    ) {
      let normalizedSpaces = Self.normalized(spaces)
      let knownSpaceIDs = Set(normalizedSpaces.map(\.id))
      self.activeSpaceId = Self.resolvedActiveSpaceId(activeSpaceId, in: normalizedSpaces)
      self.mutationNotice = mutationNotice
      self.spaces = normalizedSpaces
      self.spaceThemes = spaceThemes.filter { knownSpaceIDs.contains($0.key) }
    }

    public var activeSpace: Space? {
      spaces.first { $0.id == activeSpaceId }
    }

    @discardableResult
    public mutating func insertSpace(_ space: Space) -> Space {
      spaces.append(space)
      sortSpaces()
      return space
    }

    public func containsSpace(_ spaceId: UUID) -> Bool {
      spaces.contains { $0.id == spaceId }
    }

    public mutating func storeTheme(
      _ snapshot: ThemeManager.ThemeSnapshot,
      for spaceId: UUID,
    ) {
      guard spaces.contains(where: { $0.id == spaceId }) else { return }
      spaceThemes[spaceId] = snapshot
    }

    @discardableResult
    public mutating func switchSpace(to spaceId: UUID) -> Bool {
      guard spaceId != activeSpaceId, spaces.contains(where: { $0.id == spaceId }) else { return false }
      activeSpaceId = spaceId
      return true
    }

    public func theme(for spaceId: UUID) -> ThemeManager.ThemeSnapshot? {
      spaceThemes[spaceId]
    }

    @discardableResult
    public mutating func updateSpace(_ space: Space) -> Bool {
      guard let index = spaces.firstIndex(where: { $0.id == space.id }) else { return false }
      spaces[index] = space
      sortSpaces()
      return true
    }

    private static func normalized(_ spaces: [Space]) -> [Space] {
      var result = spaces.isEmpty ? [.makeDefault()] : spaces
      if !result.contains(where: \.isDefault) {
        result.insert(.makeDefault(), at: 0)
      }
      return result.sorted(by: areInDisplayOrder)
    }

    private static func resolvedActiveSpaceId(_ activeSpaceId: UUID, in spaces: [Space]) -> UUID {
      if spaces.contains(where: { $0.id == activeSpaceId }) {
        return activeSpaceId
      }
      if spaces.contains(where: \.isDefault) {
        return Space.defaultID
      }
      return spaces.first?.id ?? Space.defaultID
    }

    private mutating func sortSpaces() {
      spaces.sort(by: Self.areInDisplayOrder)
    }

    private static func areInDisplayOrder(_ lhs: Space, _ rhs: Space) -> Bool {
      if lhs.isDefault != rhs.isDefault {
        return lhs.isDefault
      }
      if lhs.sortOrder != rhs.sortOrder {
        return lhs.sortOrder < rhs.sortOrder
      }
      return lhs.id.uuidString < rhs.id.uuidString
    }
  }

  public enum Action: Equatable {
    case createSpaceButtonTapped(name: String, colorHex: String)
    case deleteSpaceButtonTapped(UUID)
    case mutationNoticeDismissed
    case spacesReordered([UUID])
    case spaceCreated(Space)
    case spaceCreatedWithTheme(Space, ThemeManager.ThemeSnapshot)
    case spaceSelected(UUID)
    case spaceUpdated(Space)
    case syncSnapshotLoaded(spaces: [Space], themes: [UUID: ThemeManager.ThemeSnapshot], activeSpaceId: UUID)
    case themeStored(snapshot: ThemeManager.ThemeSnapshot, spaceId: UUID)
    case workspaceMutationSettled(spaceId: UUID, settlement: WorkspaceMutationSettlement)
  }

  @Dependency(\.date.now) var now
  @Dependency(\.spaceAccess) var spaceAccess
  @Dependency(\.spacePersistence) var spacePersistence
  @Dependency(\.uuid) var uuid

  public init() {
  }

  public var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case let .createSpaceButtonTapped(name, colorHex):
        guard spaceAccess.allowsWorkspaceMutations() else {
          state.mutationNotice = .spaceUnavailable
          return .none
        }
        let space = Space(
          id: uuid(),
          name: name,
          colorHex: colorHex,
          sortOrder: (state.spaces.map(\.sortOrder).max() ?? -1) + 1,
          createdAt: now,
        )
        do {
          let committed = try spacePersistence.saveSpaceMetadata(space)
          spaceAccess.registerPersonalSpace(committed.id)
          state.insertSpace(committed)
          state.mutationNotice = nil
        } catch {
          handlePersistenceFailure(error, spaceId: space.id, state: &state)
        }
        return .none

      case let .deleteSpaceButtonTapped(spaceId):
        guard spaceId != Space.defaultID, state.containsSpace(spaceId) else { return .none }
        let access = spaceAccess.currentAccess(spaceId)
        guard access == .personal else {
          rejectMutation(
            access == .unavailable ? .spaceUnavailable : .sharedSpaceCannotBeDeleted,
            spaceId: spaceId,
            state: &state,
          )
          return .none
        }
        do {
          let committedSpaces = try spacePersistence.deletePersonalSpace(spaceId)
          state = State(
            activeSpaceId: state.activeSpaceId,
            spaces: committedSpaces,
            spaceThemes: state.spaceThemes,
          )
        } catch {
          handlePersistenceFailure(error, spaceId: spaceId, state: &state)
        }
        return .none

      case .mutationNoticeDismissed:
        state.mutationNotice = nil
        return .none

      case let .spacesReordered(orderedIDs):
        guard spaceAccess.allowsWorkspaceMutations() else {
          state.mutationNotice = .spaceUnavailable
          return .none
        }
        let currentIDs = state.spaces.map(\.id)
        guard orderedIDs.count == currentIDs.count, Set(orderedIDs) == Set(currentIDs) else { return .none }
        do {
          let committedSpaces = try spacePersistence.reorderSpacePreferences(orderedIDs)
          state = State(
            activeSpaceId: state.activeSpaceId,
            spaces: committedSpaces,
            spaceThemes: state.spaceThemes,
          )
        } catch {
          handlePersistenceFailure(error, spaceId: state.activeSpaceId, state: &state)
        }
        return .none

      case let .spaceCreatedWithTheme(space, snapshot):
        guard spaceAccess.allowsWorkspaceMutations() else {
          state.mutationNotice = .spaceUnavailable
          return .none
        }
        do {
          let data = try JSONEncoder().encode(snapshot)
          let committed = try spacePersistence.createPersonalSpace(space, data)
          spaceAccess.registerPersonalSpace(committed.id)
          state.insertSpace(committed)
          state.storeTheme(snapshot, for: committed.id)
          state.mutationNotice = nil
        } catch {
          handlePersistenceFailure(error, spaceId: space.id, state: &state)
        }
        return .none

      case let .spaceCreated(space):
        guard spaceAccess.allowsWorkspaceMutations() else {
          state.mutationNotice = .spaceUnavailable
          return .none
        }
        do {
          let committed = try spacePersistence.saveSpaceMetadata(space)
          spaceAccess.registerPersonalSpace(committed.id)
          if !state.updateSpace(committed) {
            state.insertSpace(committed)
          }
          state.mutationNotice = nil
        } catch {
          handlePersistenceFailure(error, spaceId: space.id, state: &state)
        }
        return .none

      case let .spaceSelected(spaceId):
        guard spaceId != state.activeSpaceId, state.containsSpace(spaceId) else { return .none }
        do {
          try spacePersistence.saveActiveSpaceId(spaceId)
          state.switchSpace(to: spaceId)
          state.mutationNotice = nil
        } catch {
          handlePersistenceFailure(error, spaceId: spaceId, state: &state)
        }
        return .none

      case let .spaceUpdated(space):
        guard state.containsSpace(space.id) else { return .none }
        guard mutationIsAllowed(spaceId: space.id, state: &state) else { return .none }
        do {
          let committed = try spacePersistence.saveSpaceMetadata(space)
          state.updateSpace(committed)
          state.mutationNotice = nil
          return sharedWorkspaceMutationEffect(space.id)
        } catch {
          handlePersistenceFailure(error, spaceId: space.id, state: &state)
        }
        return .none

      case let .syncSnapshotLoaded(spaces, themes, activeSpaceId):
        state = State(activeSpaceId: activeSpaceId, spaces: spaces, spaceThemes: themes)
        return .none

      case let .themeStored(snapshot, spaceId):
        guard state.containsSpace(spaceId) else { return .none }
        guard state.theme(for: spaceId) != snapshot else { return .none }
        guard mutationIsAllowed(spaceId: spaceId, state: &state) else { return .none }
        do {
          let data = try JSONEncoder().encode(snapshot)
          let committedData = try spacePersistence.saveSpaceTheme(data, spaceId)
          if let committedData {
            try state.storeTheme(JSONDecoder().decode(ThemeManager.ThemeSnapshot.self, from: committedData), for: spaceId)
          } else {
            state.spaceThemes[spaceId] = nil
          }
          state.mutationNotice = nil
          return sharedWorkspaceMutationEffect(spaceId)
        } catch {
          handlePersistenceFailure(error, spaceId: spaceId, state: &state)
        }
        return .none

      case let .workspaceMutationSettled(spaceId, settlement):
        switch settlement {
        case let .synchronized(access):
          guard !access.canPersistWorkspaceChanges else {
            state.mutationNotice = nil
            return .none
          }
          rejectMutation(
            access == .viewer ? .accessChangedToViewer : .spaceUnavailable,
            spaceId: spaceId,
            state: &state,
          )

        case .pending:
          state.mutationNotice = .pending(settlement)
        }
        return .none
      }
    }
    .onChange(of: \.activeSpaceId) { _, spaceID in
      Reduce { _, _ in
        @Shared(.activeSpaceID) var activeSpaceID
        $activeSpaceID.withLock { $0 = spaceID }
        return .none
      }
    }
  }

  private func mutationIsAllowed(spaceId: UUID, state: inout State) -> Bool {
    let access = spaceAccess.currentAccess(spaceId)
    guard access.canPersistWorkspaceChanges else {
      rejectMutation(access == .viewer ? .accessChangedToViewer : .spaceUnavailable, spaceId: spaceId, state: &state)
      return false
    }
    return true
  }

  private func sharedWorkspaceMutationEffect(_ spaceId: UUID) -> Effect<Action> {
    guard spaceAccess.currentAccess(spaceId).isShared else { return .none }
    return .run { [spaceAccess] send in
      let settlement = await spaceAccess.workspaceMutationCommitted(spaceId)
      await send(.workspaceMutationSettled(spaceId: spaceId, settlement: settlement))
    }
    .cancellable(id: WorkspaceMutationEffectID(spaceID: spaceId), cancelInFlight: true)
  }

  private func rejectMutation(
    _ notice: WorkspaceMutationNotice,
    spaceId: UUID,
    state: inout State,
  ) {
    spaceAccess.refresh(spaceId)
    reloadAuthoritativeState(&state, notice: notice)
  }

  private func handlePersistenceFailure(
    _ error: any Error,
    spaceId: UUID,
    state: inout State,
  ) {
    spaceAccess.refresh(spaceId)
    let notice = mutationNotice(for: error)
    reloadAuthoritativeState(&state, notice: notice)
  }

  private func mutationNotice(for error: any Error) -> WorkspaceMutationNotice {
    if SpacePersistenceError.isReadOnlyRefusal(error) {
      return .accessChangedToViewer
    }
    if let persistenceError = error as? SpacePersistenceError {
      switch persistenceError {
      case .sharedSpaceRequiresSharingWorkflow:
        return .sharedSpaceCannotBeDeleted
      case .spaceUnavailable:
        return .spaceUnavailable
      case .workspaceReadOnly:
        return .accessChangedToViewer
      case .defaultSpaceCannotBeDeleted, .invalidSpaceOrder:
        break
      }
    }
    return .persistenceFailure(error)
  }

  private func reloadAuthoritativeState(
    _ state: inout State,
    notice: WorkspaceMutationNotice,
  ) {
    do {
      let spaces = try spacePersistence.reloadSpaces()
      let themeData = try spacePersistence.reloadSpaceThemes()
      let themes = try themeData.reduce(into: [UUID: ThemeManager.ThemeSnapshot]()) { result, entry in
        result[entry.key] = try JSONDecoder().decode(ThemeManager.ThemeSnapshot.self, from: entry.value)
      }
      state = State(
        activeSpaceId: state.activeSpaceId,
        mutationNotice: notice,
        spaces: spaces,
        spaceThemes: themes,
      )
    } catch {
      state.mutationNotice = .persistenceFailure(error)
    }
  }
}

extension SpaceAccessClient {
  fileprivate func currentAccess(_ spaceID: UUID) -> SpaceAccess {
    MainActor.assumeIsolated { access(spaceID) }
  }

  fileprivate func allowsWorkspaceMutations() -> Bool {
    MainActor.assumeIsolated { workspaceMutationsAllowed() }
  }

  fileprivate func registerPersonalSpace(_ spaceID: UUID) {
    MainActor.assumeIsolated { personalSpaceCreated(spaceID) }
  }

  fileprivate func refresh(_ spaceID: UUID) {
    MainActor.assumeIsolated { requestRefresh(spaceID) }
  }
}
