import Foundation
#if canImport(CryptoKit) && canImport(Security)
import CryptoKit
import Security

/// Shared helpers for Sign in with Apple's nonce-based replay protection.
/// Apple receives the SHA-256 of a random nonce in the request; the raw
/// nonce travels with the resulting credential so the auth backend can
/// verify the token was minted for this exact request.
enum AppleAuthSupport {
    /// Cryptographically random URL-safe nonce (Firebase's recommended flow).
    static func randomNonce(length: Int = 32) -> String {
        let charset = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")
        var result = ""
        var remaining = length
        while remaining > 0 {
            var random: UInt8 = 0
            let status = SecRandomCopyBytes(kSecRandomDefault, 1, &random)
            guard status == errSecSuccess else { continue }
            if random < charset.count {
                result.append(charset[Int(random)])
                remaining -= 1
            }
        }
        return result
    }

    static func sha256(_ input: String) -> String {
        let hash = SHA256.hash(data: Data(input.utf8))
        return hash.map { String(format: "%02x", $0) }.joined()
    }
}
#endif
