import CryptoKit
import Darwin
import Dependencies
import Foundation
import LensMCPProtocol
import Security

nonisolated struct AuthAPIClient: Sendable {
  var requestEmailOTP: @Sendable (String) async throws -> Void
  var requestExistingUserEmailOTP: @Sendable (String) async throws -> Void
  var verifyEmailOTP: @Sendable (String, String) async throws -> AuthSession
  var googleOAuthAuthorizationURL: @Sendable (String, String) throws -> URL
  var exchangeGoogleAuthorizationCode: @Sendable (String, String) async throws -> AuthSession
  var refreshSession: @Sendable (String) async throws -> AuthSession
  var signOutCurrentSession: @Sendable (String) async throws -> Void
  var signOutAllSessions: @Sendable (String) async throws -> Void

  nonisolated init(
    requestEmailOTP: @escaping @Sendable (String) async throws -> Void,
    requestExistingUserEmailOTP: @escaping @Sendable (String) async throws -> Void = { _ in
      throw AuthAPIError.configuration
    },
    verifyEmailOTP: @escaping @Sendable (String, String) async throws -> AuthSession,
    googleOAuthAuthorizationURL: @escaping @Sendable (String, String) throws -> URL = { _, _ in
      throw AuthAPIError.configuration
    },
    exchangeGoogleAuthorizationCode: @escaping @Sendable (String, String) async throws -> AuthSession = { _, _ in
      throw AuthAPIError.configuration
    },
    refreshSession: @escaping @Sendable (String) async throws -> AuthSession,
    signOutCurrentSession: @escaping @Sendable (String) async throws -> Void,
    signOutAllSessions: @escaping @Sendable (String) async throws -> Void = { _ in
      throw AuthAPIError.configuration
    },
  ) {
    self.requestEmailOTP = requestEmailOTP
    self.requestExistingUserEmailOTP = requestExistingUserEmailOTP
    self.verifyEmailOTP = verifyEmailOTP
    self.googleOAuthAuthorizationURL = googleOAuthAuthorizationURL
    self.exchangeGoogleAuthorizationCode = exchangeGoogleAuthorizationCode
    self.refreshSession = refreshSession
    self.signOutCurrentSession = signOutCurrentSession
    self.signOutAllSessions = signOutAllSessions
  }

  static var unavailable: Self {
    Self(
      requestEmailOTP: { _ in throw AuthAPIError.configuration },
      requestExistingUserEmailOTP: { _ in throw AuthAPIError.configuration },
      verifyEmailOTP: { _, _ in throw AuthAPIError.configuration },
      googleOAuthAuthorizationURL: { _, _ in throw AuthAPIError.configuration },
      exchangeGoogleAuthorizationCode: { _, _ in throw AuthAPIError.configuration },
      refreshSession: { _ in throw AuthAPIError.configuration },
      signOutCurrentSession: { _ in throw AuthAPIError.configuration },
      signOutAllSessions: { _ in throw AuthAPIError.configuration },
    )
  }
}

nonisolated struct AuthCredentialStoreClient: Sendable {
  var load: @Sendable () throws -> PersistedAuthSession?
  var save: @Sendable (PersistedAuthSession) throws -> Void
  var delete: @Sendable () throws -> Void
  var loadPendingSignOut: @Sendable () throws -> PendingAuthSignOut?
  var savePendingSignOut: @Sendable (PendingAuthSignOut) throws -> Void
  var clearPendingSignOut: @Sendable () throws -> Void

  init(
    load: @escaping @Sendable () throws -> PersistedAuthSession?,
    save: @escaping @Sendable (PersistedAuthSession) throws -> Void,
    delete: @escaping @Sendable () throws -> Void,
    loadPendingSignOut: @escaping @Sendable () throws -> PendingAuthSignOut? = { nil },
    savePendingSignOut: @escaping @Sendable (PendingAuthSignOut) throws -> Void = { _ in },
    clearPendingSignOut: @escaping @Sendable () throws -> Void = {
    },
  ) {
    self.load = load
    self.save = save
    self.delete = delete
    self.loadPendingSignOut = loadPendingSignOut
    self.savePendingSignOut = savePendingSignOut
    self.clearPendingSignOut = clearPendingSignOut
  }

  static var unavailable: Self {
    Self(
      load: { throw AuthCredentialStoreError.unavailable },
      save: { _ in throw AuthCredentialStoreError.unavailable },
      delete: { throw AuthCredentialStoreError.unavailable },
      loadPendingSignOut: { nil },
      savePendingSignOut: { _ in throw AuthCredentialStoreError.unavailable },
      clearPendingSignOut: { throw AuthCredentialStoreError.unavailable },
    )
  }
}

