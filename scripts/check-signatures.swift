// Checks a file against its signature. Usage: swift check-signatures.swift <base64 public key> <base64 signature> <file>
import CryptoKit
import Foundation

let arguments = CommandLine.arguments
guard arguments.count == 4,
      let rawKey = Data(base64Encoded: arguments[1]),
      let signature = Data(base64Encoded: arguments[2]),
      let key = try? Curve25519.Signing.PublicKey(rawRepresentation: rawKey) else {
    fatalError("Expected a public key, a signature and a file")
}
guard key.isValidSignature(signature, for: try Data(contentsOf: URL(fileURLWithPath: arguments[3]))) else {
    print("::error::Wrong signature: \(arguments[3])")
    exit(1)
}
print("Signature is correct: \(arguments[3])")
