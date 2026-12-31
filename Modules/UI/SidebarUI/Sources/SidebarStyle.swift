import DesignTokens
import SwiftUI

public nonisolated enum SidebarMetrics {
  public static let edgeInset: CGFloat = 6
  public static let rowHeight: CGFloat = 38
  public static let rowSpacing: CGFloat = 3
  public static let rowPitch: CGFloat = rowHeight + rowSpacing
  public static let groupSpacing: CGFloat = 6
  public static let indent: CGFloat = 16
  public static let cardInset: CGFloat = 3
  public static let cardRadius: CGFloat = 12
  public static let rowRadius: CGFloat = cardRadius - cardInset
  public static let tileRadius: CGFloat = 10
  public static let tileHeight: CGFloat = 41
  public static let markWidth: CGFloat = 16
  public static let rowInsets: EdgeInsets = .init(top: 0, leading: 8 - cardInset, bottom: 0, trailing: 8)
  public static let sectionHeight: CGFloat = 34
  public static let newRowHeight: CGFloat = 41
  public static let dragDistance: CGFloat = 8

  public static func groupInsets(expanded: Bool, first: Bool, last: Bool) -> (top: CGFloat, bottom: CGFloat) {
    let edge = expanded ? cardInset : 0
    let joint = rowSpacing / 2
    return (top: first ? groupSpacing + edge : joint, bottom: last ? edge : joint)
  }
}

public nonisolated enum SidebarInk {
  public static let selected: Color = .appDynamic(light: "#000000", dark: "#FFFFFF")
  public static let title: Color = .appDynamic(light: "#000000D9", dark: "#FFFFFF")
  public static let row: Color = .appDynamic(light: "#000000AD", dark: "#FFFFFFC7")
  public static let quiet: Color = .appDynamic(light: "#00000085", dark: "#FFFFFF99")
}

public nonisolated enum SidebarFill {
  public static let rest: Color = .appDynamic(light: "#0000000D", dark: "#FFFFFF1A")
  public static let hovered: Color = .appDynamic(light: "#FFFFFF8C", dark: "#FFFFFF29")
  public static let pressed: Color = .appDynamic(light: "#FFFFFFB3", dark: "#FFFFFF4F")
  public static let selected: Color = .appDynamic(light: "#FFFFFF", dark: "#FFFFFF40")
  public static let hairline: Color = .appDynamic(light: "#0000001A", dark: "#FFFFFF1A")
}

extension Animation {
  public static let sidebarReflow: Animation = .spring(response: 0.3, dampingFraction: 0.82)

  public static let sidebarPart: Animation = .timingCurve(0.25, 0.46, 0.45, 0.94, duration: 0.12)

  public static let sidebarPress: Animation = .spring(response: 0.2, dampingFraction: 0.5)
}
