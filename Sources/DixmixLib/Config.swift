import Foundation

/// Environment-backed Apple Music API configuration.
enum Config {
    private static func env(_ name: String) -> String? {
        guard let raw = ProcessInfo.processInfo.environment[name] else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static var storefront: String { env("DIXMIX_STOREFRONT") ?? "us" }
    static let apiBase = "https://api.music.apple.com"
    static let devTokenTTLDays = 180

    /// Resolved publisher credentials for the developer token (env overrides bundled release).
    static func musicKitCredentials() throws -> MusicKitCredentials {
        switch MusicKitCredentialResolver.resolve(
            environment: ProcessInfo.processInfo.environment,
            bundled: BundledMusicKit.snapshot
        ) {
        case .success(let creds):
            return creds
        case .failure(let error):
            throw error
        }
    }

    static func requireCredentials() throws {
        _ = try musicKitCredentials()
    }
}