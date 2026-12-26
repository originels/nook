// Nook's update key: the releases are signed with it, and Nook installs nothing else.
//
//   swift scripts/update_key.swift generate      once: makes the key, keeps it in the macOS Keychain
//   swift scripts/update_key.swift public        prints the public half (goes in MacUpdate.publicKey)
//   swift scripts/update_key.swift sign <file>   prints the file's signature (base64), for <file>.sig
//   swift scripts/update_key.swift verify <file> <sig file>
//
// The private half never leaves the Keychain (service io.github.originels.nook, account
// update-signing-key): it is never printed, written to disk or put in git.
import CryptoKit
import Foundation
import Security

let service = "io.github.originels.nook"
let account = "update-signing-key"

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

func storedKey() -> Curve25519.Signing.PrivateKey? {
    let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true]
    var item: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
    return try? Curve25519.Signing.PrivateKey(rawRepresentation: data)
}

let args = CommandLine.arguments.dropFirst()
switch args.first {
case "generate":
    if storedKey() != nil { fail("a key is already in the Keychain; Nook only accepts updates signed with it") }
    let key = Curve25519.Signing.PrivateKey()
    let add: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                              kSecAttrAccount as String: account, kSecAttrLabel as String: "Nook update signing key",
                              kSecValueData as String: key.rawRepresentation]
    guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { fail("could not add the key to the Keychain") }
    print(key.publicKey.rawRepresentation.base64EncodedString())
case "public":
    guard let key = storedKey() else { fail("no key in the Keychain: run generate first") }
    print(key.publicKey.rawRepresentation.base64EncodedString())
case "sign":
    guard let path = args.dropFirst().first, let data = FileManager.default.contents(atPath: path) else { fail("sign <file>") }
    guard let key = storedKey() else { fail("no key in the Keychain: run generate first") }
    print(try key.signature(for: data).base64EncodedString())
case "verify":
    let rest = Array(args.dropFirst())
    guard rest.count == 2, let data = FileManager.default.contents(atPath: rest[0]),
          let sigText = try? String(contentsOfFile: rest[1], encoding: .utf8),
          let sig = Data(base64Encoded: sigText.trimmingCharacters(in: .whitespacesAndNewlines)) else { fail("verify <file> <sig file>") }
    guard let key = storedKey() else { fail("no key in the Keychain") }
    if key.publicKey.isValidSignature(sig, for: data) { print("ok") } else { fail("the signature does not match") }
default:
    fail("usage: update_key.swift generate | public | sign <file> | verify <file> <sig file>")
}
