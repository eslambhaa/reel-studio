import CryptoKit
import Foundation
import ReelStudioCore
import Testing

@testable import ReelStudio

@MainActor @Suite struct LicensingTests {
  private let key = Curve25519.Signing.PrivateKey()
  private let built = Licensing.day("2027-01-01")!

  private func with(_ body: (SecretStore) throws -> Void) rethrows {
    let secrets = SecretStore(service: "com.eslambahaa.reelstudio.tests.\(UUID())")
    defer { try? secrets.remove(.license) }
    try body(secrets)
  }
  private func open(_ secrets: SecretStore) -> Licensing {
    Licensing(publicKey: key.publicKey.rawRepresentation, built: built, secrets: secrets)
  }

  @Test func aBuildWithoutOurKeyAsksForNothing() {
    with { #expect(Licensing(publicKey: nil, built: built, secrets: $0).state == .notNeeded) }
    #expect(AppModel { throw DatabaseError.damaged }.licensing.state.isOpen)
  }

  @Test func aGoodKeyIsRememberedAndABadOneDoesNotReplaceIt() throws {
    try with { secrets in
      let licensing = open(secrets)
      #expect(licensing.state == .missing)
      try licensing.enter("RS1.no.no")
      #expect(licensing.state == .bad && !licensing.state.isOpen)
      let until = Licensing.day("2027-12-31")!
      try licensing.enter(" \(try Purchase.issue(updatesUntil: until, privateKey: key))\n")
      #expect(licensing.state == .good(updatesUntil: until))
      try licensing.enter("RS1.no.no")
      #expect(licensing.state.isOpen)
      #expect(open(secrets).state == .good(updatesUntil: until))
    }
  }

  @Test func aKeyForOlderBuildsSaysUntilWhen() throws {
    try with { secrets in
      let licensing = open(secrets)
      try licensing.enter(try Purchase.issue(updatesUntil: Licensing.day("2026-12-31")!, privateKey: key))
      #expect(licensing.state == .tooNew(updatesUntil: Licensing.day("2026-12-31")!))
      #expect(licensing.state.text.contains("31 ديسمبر"))
    }
  }
}
