import CoreGraphics
import CryptoKit
import Security
import XCTest
@testable import Toolbox

@MainActor
final class VaultTouchIDKeyTests: XCTestCase {
    static func currentSession() -> [String: Any]? {
        CGSessionCopyCurrentDictionary() as? [String: Any]
    }

    static func lockedSessionReason(in session: [String: Any]?) -> String? {
        guard let session else { return "No active GUI session on this Mac" }
        if (session["CGSSessionScreenIsLocked"] as? Bool) == true {
            return "Mac's screen is locked"
        }
        if (session[kCGSessionOnConsoleKey as String] as? Bool) == false {
            return "Not the active console session on this Mac"
        }
        if (session[kCGSessionLoginDoneKey as String] as? Bool) == false {
            return "No logged-in session on this Mac"
        }
        return nil
    }

    static func isInteractionNotAllowed(_ error: Error) -> Bool {
        if case CryptoKitError.underlyingCoreCryptoError(let code) = error, code == errSecInteractionNotAllowed {
            return true
        }
        var current: NSError? = error as NSError
        var seen = Set<ObjectIdentifier>()
        while let nsError = current, seen.insert(ObjectIdentifier(nsError)).inserted {
            if nsError.domain == NSOSStatusErrorDomain, nsError.code == Int(errSecInteractionNotAllowed) {
                return true
            }
            current = nsError.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }

    static func skipReason(for error: Error, session: [String: Any]?) -> String? {
        guard isInteractionNotAllowed(error) else { return nil }
        return lockedSessionReason(in: session)
    }

    func testASealedPasswordOpensOnlyWithItsOwnKey() throws {
        let key = P256.KeyAgreement.PrivateKey(), stranger = P256.KeyAgreement.PrivateKey()
        let sealed = try VaultTouchIDKey.seal("round-trip-pass", to: key.publicKey, enclaveKey: Data())

        XCTAssertEqual(try VaultTouchIDKey.unseal(sealed) { try key.sharedSecretFromKeyAgreement(with: $0) }, "round-trip-pass")
        XCTAssertThrowsError(try VaultTouchIDKey.unseal(sealed) { try stranger.sharedSecretFromKeyAgreement(with: $0) })
        XCTAssertNil(sealed.box.range(of: Data("round-trip-pass".utf8)))
    }

    func testAVaultFileNameNeverReachesTheLogs() {
        let original = URL(fileURLWithPath: "/Users/someone/Downloads/My Clip [abc].mp4")
        let copy = URL(fileURLWithPath: "/Users/someone/Library/Open.noindex/My Clip [abc].mp4")
        let error = VaultMoveError.originalKept("“My Clip [abc].mp4” couldn't be removed.", copy: copy)

        let logged = VaultLog.details(error, file: original).values.joined(separator: " ")

        XCTAssertFalse(logged.contains("My Clip"), logged)
        XCTAssertFalse(logged.contains("My%20Clip"), logged)
    }

    func testLockedSessionDetectionRecognizesLockedAndNonInteractiveSessions() {
        let unlocked: [String: Any] = [
            kCGSessionOnConsoleKey as String: true,
            kCGSessionLoginDoneKey as String: true,
        ]
        XCTAssertNil(Self.lockedSessionReason(in: unlocked))

        var unlockedExplicit = unlocked
        unlockedExplicit["CGSSessionScreenIsLocked"] = false
        XCTAssertNil(Self.lockedSessionReason(in: unlockedExplicit))

        var lockedBool = unlocked
        lockedBool["CGSSessionScreenIsLocked"] = true
        XCTAssertEqual(Self.lockedSessionReason(in: lockedBool), "Mac's screen is locked")

        var lockedCFBool = unlocked
        lockedCFBool["CGSSessionScreenIsLocked"] = kCFBooleanTrue as Any
        XCTAssertEqual(Self.lockedSessionReason(in: lockedCFBool), "Mac's screen is locked")

        var lockedNumber = unlocked
        lockedNumber["CGSSessionScreenIsLocked"] = NSNumber(value: 1)
        XCTAssertEqual(Self.lockedSessionReason(in: lockedNumber), "Mac's screen is locked")

        XCTAssertEqual(Self.lockedSessionReason(in: nil), "No active GUI session on this Mac")
        XCTAssertEqual(Self.lockedSessionReason(in: [kCGSessionOnConsoleKey as String: false]),
                       "Not the active console session on this Mac")
        XCTAssertEqual(Self.lockedSessionReason(in: [kCGSessionLoginDoneKey as String: false]),
                       "No logged-in session on this Mac")
    }

    func testSaveErrorSkipsOnlyWhenInteractionIsNotAllowedAndSessionIsLocked() {
        let unlocked: [String: Any] = [
            kCGSessionOnConsoleKey as String: true,
            kCGSessionLoginDoneKey as String: true,
        ]
        let locked: [String: Any] = [
            kCGSessionOnConsoleKey as String: true,
            kCGSessionLoginDoneKey as String: true,
            "CGSSessionScreenIsLocked": true,
        ]
        let interactionNotAllowed = NSError(domain: NSOSStatusErrorDomain, code: Int(errSecInteractionNotAllowed))
        let wrapped = NSError(domain: "ToolboxTests", code: 1, userInfo: [NSUnderlyingErrorKey: interactionNotAllowed])
        let coreCrypto = CryptoKitError.underlyingCoreCryptoError(error: errSecInteractionNotAllowed)
        let otherStatus = NSError(domain: NSOSStatusErrorDomain, code: Int(errSecParam))

        XCTAssertEqual(Self.skipReason(for: interactionNotAllowed, session: locked), "Mac's screen is locked")
        XCTAssertEqual(Self.skipReason(for: wrapped, session: locked), "Mac's screen is locked")
        XCTAssertEqual(Self.skipReason(for: coreCrypto, session: locked), "Mac's screen is locked")
        XCTAssertEqual(Self.skipReason(for: interactionNotAllowed, session: nil), "No active GUI session on this Mac")

        XCTAssertNil(Self.skipReason(for: interactionNotAllowed, session: unlocked))
        XCTAssertNil(Self.skipReason(for: otherStatus, session: locked))
        XCTAssertNil(Self.skipReason(for: POSIXError(.EACCES), session: locked))
    }

    func testThePasswordIsSavedSealedAndForgotten() throws {
        guard SecureEnclave.isAvailable, VaultTouchIDKey(file: URL(fileURLWithPath: "/dev/null")).isAvailable else {
            throw XCTSkip("No Touch ID on this Mac")
        }
        if let reason = Self.lockedSessionReason(in: Self.currentSession()) {
            throw XCTSkip(reason)
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("touch-key-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let key = VaultTouchIDKey(file: folder.appendingPathComponent(VaultTouchIDKey.fileName))
        XCTAssertFalse(key.hasPassword)

        do {
            try key.save("sealed-pass-123")
        } catch {
            if let reason = Self.skipReason(for: error, session: Self.currentSession()) {
                throw XCTSkip(reason)
            }
            throw error
        }

        XCTAssertTrue(key.hasPassword)
        let stored = try Data(contentsOf: folder.appendingPathComponent(VaultTouchIDKey.fileName))
        XCTAssertNil(stored.range(of: Data("sealed-pass-123".utf8)), "the password is stored in the clear")
        let permissions = try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(VaultTouchIDKey.fileName).path)[.posixPermissions] as? Int
        XCTAssertEqual(permissions, 0o600)
        key.forget()
        XCTAssertFalse(key.hasPassword)
    }
}
