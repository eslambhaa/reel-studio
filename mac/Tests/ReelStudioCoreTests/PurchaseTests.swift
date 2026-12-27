import CryptoKit
import Foundation
import Testing

@testable import ReelStudioCore

@Suite struct PurchaseTests {
  private let key = Curve25519.Signing.PrivateKey()
  private let until = NumberDay.date("2027-12-31")!
  private var publicKey: Data { key.publicKey.rawRepresentation }

  @Test func aSoldKeyOpensTheAppForGood() throws {
    let id = UUID()
    let text = try Purchase.issue(id: id, updatesUntil: until, privateKey: key)
    #expect(!text.contains { "+/= ".contains($0) })
    for built in ["2020-01-01", "2027-12-31"] {
      let licence = try Purchase(text, publicKey: publicKey, built: NumberDay.date(built)!)
      #expect(licence.id == id && licence.updatesUntil == until)
    }
  }

  @Test func aNewerBuildSaysWhichOneIsTheirs() throws {
    let text = try Purchase.issue(updatesUntil: until, privateKey: key)
    #expect(throws: PurchaseError.tooNew(updatesUntil: until)) {
      try Purchase(text, publicKey: publicKey, built: NumberDay.date("2028-01-01")!)
    }
  }

  @Test func whatAMailProgramDoesToItIsForgiven() throws {
    let text = try Purchase.issue(updatesUntil: until, privateKey: key)
    let broken = "  \(text.prefix(40))\r\n\(text.dropFirst(40))\u{a0}\n"
    #expect((try? Purchase(broken, publicKey: publicKey, built: until)) != nil)
    let mail = "مفتاحك يا فلان:\u{200f} \u{202b}\(text)\u{202c}\nشكرًا"
    #expect((try? Purchase(mail, publicKey: publicKey, built: until)) != nil)
  }

  @Test func anythingElseIsRefused() throws {
    let text = try Purchase.issue(updatesUntil: until, privateKey: key)
    let parts = text.split(separator: ".").map(String.init)
    let other = try Purchase.issue(updatesUntil: until, privateKey: Curve25519.Signing.PrivateKey())
    let longer = Data(#"{"id":"\#(UUID())","until":"2099-12-31"}"#.utf8).base64EncodedString().replacing("=", with: "")
    for bad in [
      "", "RS1", "RS1..", other, text.replacing("RS1", with: "RS2"), String(text.dropLast()),
      "RS1.\(longer).\(parts[2])", String(text.dropFirst(6)),
    ] {
      #expect(throws: PurchaseError.bad, "\(bad.prefix(20))") { try Purchase(bad, publicKey: publicKey, built: until) }
    }
    #expect(throws: PurchaseError.bad) { try Purchase(text, publicKey: Data([1, 2]), built: until) }
  }
}
