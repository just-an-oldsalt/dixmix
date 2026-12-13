import Foundation
import CryptoKit

/// Signs an Apple Music **developer token** (ES256 JWT) natively with CryptoKit.
enum DeveloperToken {
    static func sign(ttlDays: Int = Config.devTokenTTLDays) throws -> String {
        let creds = try Config.musicKitCredentials()
        return try sign(credentials: creds, ttlDays: ttlDays)
    }

    static func sign(credentials: MusicKitCredentials, ttlDays: Int) throws -> String {
        let pem = credentials.privateKeyPEM.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pem.isEmpty else {
            throw DixmixError(code: "key_unavailable", message: "MusicKit private key is empty.")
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

        let header: [String: String] = ["alg": "ES256", "kid": credentials.keyID, "typ": "JWT"]
        let payload: [String: Any] = ["iss": credentials.teamID, "iat": iat, "exp": exp]

        let headerData = try JSONSerialization.data(withJSONObject: header, options: [.sortedKeys])
        let payloadData = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        let signingInput = base64url(headerData) + "." + base64url(payloadData)

        let signature = try key.signature(for: Data(signingInput.utf8))
        return signingInput + "." + base64url(signature.rawRepresentation)
    }

    private static func base64url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}