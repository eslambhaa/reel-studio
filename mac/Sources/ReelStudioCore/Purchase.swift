import CryptoKit
import Foundation

public enum PurchaseError: Error, Equatable, Sendable {
  /// Not a key of ours, or not all of it.
  case bad
  /// A good key, but this build came out after its year of updates.
  case tooNew(updatesUntil: Date)
}

/// What a customer paid for. Checked on their own Mac, without asking anyone.
public struct Purchase: Equatable, Sendable {
  public let id: UUID
  /// Builds up to this day are theirs for good.
  public let updatesUntil: Date

  private struct Payload: Codable {
    let id: UUID
    let until: String
  }
  private static let mark = "RS1"

  /// `built`: the day this app was made. The Mac's own clock is not asked: it can be wrong, and it can be changed.
  public init(_ text: String, publicKey: Data, built: Date) throws(PurchaseError) {
    // Mail programs break long lines and add marks nobody sees, and people copy the words around the key.
    let plain = String(text.unicodeScalars.filter { $0.isASCII && $0.value > 32 })
    let key64 = plain.firstMatch(of: /RS1\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]{86}/).map { String($0.0) } ?? ""
    let parts = key64.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
    guard parts.count == 3, parts[0] == Self.mark, let payload = Data(web64: parts[1]), let signature = Data(web64: parts[2]),
      let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey), key.isValidSignature(signature, for: payload),
      let read = try? JSONDecoder().decode(Payload.self, from: payload), let until = NumberDay.date(read.until)
    else { throw .bad }
    guard built <= until else { throw .tooNew(updatesUntil: until) }
    (id, updatesUntil) = (read.id, until)
  }

  /// For the owner's tool only: needs the private key, which is on their Mac and nowhere else.
  public static func issue(id: UUID = UUID(), updatesUntil: Date, privateKey: Curve25519.Signing.PrivateKey) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    let payload = try encoder.encode(Payload(id: id, until: NumberDay.name(updatesUntil)))
    return [mark, payload.web64, try privateKey.signature(for: payload).web64].joined(separator: ".")
  }
}

extension Data {
  /// Base64 that survives a link and a double click.
  fileprivate var web64: String {
    base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
  }

  fileprivate init?(web64 text: String) {
    let plain = text.replacing("-", with: "+").replacing("_", with: "/")
    self.init(base64Encoded: plain + String(repeating: "=", count: (4 - plain.count % 4) % 4))
  }
}
