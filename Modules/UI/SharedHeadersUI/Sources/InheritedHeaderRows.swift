import DesignTokens
import LensFoundation
import SwiftUI
import VariableFieldUI

public struct InheritedHeaderRow: Identifiable, Equatable, Sendable {
  public let id: Int
  public var name: String
  public var value: String
  public var collectionID: UUID
  public var collectionName: String
  public var isOverridden: Bool
  public var isReplacedByAuth: Bool

  public init(
    id: Int,
    name: String,
    value: String,
    collectionID: UUID,
    collectionName: String,
    isOverridden: Bool = false,
    isReplacedByAuth: Bool = false,
  ) {
    self.id = id
    self.name = name
    self.value = value
    self.collectionID = collectionID
    self.collectionName = collectionName
    self.isOverridden = isOverridden
    self.isReplacedByAuth = isReplacedByAuth
  }

  var isStruck: Bool {
    isOverridden || isReplacedByAuth
  }
}

public struct InheritedHeaderRows: View {
  let rows: [InheritedHeaderRow]
  var onShowCollection: ((UUID) -> Void)?
  var onUseInherited: ((InheritedHeaderRow) -> Void)?

  @Environment(\.templateVariables) private var variables

  public init(
    rows: [InheritedHeaderRow],
    onShowCollection: ((UUID) -> Void)? = nil,
    onUseInherited: ((InheritedHeaderRow) -> Void)? = nil,
  ) {
    self.rows = rows
    self.onShowCollection = onShowCollection
    self.onUseInherited = onUseInherited
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.sm) {
      ForEach(rows) { row in
        VStack(alignment: .leading, spacing: AppLayout.Padding.xxs) {
          header(row)
          source(row)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("inheritedHeader-\(row.name)")
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func header(_ row: InheritedHeaderRow) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: AppLayout.Padding.sm) {
      Text(VariableHighlight.text(row.name, variables: row.isStruck ? nil : variables))
        .fontWeight(.medium)
        .layoutPriority(1)
      Text(VariableHighlight.text(row.value, variables: row.isStruck ? nil : variables))
        .truncationMode(.middle)
    }
    .font(.appMono)
    .lineLimit(1)
    .strikethrough(row.isStruck)
    .foregroundStyle(row.isStruck ? .tertiary : .secondary)
    .textSelection(.enabled)
  }

  private func source(_ row: InheritedHeaderRow) -> some View {
    HStack(spacing: AppLayout.Padding.sm) {
      if let onShowCollection {
        Button {
          onShowCollection(row.collectionID)
        } label: {
          Text("From \(row.collectionName)")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.tint)
      } else {
        Text("From \(row.collectionName)")
          .foregroundStyle(.tertiary)
      }
      if row.isStruck {
        Text("Overridden")
          .foregroundStyle(.tertiary)
        if row.isOverridden, let onUseInherited {
          Button {
            onUseInherited(row)
          } label: {
            Text("Use This Header")
          }
          .buttonStyle(.plain)
          .foregroundStyle(.tint)
        }
      }
    }
    .font(.appCaption)
    .lineLimit(1)
  }
}

public struct InheritedRefresh: Equatable, Sendable {
  public var requestName: String
  public var loginName: String?
  public var collectionID: UUID
  public var collectionName: String

  public init(requestName: String, loginName: String? = nil, collectionID: UUID, collectionName: String) {
    self.requestName = requestName
    self.loginName = loginName
    self.collectionID = collectionID
    self.collectionName = collectionName
  }
}

public struct InheritedRefreshRow: View {
  let row: InheritedRefresh
  var onShowCollection: ((UUID) -> Void)?

  public init(row: InheritedRefresh, onShowCollection: ((UUID) -> Void)? = nil) {
    self.row = row
    self.onShowCollection = onShowCollection
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.xxs) {
      Group {
        Text("On a 401, sends \(row.requestName) first")
        if let loginName = row.loginName {
          Text("If that brings no new value, sends \(loginName)")
        }
      }
      .font(.appBody)
      .foregroundStyle(.secondary)
      .lineLimit(1)
      .truncationMode(.middle)
      Group {
        if let onShowCollection {
          Button {
            onShowCollection(row.collectionID)
          } label: {
            Text("From \(row.collectionName)")
          }
          .buttonStyle(.plain)
          .foregroundStyle(.tint)
        } else {
          Text("From \(row.collectionName)")
            .foregroundStyle(.tertiary)
        }
      }
      .font(.appCaption)
      .lineLimit(1)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("inheritedRefreshRequest")
  }
}
