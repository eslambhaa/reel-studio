import Foundation
import Security

public enum SecretName: String, CaseIterable, Sendable {
  case instagram, facebook, cloudflare, ai, replySync, license, youtube, site
}

/// Carries only the Keychain's status code, never the key.
public struct SecretError: Error, Equatable {
  public let status: OSStatus

  public init(status: OSStatus) { self.status = status }
}

/// The user's keys, kept in the Mac's Keychain and nowhere else. There is no plain-text fallback.
public struct SecretStore: Sendable {
  private let service: String

  public init(service: String = AppInfo.bundleID) { self.service = service }

  public func set(_ value: String, for name: SecretName) throws {
    let data = Data(value.utf8)
    let update = SecItemUpdate(item(name) as CFDictionary, [kSecValueData: data] as CFDictionary)
    if update == errSecSuccess { return }
    guard update == errSecItemNotFound else { throw SecretError(status: update) }
    // shortcut: the login keychain ignores "this device only"; move to the data protection
    // keychain once the app is signed with a developer ID (M7).
    let new = item(name).merging([
      kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]) { $1 }
    try check(SecItemAdd(new as CFDictionary, nil))
  }

  public func get(_ name: SecretName) throws -> String? {
    let query = item(name).merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    if status == errSecItemNotFound { return nil }
    try check(status)
    guard let data = result as? Data, let value = String(data: data, encoding: .utf8) else {
      throw SecretError(status: errSecDecode)
    }
    return value
  }

  public func remove(_ name: SecretName) throws {
    let status = SecItemDelete(item(name) as CFDictionary)
    if status != errSecItemNotFound { try check(status) }
  }

  private func item(_ name: SecretName) -> [CFString: Any] {
    [
      kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: name.rawValue,
      kSecAttrSynchronizable: false,
    ]
  }

  private func check(_ status: OSStatus) throws {
    guard status == errSecSuccess else { throw SecretError(status: status) }
  }
}
