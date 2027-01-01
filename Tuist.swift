import ProjectDescription

let sourcePackages = Environment.sourcePackages.getString(default: "")

let tuist: Tuist = .init(
  project: .tuist(
    generationOptions: .options(
      includeGenerateScheme: false,
      additionalPackageResolutionArguments: sourcePackages.isEmpty ? [] : ["-clonedSourcePackagesDirPath", sourcePackages],
    )
  )
)
