import XCTest
@testable import DixmixLib

final class BundledMusicKitTests: XCTestCase {
    /// Committed / CI tree uses the stub (no secrets in git).
    func testDefaultBundledSnapshotIsUnset() {
        let snap = BundledMusicKit.snapshot
        XCTAssertFalse(snap.isConfigured)
        XCTAssertTrue(snap.teamID.isEmpty)
        XCTAssertTrue(snap.keyID.isEmpty)
        XCTAssertTrue(snap.privateKeyPEMBase64.isEmpty)
    }
}