nonisolated struct AuthAccountCacheClient: Sendable {
  var clear: @MainActor @Sendable (UUID?) async -> Void
  var refresh: @MainActor @Sendable (UUID) async -> Void
  var bindOffline: @MainActor @Sendable (UUID) -> Void

  static var noop: Self {
    Self(
      clear: { _ in },
      refresh: { _ in },
      bindOffline: { _ in },
    )
  }
}

nonisolated extension AuthAPIClient: DependencyKey {
  static var liveValue: AuthAPIClient {
    .supabase
  }

  static var previewValue: AuthAPIClient {
    .unavailable
  }

  static var testValue: AuthAPIClient {
    .unavailable
  }
}

nonisolated extension AuthCredentialStoreClient: DependencyKey {
  static var liveValue: AuthCredentialStoreClient {
    .keychain
  }

  static var previewValue: AuthCredentialStoreClient {
    .unavailable
  }

  static var testValue: AuthCredentialStoreClient {
    .unavailable
  }
}

nonisolated extension AuthAccountCacheClient: DependencyKey {
  static var liveValue: AuthAccountCacheClient {
    .noop
  }

  static var previewValue: AuthAccountCacheClient {
    .noop
  }

  static var testValue: AuthAccountCacheClient {
    .noop
  }
}

extension DependencyValues {
  nonisolated var authAPIClient: AuthAPIClient {
    get { self[AuthAPIClient.self] }
    set { self[AuthAPIClient.self] = newValue }
  }

  nonisolated var authCredentialStore: AuthCredentialStoreClient {
    get { self[AuthCredentialStoreClient.self] }
    set { self[AuthCredentialStoreClient.self] = newValue }
  }

  nonisolated var authAccountCache: AuthAccountCacheClient {
    get { self[AuthAccountCacheClient.self] }
    set { self[AuthAccountCacheClient.self] = newValue }
  }
}

nonisolated enum AuthCredentialStoreError: Error, Equatable, Sendable {
  case invalidData
  case status(OSStatus)
  case unavailable
}

nonisolated extension AuthCredentialStoreClient {
  static var keychain: Self {
    guard let configuration = try? SupabaseAuthConfiguration.resolve() else {
      return .unavailable
    }
    let namespace = AuthCredentialStoreNamespace.supabase(
      bundleIdentifier: Bundle.main.bundleIdentifier ?? "com.whitehyun.Lens",
      baseURL: configuration.baseURL,
    )
    let store = KeychainAuthCredentialStore(namespace: namespace)
    let signOutJournal = AuthSignOutJournal(namespace: namespace)
    return Self(
      load: store.load,
      save: store.save,
      delete: store.delete,
      loadPendingSignOut: signOutJournal.load,
      savePendingSignOut: signOutJournal.save,
      clearPendingSignOut: signOutJournal.clear,
    )
  }
}

nonisolated struct AuthCredentialStoreNamespace: Equatable, Sendable {
  let service: String
  let account: String

  static func supabase(bundleIdentifier: String, baseURL: URL) -> Self {
    let digest = SHA256.hash(data: Data(baseURL.absoluteString.utf8))
      .map { String(format: "%02x", $0) }
      .joined()
    return Self(
      service: "\(bundleIdentifier).auth-session",
      account: "supabase-session-v1-\(digest)",
    )
  }
}

