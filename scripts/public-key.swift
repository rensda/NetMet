// Reads the base64 private update key from stdin and prints its public key.
import CryptoKit
import Foundation

guard let line = readLine(), let seed = Data(base64Encoded: line), seed.count == 32 else {
    fatalError("Expected a base64-encoded 32-byte key on stdin")
}
print(try Curve25519.Signing.PrivateKey(rawRepresentation: seed).publicKey.rawRepresentation.base64EncodedString())
