import CloudKit
import Foundation
import LensFoundation

public nonisolated enum CloudShareArchive {
  public struct Unreadable: CatalogError {
    public func description(in locale: Locale) -> String {
      PersonalSyncConfigurationError.unreadableShare.description(in: locale)
    }
  }

  public static func data(_ share: CKShare) throws -> Data {
    try NSKeyedArchiver.archivedData(withRootObject: share, requiringSecureCoding: true)
  }

  public static func data(_ metadata: CKShare.Metadata) throws -> Data {
    try NSKeyedArchiver.archivedData(withRootObject: metadata, requiringSecureCoding: true)
  }

  public static func share(_ data: Data) throws -> CKShare {
    guard let share = try NSKeyedUnarchiver.unarchivedObject(ofClass: CKShare.self, from: data) else {
      throw Unreadable()
    }
    return share
  }

  public static func metadata(_ data: Data) throws -> CKShare.Metadata {
    guard let metadata = try NSKeyedUnarchiver.unarchivedObject(ofClass: CKShare.Metadata.self, from: data) else {
      throw Unreadable()
    }
    return metadata
  }
}
