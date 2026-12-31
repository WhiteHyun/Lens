import DesignTokens
import LensFoundation
import SwiftUI

public struct SettingsSection<Content: View, Footer: View>: View {
  private let title: String
  private let lazyRows: Bool
  private let content: Content
  private let footer: Footer

  public init(
    _ title: LocalizedStringResource,
    lazyRows: Bool = false,
    @ViewBuilder content: () -> Content,
    @ViewBuilder footer: () -> Footer,
  ) {
    self.init(verbatimTitle: catalogText(title), lazyRows: lazyRows, content: content, footer: footer)
  }

  public init(
    verbatimTitle title: String,
    lazyRows: Bool = false,
    @ViewBuilder content: () -> Content,
    @ViewBuilder footer: () -> Footer,
  ) {
    self.title = title
    self.lazyRows = lazyRows
    self.content = content()
    self.footer = footer()
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(title)
        .font(.appHeadline)
        .padding(.horizontal, Metrics.textInset)
      Group {
        if lazyRows {
          LazyVStack(spacing: 0) { rows }
        } else {
          VStack(spacing: 0) { rows }
        }
      }
      .labeledContentStyle(SettingsRowStyle())
      .background(
        Color.primary.opacity(0.04),
        in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.xl, style: .continuous),
      )
      footer
    }
  }
}

extension SettingsSection {
  private var rows: some View {
    Group(subviews: content) { rows in
      ForEach(rows) { row in
        VStack(spacing: 0) {
          row
            .padding(.horizontal, Metrics.rowInset)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: Metrics.rowHeight, alignment: .leading)
          if row.id != rows.last?.id {
            Divider().padding(.horizontal, Metrics.rowInset)
          }
        }
      }
    }
  }
}

extension SettingsSection where Footer == EmptyView {
  public init(_ title: LocalizedStringResource, @ViewBuilder content: () -> Content) {
    self.init(title, content: content) { EmptyView() }
  }

  public init(verbatimTitle title: String, @ViewBuilder content: () -> Content) {
    self.init(verbatimTitle: title, content: content) { EmptyView() }
  }
}

public struct SettingsRowLabel<Title: View, Detail: View>: View {
  private let title: Title
  private let detail: Detail

  public init(@ViewBuilder title: () -> Title, @ViewBuilder detail: () -> Detail) {
    self.title = title()
    self.detail = detail()
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      title
      detail.settingsCaption()
    }
  }
}

private enum Metrics {
  static let rowHeight: CGFloat = 42
  static let rowInset: CGFloat = 12
  static let textInset: CGFloat = 10
}

extension View {
  public func settingsCaption() -> some View {
    font(.caption)
      .foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)
  }

  public func settingsFootnote() -> some View {
    settingsCaption()
      .settingsTextInset()
  }

  public func settingsTextInset() -> some View {
    padding(.horizontal, Metrics.textInset)
  }
}
