// Ed25519 key for Passage updates (audit 0.6.0, C2). The app carries the public key and installs an update only
// when the release zip carries a valid signature from the private key.
//
//   swift scripts/update-key.swift new            prints the PRIVATE key (base64) and writes packaging/update-key.pub
//                                                 Store the private key at once in a password manager, not in a file
//                                                 in the repository or on the Mac used every day.
//   swift scripts/update-key.swift sign FILE      reads the private key from standard input, prints the signature
//   swift scripts/update-key.swift verify FILE SIG PUBLIC_KEY
//
// The private key is never taken as an argument, so it does not end up in the shell history or the process list.
import Foundation
import CryptoKit

let args = Array(CommandLine.arguments.dropFirst())
func fail(_ s: String) -> Never { FileHandle.standardError.write((s + "\n").data(using: .utf8)!); exit(1) }

switch args.first {
case "new":
    let key = Curve25519.Signing.PrivateKey()
    let pub = key.publicKey.rawRepresentation.base64EncodedString()
    let url = URL(fileURLWithPath: "packaging/update-key.pub")
    if FileManager.default.fileExists(atPath: url.path) { fail("packaging/update-key.pub exists already; a new key would lock out every installed copy.") }
    try! (pub + "\n").write(to: url, atomically: true, encoding: .utf8)
    print(key.rawRepresentation.base64EncodedString())
case "sign":
    guard args.count == 2 else { fail("usage: sign FILE (private key on standard input)") }
    let raw = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    guard let k = Data(base64Encoded: raw), let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: k) else { fail("not a private key") }
    guard let data = FileManager.default.contents(atPath: args[1]) else { fail("cannot read \(args[1])") }
    print(try! key.signature(for: data).base64EncodedString())
case "verify":
    guard args.count == 4, let data = FileManager.default.contents(atPath: args[1]),
          let sig = FileManager.default.contents(atPath: args[2]).flatMap({ Data(base64Encoded: String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)) }),
          let pk = Data(base64Encoded: args[3]), let pub = try? Curve25519.Signing.PublicKey(rawRepresentation: pk) else { fail("usage: verify FILE SIG PUBLIC_KEY") }
    guard pub.isValidSignature(sig, for: data) else { fail("signature NOT valid") }
    print("signature valid")
default:
    fail("usage: new | sign FILE | verify FILE SIG PUBLIC_KEY")
}
