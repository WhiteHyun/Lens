import ProjectDescription

public enum Module {
  public enum Layer: String {
    case foundation = "Foundation"
    case ui = "UI"
    case clients = "Clients"
    case core = "Core"
    case features = "Features"
  }

  public static let swiftSettings: SettingsDictionary = [
    "SWIFT_VERSION": "6.0",
    "SWIFT_APPROACHABLE_CONCURRENCY": "YES",
    "SWIFT_DEFAULT_ACTOR_ISOLATION": "MainActor",
    "SWIFT_UPCOMING_FEATURE_EXISTENTIAL_ANY": "YES",
    "SWIFT_UPCOMING_FEATURE_MEMBER_IMPORT_VISIBILITY": "YES",
    "MACOSX_DEPLOYMENT_TARGET": "26.0",
    "DEVELOPMENT_TEAM": .string(DevelopmentTeam.id),
    "CODE_SIGN_STYLE": "Automatic",
    "DEAD_CODE_STRIPPING": "YES",
    "SKIP_INSTALL": "YES",
  ]

  public enum Isolation: String {
    case mainActor = "MainActor"
    case nonisolated
  }

  public struct Spec {
    public let name: String
    public let layer: Layer
    public let dependencies: [TargetDependency]
    public let testDependencies: [TargetDependency]
    public let hasTests: Bool
    public let isolation: Isolation

    public init(
      _ name: String,
      layer: Layer,
      dependencies: [TargetDependency] = [],
      testDependencies: [TargetDependency] = [],
      hasTests: Bool = true,
      isolation: Isolation = .mainActor,
    ) {
      self.name = name
      self.layer = layer
      self.dependencies = dependencies
      self.testDependencies = testDependencies
      self.hasTests = hasTests
      self.isolation = isolation
    }
  }

  public static func targets(_ spec: Spec) -> [Target] {
    let name = spec.name
    let root = "Modules/\(spec.layer.rawValue)/\(name)"
    var targets: [Target] = [
      .target(
        name: name,
        destinations: .macOS,
        product: .staticFramework,
        bundleId: "com.whitehyun.Lens.\(name)",
        sources: ["\(root)/Sources/**/*.swift"],
        dependencies: spec.dependencies,
        settings: .settings(base: swiftSettings.merging([
          "PRODUCT_NAME": "\(name)",
          "SWIFT_DEFAULT_ACTOR_ISOLATION": "\(spec.isolation.rawValue)",
          "SWIFT_EMIT_LOC_STRINGS": "YES",
        ]) { _, new in new }),
      )
    ]
    if spec.hasTests {
      targets.append(.target(
        name: "\(name)Tests",
        destinations: .macOS,
        product: .unitTests,
        bundleId: "com.whitehyun.Lens.\(name)Tests",
        sources: ["\(root)/Tests/**/*.swift"],
        dependencies: [.target(name: name)] + spec.testDependencies,
        settings: .settings(base: swiftSettings.merging([
          "PRODUCT_NAME": "\(name)Tests",
          "GENERATE_INFOPLIST_FILE": "YES",
          "SWIFT_DEFAULT_ACTOR_ISOLATION": "\(spec.isolation.rawValue)",
        ]) { _, new in new }),
      ))
    }
    return targets
  }

  public static func scheme(_ name: String, hasTests: Bool = true) -> Scheme {
    .scheme(
      name: name,
      shared: true,
      buildAction: .buildAction(targets: [.target(name)]),
      testAction: hasTests ? .targets([.testableTarget(target: .target("\(name)Tests"))], configuration: "Debug") : nil,
    )
  }
}
