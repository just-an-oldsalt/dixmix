import Foundation
import CryptoKit

/// Signs an Apple Music **developer token** (ES256 JWT) natively with CryptoKit.
///
/// Loads the PKCS#8 PEM private key, builds the standard MusicKit header/payload,
/// and signs with P-256. Critically, the JWS signature must be the raw `r || s`
/// concatenation (64 bytes) — CryptoKit's `rawRepresentation` — **not** DER.
enum DeveloperToken {
    /// Sign a developer token valid for `ttlDays` (Apple caps this at 180).
    static func sign(ttlDays: Int = Config.devTokenTTLDays) throws -> String {
        try Config.requireCredentials()
        let pem: String
        do {
            pem = try String(contentsOfFile: Config.privateKeyPath, encoding: .utf8)
        } catch {
            throw DixmixError(
                code: "key_unavailable",
                message: "Could not read private key at \(Config.privateKeyPath). (\(error))"
            )
        }

        let key: P256.Signing.PrivateKey
        do {
            key = try P256.Signing.PrivateKey(pemRepresentation: pem)
        } catch {
            throw DixmixError(code: "key_invalid", message: "Not a valid P-256 PKCS#8 key. (\(error))")
        }

        let now = Date()
        let iat = Int(now.timeIntervalSince1970)
        let exp = Int(now.addingTimeInterval(Double(ttlDays) * 86_400).timeIntervalSince1970)

        let header: [String: String] = ["alg": "ES256", "kid": Config.keyID, "typ": "JWT"]
        let payload: [String: Any] = ["iss": Config.teamID, "iat": iat, "exp": exp]

        let headerData = try JSONSerialization.data(withJSONObject: header, options: [.sortedKeys])
        let payloadData = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        let signingInput = base64url(headerData) + "." + base64url(payloadData)

        let signature = try key.signature(for: Data(signingInput.utf8))
        return signingInput + "." + base64url(signature.rawRepresentation)
    }

    /// Base64url without padding (RFC 7515).
    private static func base64url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
