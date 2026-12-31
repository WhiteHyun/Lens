import Foundation

public enum AppLayout {
  public enum Padding {
    public static let xxs: CGFloat = 2
    public static let xs: CGFloat = 4
    public static let sm: CGFloat = 8
    public static let md: CGFloat = 12
    public static let lg: CGFloat = 16
    public static let xl: CGFloat = 24
  }

  public enum SemanticSpacing {
    public static let gapS: CGFloat = 6
    public static let gapM: CGFloat = 8
    public static let pageMarginXXS: CGFloat = 10
    public static let pageMarginXS: CGFloat = 16
    public static let pageMarginS: CGFloat = 20
    public static let pageMarginM: CGFloat = 24
    public static let pagePaddingXS: CGFloat = 12
    public static let pagePaddingS: CGFloat = 16
    public static let pagePaddingM: CGFloat = 20
    public static let pagePaddingL: CGFloat = 24
    public static let pagePaddingVerticalM: CGFloat = 24
  }

  public enum CornerRadius {
    public static let sm: CGFloat = 4
    public static let md: CGFloat = 6
    public static let lg: CGFloat = 8
    public static let xl: CGFloat = 12
  }

  public enum SemanticRadius {
    public static let xxs: CGFloat = 14
    public static let xs: CGFloat = 16
    public static let sm: CGFloat = 18
    public static let md: CGFloat = 20
    public static let lg: CGFloat = 24
    public static let full: CGFloat = 999
  }

  public enum IconSize {
    public static let sm: CGFloat = 12
    public static let md: CGFloat = 16
    public static let lg: CGFloat = 20
    public static let xl: CGFloat = 40
    public static let hero: CGFloat = 52
  }

  public static let statusBarHeight: CGFloat = 28
  public static let filterBarHeight: CGFloat = 40
}
