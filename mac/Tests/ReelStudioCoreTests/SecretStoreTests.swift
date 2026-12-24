import Foundation
import Testing

@testable import ReelStudioCore

/// Uses a throwaway Keychain service, so the user's own keys are never touched.
private func withTemporaryStore(_ body: (SecretStore) throws -> Void) throws {
  let store = SecretStore(service: "test.reelstudio.\(UUID())")
  defer { for name in SecretName.allCases { try? store.remove(name) } }
  try body(store)
}

@Suite struct SecretStoreTests {
  @Test func savedKeyComesBack() throws {
    try withTemporaryStore { store in
      try store.set("قيمة-secret-1", for: .instagram)
      #expect(try store.get(.instagram) == "قيمة-secret-1")
    }
  }

  @Test func savingAgainReplacesTheKey() throws {
    try withTemporaryStore { store in
      try store.set("old", for: .facebook)
      try store.set("new", for: .facebook)
      #expect(try store.get(.facebook) == "new")
    }
  }

  @Test func missingKeyIsNil() throws {
    try withTemporaryStore { store in
      let value = try store.get(.ai)
      #expect(value == nil)
    }
  }

  @Test func removedKeyIsGoneAndRemovingTwiceIsFine() throws {
    try withTemporaryStore { store in
      try store.set("x", for: .cloudflare)
      try store.remove(.cloudflare)
      try store.remove(.cloudflare)
      #expect(try store.get(.cloudflare) == nil)
    }
  }

  @Test func keysDoNotMix() throws {
    try withTemporaryStore { store in
      try store.set("ig", for: .instagram)
      try store.set("fb", for: .facebook)
      #expect(try store.get(.instagram) == "ig")
      #expect(try store.get(.facebook) == "fb")
    }
  }
}
