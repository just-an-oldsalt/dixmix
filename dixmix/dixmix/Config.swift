import Foundation

/// Static, non-personalized configuration.
///
/// The curation taxonomy and all tuning numbers moved to the user-editable
/// ``TasteConfig`` (loaded from `taste.json`). What remains here is the fixed
/// API base. Under the MusicDataRequest transport there is no `.p8` key, no
/// developer/user token to sign, and no hardcoded storefront.
enum Config {
    /// Apple Music REST API base URL. MusicDataRequest talks to this host.
    static let apiBase = "https://api.music.apple.com"
}
