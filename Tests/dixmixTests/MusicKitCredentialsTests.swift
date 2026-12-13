import CryptoKit
import XCTest
@testable import DixmixLib

final class MusicKitCredentialsTests: XCTestCase {
    private func ephemeralPEM() throws -> String {
        P256.Signing.PrivateKey().pemRepresentation
    }

    func testEnvironmentOverridesBundled() throws {
        let pem = try ephemeralPEM()
        let bundled = BundledMusicKitSnapshot(
            isConfigured: true,
            teamID: "BUNDLEDTEAM",
            keyID: "BUNDLEDKEY",
            privateKeyPEMBase64: Data(pem.utf8).base64EncodedString()
        )
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let keyPath = dir.appendingPathComponent("key.p8").path
        try pem.write(toFile: keyPath, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: dir) }

        let env = [
            "DIXMIX_TEAM_ID": " ENVTEAM ",
            "DIXMIX_KEY_ID": "ENVKEY",
            "DIXMIX_KEY_PATH": keyPath,
        ]
        let creds = try XCTUnwrap(
            MusicKitCredentialResolver.resolve(environment: env, bundled: bundled).get()
        )
        XCTAssertEqual(creds.teamID, "ENVTEAM")
        XCTAssertEqual(creds.keyID, "ENVKEY")
        XCTAssertEqual(creds.source, .environment)
        XCTAssertEqual(creds.privateKeyPEM.trimmingCharacters(in: .whitespacesAndNewlines), pem)
    }

    func testBundledUsedWhenEnvAbsent() throws {
        let pem = try ephemeralPEM()
        let bundled = BundledMusicKitSnapshot(
            isConfigured: true,
            teamID: "SHIPTEAM",
            keyID: "SHIPKEY",
            privateKeyPEMBase64: Data(pem.utf8).base64EncodedString()
        )
        let creds = try XCTUnwrap(
            MusicKitCredentialResolver.resolve(environment: [:], bundled: bundled).get()
        )
        XCTAssertEqual(creds.teamID, "SHIPTEAM")
        XCTAssertEqual(creds.keyID, "SHIPKEY")
        XCTAssertEqual(creds.source, .bundled)
    }

    func testMissingEverythingReturnsCredentialsMissing() {
        let result = MusicKitCredentialResolver.resolve(
            environment: [:],
            bundled: .unset
        )
        guard case .failure(let err) = result else {
            return XCTFail("expected failure")
        }
        XCTAssertEqual(err.code, "credentials_missing")
    }

    func testPartialEnvFallsThroughToBundled() throws {
        let pem = try ephemeralPEM()
        let bundled = BundledMusicKitSnapshot(
            isConfigured: true,
            teamID: "SHIPTEAM",
            keyID: "SHIPKEY",
            privateKeyPEMBase64: Data(pem.utf8).base64EncodedString()
        )
        let env = ["DIXMIX_TEAM_ID": "ONLYTEAM"]
        let creds = try XCTUnwrap(
            MusicKitCredentialResolver.resolve(environment: env, bundled: bundled).get()
        )
        XCTAssertEqual(creds.source, .bundled)
    }

    func testDeveloperTokenProducesThreePartJWT() throws {
        let pem = try ephemeralPEM()
        let creds = MusicKitCredentials(
            teamID: "TESTTEAM",
            keyID: "TESTKEYID",
            privateKeyPEM: pem,
            source: .bundled
        )
        let jwt = try DeveloperToken.sign(credentials: creds, ttlDays: 1)
        let parts = jwt.split(separator: ".", omittingEmptySubsequences: false)
        XCTAssertEqual(parts.count, 3)
        XCTAssertFalse(parts[0].isEmpty)
        XCTAssertFalse(parts[1].isEmpty)
        XCTAssertFalse(parts[2].isEmpty)
    }

    func testBundledSnapshotInvalidBase64YieldsNoCredentials() {
        let bundled = BundledMusicKitSnapshot(
            isConfigured: true,
            teamID: "T",
            keyID: "K",
            privateKeyPEMBase64: "%%%not-base64%%%"
        )
        XCTAssertNil(bundled.privateKeyPEM)
        let result = MusicKitCredentialResolver.resolve(environment: [:], bundled: bundled)
        guard case .failure(let err) = result else {
            return XCTFail("expected failure")
        }
        XCTAssertEqual(err.code, "credentials_missing")
    }
}