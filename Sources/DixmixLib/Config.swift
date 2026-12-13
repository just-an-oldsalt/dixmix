import Foundation

/// Environment-backed Apple Music API configuration.
enum Config {
    private static func env(_ name: String) -> String? {
        guard let raw = ProcessInfo.processInfo.environment[name] else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static var teamID: String { env("DIXMIX_TEAM_ID") ?? "" }
    static var keyID: String { env("DIXMIX_KEY_ID") ?? "" }
    static var storefront: String { env("DIXMIX_STOREFRONT") ?? "us" }
    static let apiBase = "https://api.music.apple.com"
    static let devTokenTTLDays = 180

    static var privateKeyPath: String {
        NSString(string: env("DIXMIX_KEY_PATH") ?? "~/.config/dixmix/AuthKey.p8")
            .expandingTildeInPath
    }

    static func requireCredentials() throws {
        var missing: [String] = []
        if teamID.isEmpty { missing.append("DIXMIX_TEAM_ID (Apple developer Team ID)") }
        if keyID.isEmpty { missing.append("DIXMIX_KEY_ID (MusicKit key ID)") }
        guard missing.isEmpty else {
            throw DixmixError(
                code: "credentials_missing",
                message: "Not configured: \(missing.joined(separator: ", ")). "
                    + "Set them in the environment; see the README."
            )
        }
    }
}