import Foundation

/// Process-wide, time-boxed cache of the library → catalogue-id index.
///
/// Each MCP tool call builds a fresh `MusicAPIClient`, but the library rarely
/// changes within a session, so paging ~3,800 songs on every ratings call is
/// wasteful. This actor holds the built ``LibraryCatalogIndex`` with a build
/// timestamp; `MusicAPIClient.libraryCatalogIDMap()` returns it when younger than
/// ``ttl`` and rebuilds otherwise. An actor for lock-free thread safety across
/// concurrent tool calls. (Also reusable by build/weekly familiar resolution.)
actor LibraryIndexCache {
    static let shared = LibraryIndexCache()

    /// Cache lifetime — 10 minutes.
    private let ttl: TimeInterval = 600

    private var index: LibraryCatalogIndex?
    private var builtAt: Date?

    /// The cached index if still fresh, else nil.
    func current() -> LibraryCatalogIndex? {
        guard let index, let builtAt, Date().timeIntervalSince(builtAt) < ttl else { return nil }
        return index
    }

    /// Store a freshly built index and stamp it now.
    func store(_ index: LibraryCatalogIndex) {
        self.index = index
        self.builtAt = Date()
    }

    /// Drop the cache (e.g. after a known library mutation).
    func invalidate() {
        index = nil
        builtAt = nil
    }
}
