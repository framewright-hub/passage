// Ed25519 key for Passage updates (audit 0.6.0, C2). The app carries the public key and installs an update only
// when the release zip carries a valid signature from the private key.
//
//   swift scripts/update-key.swift new            makes a key pair: the public key goes to packaging/update-key.pub,
//                                                 the private key onto the clipboard for 60 seconds (marked
//                                                 concealed, so clipboard managers skip it). Paste it into your
//                                                 password manager. It is never shown on screen.
//   swift scripts/update-key.swift public         reads a private key on standard input, prints its public key
//   swift scripts/update-key.swift sign FILE      reads the private key on standard input, prints the signature
//   swift scripts/update-key.swift verify FILE SIG PUBLIC_KEY
//
// The private key is never an argument, so it stays out of the shell history and the process list.
import Foundation
import CryptoKit
import AppKit

let args = Array(CommandLine.arguments.dropFirst())
func fail(_ s: String) -> Never { FileHandle.standardError.write((s + "\n").data(using: .utf8)!); exit(1) }
func stdinKey() -> Curve25519.Signing.PrivateKey {
    let raw = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    guard !raw.isEmpty else { fail("No private key on standard input.") }
    guard let k = Data(base64Encoded: raw), let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: k) else { fail("not a private key") }
    return key
}

switch args.first {
case "new":
    let url = URL(fileURLWithPath: "packaging/update-key.pub")
    if FileManager.default.fileExists(atPath: url.path) { fail("packaging/update-key.pub exists already; a new key would lock out every installed copy.") }
    let key = Curve25519.Signing.PrivateKey()
    try! (key.publicKey.rawRepresentation.base64EncodedString() + "\n").write(to: url, atomically: true, encoding: .utf8)
    let pb = NSPasteboard.general
    pb.clearContents()
    pb.declareTypes([.string, NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")], owner: nil)
    pb.setString(key.rawRepresentation.base64EncodedString(), forType: .string)
    pb.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
    print("Public key saved in packaging/update-key.pub.")
    print("The PRIVATE key is on the clipboard for 60 seconds. Paste it into your password manager now, nowhere else.")
    let change = pb.changeCount
    Thread.sleep(forTimeInterval: 60)
    if pb.changeCount == change { pb.clearContents() }
    print("Clipboard cleared.")
case "public":
    print(stdinKey().publicKey.rawRepresentation.base64EncodedString())
case "sign":
    guard args.count == 2 else { fail("usage: sign FILE (private key on standard input)") }
    let key = stdinKey()
    guard let data = FileManager.default.contents(atPath: args[1]) else { fail("cannot read \(args[1])") }
    print(try! key.signature(for: data).base64EncodedString())
case "verify":
    guard args.count == 4, let data = FileManager.default.contents(atPath: args[1]),
          let sig = FileManager.default.contents(atPath: args[2]).flatMap({ Data(base64Encoded: String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)) }),
          let pk = Data(base64Encoded: args[3]), let pub = try? Curve25519.Signing.PublicKey(rawRepresentation: pk) else { fail("usage: verify FILE SIG PUBLIC_KEY") }
    guard pub.isValidSignature(sig, for: data) else { fail("signature NOT valid") }
    print("signature valid")
default:
    fail("usage: new | public | sign FILE | verify FILE SIG PUBLIC_KEY")
}