nonisolated struct AuthSignOutJournal: Sendable {
  let directoryURL: URL
  let fileURL: URL

  init(namespace: AuthCredentialStoreNamespace) {
    let digest = SHA256.hash(data: Data("\(namespace.service):\(namespace.account)".utf8))
      .map { String(format: "%02x", $0) }
      .joined()
    let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    directoryURL = root.appending(path: LensPreferences.dataFolder, directoryHint: .isDirectory)
      .appending(path: "Auth", directoryHint: .isDirectory)
    fileURL = directoryURL.appending(path: "pending-sign-out-\(digest).json")
  }

  init(directoryURL: URL, fileURL: URL) {
    self.directoryURL = directoryURL
    self.fileURL = fileURL
  }

  func load() throws -> PendingAuthSignOut? {
    guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
    let data: Data
    do {
      data = try Data(contentsOf: fileURL)
    } catch {
      throw AuthCredentialStoreError.unavailable
    }
    do {
      return try JSONDecoder().decode(PendingAuthSignOut.self, from: data)
    } catch {
      throw AuthCredentialStoreError.invalidData
    }
  }

  func save(_ transaction: PendingAuthSignOut) throws {
    do {
      let parentURL = directoryURL.deletingLastPathComponent()
      let parentAlreadyExisted = FileManager.default.fileExists(atPath: parentURL.path)
      let directoryAlreadyExisted = FileManager.default.fileExists(atPath: directoryURL.path)
      try FileManager.default.createDirectory(
        at: directoryURL,
        withIntermediateDirectories: true,
      )
      if !parentAlreadyExisted {
        try synchronizeDirectory(parentURL.deletingLastPathComponent())
      }
      if !directoryAlreadyExisted {
        try synchronizeDirectory(parentURL)
      }
      let data = try JSONEncoder().encode(transaction)
      try data.write(to: fileURL, options: [.atomic, .completeFileProtection])
      let handle = try FileHandle(forWritingTo: fileURL)
      try fullSynchronize(handle.fileDescriptor)
      try handle.close()
      try synchronizeDirectory(directoryURL)
    } catch {
      throw AuthCredentialStoreError.unavailable
    }
  }

  func clear() throws {
    guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
    do {
      try FileManager.default.removeItem(at: fileURL)
      try synchronizeDirectory(directoryURL)
    } catch {
      throw AuthCredentialStoreError.unavailable
    }
  }

  private func synchronizeDirectory(_ url: URL) throws {
    let descriptor = open(url.path, O_RDONLY)
    guard descriptor >= 0 else { throw AuthCredentialStoreError.unavailable }
    defer { close(descriptor) }
    try fullSynchronize(descriptor)
  }

  private func fullSynchronize(_ descriptor: Int32) throws {
    if fcntl(descriptor, F_FULLFSYNC) == 0 {
      return
    }
    guard fsync(descriptor) == 0 else { throw AuthCredentialStoreError.unavailable }
  }
}

nonisolated enum PersistedAuthSessionCodec {
  static func encode(_ session: PersistedAuthSession) throws -> Data {
    do {
      return try encoder.encode(session)
    } catch {
      throw AuthCredentialStoreError.invalidData
    }
  }

  static func decode(_ data: Data) throws -> PersistedAuthSession {
    do {
      return try decoder.decode(PersistedAuthSession.self, from: data)
    } catch {
      throw AuthCredentialStoreError.invalidData
    }
  }

  static func hasSameSerializedRepresentation(
    _ lhs: PersistedAuthSession,
    _ rhs: PersistedAuthSession,
  ) -> Bool {
    guard let lhsData = try? encode(lhs), let rhsData = try? encode(rhs) else { return false }
    return lhsData == rhsData
  }

  private static var encoder: JSONEncoder {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.sortedKeys]
    return encoder
  }

  private static var decoder: JSONDecoder {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return decoder
  }
}

private nonisolated struct KeychainAuthCredentialStore: Sendable {
  let namespace: AuthCredentialStoreNamespace

  func load() throws -> PersistedAuthSession? {
    var query = baseQuery
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne

    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    if status == errSecItemNotFound {
      return nil
    }
    guard status == errSecSuccess else { throw AuthCredentialStoreError.status(status) }
    guard let data = result as? Data else { throw AuthCredentialStoreError.invalidData }

    return try PersistedAuthSessionCodec.decode(data)
  }

  func save(_ session: PersistedAuthSession) throws {
    let data = try PersistedAuthSessionCodec.encode(session)

    let update: [String: Any] = [
      kSecValueData as String: data,
      kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
    ]
    let updateStatus = SecItemUpdate(baseQuery as CFDictionary, update as CFDictionary)
    if updateStatus == errSecSuccess {
      return
    }
    guard updateStatus == errSecItemNotFound else {
      throw AuthCredentialStoreError.status(updateStatus)
    }

    var attributes = baseQuery
    attributes.merge(update) { _, new in new }
    let addStatus = SecItemAdd(attributes as CFDictionary, nil)
    guard addStatus == errSecSuccess else { throw AuthCredentialStoreError.status(addStatus) }
  }

  func delete() throws {
    let status = SecItemDelete(baseQuery as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw AuthCredentialStoreError.status(status)
    }
  }

  private var baseQuery: [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: namespace.service,
      kSecAttrAccount as String: namespace.account,
      kSecAttrSynchronizable as String: false,
    ]
  }
}
