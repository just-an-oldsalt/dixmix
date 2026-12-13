import Foundation

/// Resolved MusicKit publisher credentials (developer token inputs).
struct MusicKitCredentials: Equatable, Sendable {
    let teamID: String
    let keyID: String
    let privateKeyPEM: String

    enum Source: String, Equatable, Sendable {
        case environment
        case bundled
    }

    let source: Source
}

/// Bundled snapshot shipped inside release builds (see `BundledMusicKit.swift`).
struct BundledMusicKitSnapshot: Equatable, Sendable {
    let isConfigured: Bool
    let teamID: String
    let keyID: String
    /// Base64-encoded PKCS#8 PEM when configured.
    let privateKeyPEMBase64: String

    static let unset = BundledMusicKitSnapshot(
        isConfigured: false,
        teamID: "",
        keyID: "",
        privateKeyPEMBase64: ""
    )

    var privateKeyPEM: String? {
        guard isConfigured, !privateKeyPEMBase64.isEmpty else { return nil }
        guard let data = Data(base64Encoded: privateKeyPEMBase64) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

/// Chooses MusicKit credentials: explicit env vars override a release bundle.
enum MusicKitCredentialResolver {
    static func resolve(
        environment: [String: String],
        bundled: BundledMusicKitSnapshot
    ) -> Result<MusicKitCredentials, DixmixError> {
        if let envCreds = resolveFromEnvironment(environment) {
            return .success(envCreds)
        }
        if let bundledCreds = resolveFromBundled(bundled) {
            return .success(bundledCreds)
        }
        return .failure(
            DixmixError(
                code: "credentials_missing",
                message: "MusicKit is not configured for this build. Install the signed release, "
                    + "or set DIXMIX_TEAM_ID, DIXMIX_KEY_ID, and DIXMIX_KEY_PATH (see CONTRIBUTING.md)."
            )
        )
    }

    private static func trim(_ env: [String: String], _ name: String) -> String? {
        guard let raw = env[name] else { return nil }
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    private static func resolveFromEnvironment(_ env: [String: String]) -> MusicKitCredentials? {
        guard let teamID = trim(env, "DIXMIX_TEAM_ID"),
              let keyID = trim(env, "DIXMIX_KEY_ID")
        else { return nil }

        let pathRaw = trim(env, "DIXMIX_KEY_PATH") ?? "~/.config/dixmix/AuthKey.p8"
        let path = NSString(string: pathRaw).expandingTildeInPath
        let pem: String
        do {
            pem = try String(contentsOfFile: path, encoding: .utf8)
        } catch {
            return nil
        }
        guard !pem.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return MusicKitCredentials(teamID: teamID, keyID: keyID, privateKeyPEM: pem, source: .environment)
    }

    private static func resolveFromBundled(_ bundled: BundledMusicKitSnapshot) -> MusicKitCredentials? {
        guard bundled.isConfigured,
              let pem = bundled.privateKeyPEM,
              !bundled.teamID.isEmpty,
              !bundled.keyID.isEmpty
        else { return nil }
        return MusicKitCredentials(
            teamID: bundled.teamID,
            keyID: bundled.keyID,
            privateKeyPEM: pem,
            source: .bundled
        )
    }
}