import CryptoKit
import Foundation
import ReelStudioCore

// Makes purchase keys. Runs on the owner's Mac only; the app never contains the private key.
//   swift run licence-tool new                 makes the signing key once, and prints the public half for the app
//   swift run licence-tool public              prints the public half again
//   swift run licence-tool issue 2027-12-31    prints a key with updates until that day

let file = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".reel-studio/signing.key")

func stop(_ text: String) -> Never {
  FileHandle.standardError.write(Data("\(text)\n".utf8))
  exit(1)
}

func signingKey() -> Curve25519.Signing.PrivateKey {
  guard let text = try? String(contentsOf: file, encoding: .utf8), let data = Data(base64Encoded: text),
    let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: data)
  else { stop("No signing key yet. Run: swift run licence-tool new") }
  return key
}

switch CommandLine.arguments.dropFirst().first {
case "new":
  let key = Curve25519.Signing.PrivateKey()
  do {
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
  } catch { stop("Cannot make the folder") }
  // Never over an old one: every key sold so far depends on it.
  let descriptor = open(file.path, O_CREAT | O_EXCL | O_WRONLY, 0o600)
  guard descriptor >= 0 else { stop("There is a signing key already, at \(file.path)") }
  let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
  do { try handle.write(contentsOf: Data(key.rawRepresentation.base64EncodedString().utf8)) } catch { stop("Cannot write the key") }
  print("Saved \(file.path). Keep a copy somewhere safe: without it no more keys can be made.")
  print("Put this in mac/licence.pub:\n\(key.publicKey.rawRepresentation.base64EncodedString())")
case "public": print(signingKey().publicKey.rawRepresentation.base64EncodedString())
case "issue":
  guard let day = CommandLine.arguments.dropFirst(2).first,
    let until = try? Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day().parse(day)
  else { stop("usage: licence-tool issue 2027-12-31") }
  guard let licence = try? Purchase.issue(updatesUntil: until, privateKey: signingKey()) else { stop("Cannot sign") }
  print(licence)
default: stop("usage: licence-tool new | public | issue 2027-12-31")
}
