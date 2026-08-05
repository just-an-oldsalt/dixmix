import Foundation
import MusicKit

/// Apple Music authorization gate. Every curation request must pass through this
/// first — MusicDataRequest and the library read both require the user to have
/// authorized dixmix.
enum MusicAccess {
    /// Ensure Apple Music access is authorized, requesting it once if needed.
    /// - Throws: ``DixmixError`` if the user has not granted access.
    @MainActor
    static func ensureAuthorized() async throws {
        var status = MusicAuthorization.currentStatus
        if status != .authorized {
            status = await MusicAuthorization.request()
        }
        guard status == .authorized else {
            throw DixmixError(
                code: "not_authorized",
                message: "Apple Music access is '\(status)'. Grant dixmix access to Apple Music."
            )
        }
    }
}
