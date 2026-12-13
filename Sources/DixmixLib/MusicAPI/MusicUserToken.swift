import Foundation
import StoreKit

/// Mints a **Music User Token** by feeding our own signed developer token to
/// StoreKit — the proven headless path from `swift-probe/skprobe.swift`. This is
/// what authorizes `/v1/me/...` library writes for an unprovisioned CLI.
enum MusicUserToken {
    /// Request authorization, then mint the user token.
    /// - Throws: ``DixmixError`` if the user denies access or StoreKit fails.
    static func mint(developerToken: String) async throws -> String {
        // deprecated but required for unprovisioned CLI — SKCloudServiceController
        // is soft-deprecated on macOS 15+, yet it remains the only way to obtain a
        // Music User Token without a provisioned MusicKit app + web sign-in.
        let status: SKCloudServiceAuthorizationStatus = await withCheckedContinuation { cont in
            SKCloudServiceController.requestAuthorization { cont.resume(returning: $0) }
        }
        guard status == .authorized else {
            throw DixmixError(
                code: "not_authorized",
                message: "SKCloudService authorization status \(status.rawValue) (need 3 = authorized)."
            )
        }

        let controller = SKCloudServiceController()
        return try await withCheckedThrowingContinuation { cont in
            // deprecated but required for unprovisioned CLI
            controller.requestUserToken(forDeveloperToken: developerToken) { token, error in
                if let error {
                    cont.resume(throwing: DixmixError(code: "user_token_failed", message: "\(error)"))
                } else if let token {
                    cont.resume(returning: token)
                } else {
                    cont.resume(throwing: DixmixError(code: "user_token_empty", message: "No token returned."))
                }
            }
        }
    }
}
