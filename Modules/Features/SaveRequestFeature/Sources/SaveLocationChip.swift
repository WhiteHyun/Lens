import ButtonsUI
import ComposableArchitecture
import DesignTokens
import LensDatabase
import SwiftUI
import TooltipUI

public struct SaveLocationChip: View {
  let store: StoreOf<SaveRequestFeature>
  let onPick: () -> Void
  var fixedDestination: UUID?
  var onTabPick: ((UUID) -> Void)?

  public init(store: StoreOf<SaveRequestFeature>, destination: UUID?, onTabPick: @escaping (UUID) -> Void) {
    self.store = store
    onPick = {
    }
    fixedDestination = destination
    self.onTabPick = onTabPick
  }

  public init(store: StoreOf<SaveRequestFeature>, onPick: @escaping () -> Void = {
  }) {
    self.store = store
    self.onPick = onPick
  }

  public var body: some View {
    let titles = store.menuTitles
    let current = onTabPick == nil ? store.destinationID : fixedDestination
    let title = current.flatMap { titles[$0] } ?? (current == nil
      ? String(localized: "Untitled Collection")
      : String(localized: "Choose Collection"))
    Menu {
      ForEach(store.collections) { collection in
        Button {
          if let onTabPick {
            onTabPick(collection.id); return
          }
          store.send(.destinationChosen(collection.id))
          onPick()
        } label: {
          if collection.id == current {
            Label(titles[collection.id] ?? collection.name, systemImage: "checkmark")
          } else {
            Text(titles[collection.id] ?? collection.name)
          }
        }
      }
      if !store.collections.isEmpty {
        Divider()
      }
      Button("New Collection", systemImage: "folder.badge.plus") {
        store.send(.newCollectionMenuItemTapped)
      }
    } label: {
      HStack(spacing: AppLayout.Padding.xs) {
        Image(systemName: "folder")
        Text(title)
          .lineLimit(1)
          .truncationMode(.tail)
        Image(systemName: "chevron.down")
          .font(.appBadge)
          .foregroundStyle(.secondary)
      }
    }
    .menuStyle(.button)
    .menuIndicator(.hidden)
    .buttonStyle(.lensQuiet)
    .fixedSize(horizontal: false, vertical: true)
    .cappedWidth(200)
    .lensTooltip("Where Save puts this request")
    .accessibilityLabel("Save to \(title)")
    .accessibilityIdentifier("saveLocationChip")
  }
}
