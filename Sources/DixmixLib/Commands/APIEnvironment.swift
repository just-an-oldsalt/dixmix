import Foundation

/// Developer + user tokens for Apple Music API calls.
enum APIEnvironment {
    static func readClient() throws -> MusicAPIClient {
        try Config.requireCredentials()
        let token = try DeveloperToken.sign()
        return MusicAPIClient(devToken: token)
    }

    static func writeClient() async throws -> MusicAPIClient {
        try Config.requireCredentials()
        let dev = try DeveloperToken.sign()
        let user = try await MusicUserToken.mint(developerToken: dev)
        return MusicAPIClient(devToken: dev, userToken: user)
    }
}