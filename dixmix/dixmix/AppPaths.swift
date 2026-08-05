import Foundation

/// On-disk locations for dixmix state. Under the App Sandbox these resolve
/// inside the app container's Application Support directory.
enum AppPaths {
    /// `…/Application Support/dixmix/`, created if missing.
    static var support: URL {
        let base = (try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )) ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = base.appendingPathComponent("dixmix", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// `…/Application Support/dixmix/backups/`, created if missing.
    static var backups: URL {
        let dir = support.appendingPathComponent("backups", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}
