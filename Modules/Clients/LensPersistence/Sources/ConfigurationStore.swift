import Foundation
import LensDatabase
import LensFoundation
import os.log
import ProxyEngine
import SQLiteData

public nonisolated struct ConfigurationStore: Sendable {
  private let database: any DatabaseWriter
  private nonisolated static let logger: Logger = .init(
    subsystem: "com.whitehyun.Lens",
    category: "ConfigurationStore",
  )

  public init(database: any DatabaseWriter) {
    self.database = database
  }

  public func loadConfiguration() -> ProxyConfiguration {
    do {
      return try database.read { db in
        try ConfigurationRecord.find(1).fetchOne(db)?.toProxyConfiguration() ?? ProxyConfiguration()
      }
    } catch {
      Self.logger.error("Failed to load configuration: \(error)")
      return ProxyConfiguration()
    }
  }

  public func saveConfiguration(_ config: ProxyConfiguration) {
    do {
      try persistConfiguration(config)
    } catch {
      Self.logger.error("Failed to save configuration: \(error)")
    }
  }

  public func persistConfiguration(_ config: ProxyConfiguration) throws {
    try database.write { db in
      let activeSpaceId = try ConfigurationRecord.find(1).fetchOne(db)?.activeSpaceId ?? Space.defaultID
      try ConfigurationRecord
        .upsert { ConfigurationRecord(from: config, activeSpaceId: activeSpaceId) }
        .execute(db)
    }
  }

  public func loadActiveSpaceId() -> UUID {
    do {
      return try database.read { db in
        try ConfigurationRecord.find(1).fetchOne(db)?.activeSpaceId ?? Space.defaultID
      }
    } catch {
      Self.logger.error("Failed to load active space id: \(error)")
      return Space.defaultID
    }
  }

  public func saveActiveSpaceId(_ id: UUID) {
    do {
      try persistActiveSpaceId(id)
    } catch {
      Self.logger.error("Failed to save active space id: \(error)")
    }
  }

  public func persistActiveSpaceId(_ id: UUID) throws {
    try database.write { db in
      var record = try ConfigurationRecord.find(1).fetchOne(db) ?? ConfigurationRecord(from: ProxyConfiguration())
      record.activeSpaceId = id
      try ConfigurationRecord.upsert { record }.execute(db)
    }
  }
}
