import ProjectDescription

public enum DevelopmentTeam {
  private static let lens = "2ZQR76M3UH"

  public static let id = Environment.developmentTeam.getString(default: lens)

  public static let ownsCloudContainer = id == lens
}
