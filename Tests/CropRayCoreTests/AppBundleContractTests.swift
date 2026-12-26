import Foundation
import XCTest

/// What the built app promises outside the code: its version, «Open With» from the Finder, and a signature that
/// notarisation accepts (hardened runtime and a secure timestamp, with the identity from RAYGUN_SIGN_IDENTITY).
final class AppBundleContractTests: XCTestCase {
    private static let repo = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func infoPlist() throws -> [String: Any] {
        let data = try Data(contentsOf: Self.repo.appendingPathComponent("Resources/Info.plist"))
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    func testVersionIsTheParityRelease() throws {
        let plist = try infoPlist()
        XCTAssertEqual(plist["CFBundleShortVersionString"] as? String, "0.2.0")
        XCTAssertEqual(plist["CFBundleVersion"] as? String, "2")
    }

    /// RGA2-07: the README's title names the version the app is built with.
    func testReadmeNamesTheCurrentVersion() throws {
        let version = try XCTUnwrap(try infoPlist()["CFBundleShortVersionString"] as? String)
        let readme = try String(contentsOf: Self.repo.appendingPathComponent("README.md"), encoding: .utf8)
        let title = readme.components(separatedBy: "\n").first ?? ""
        XCTAssertTrue(title.contains("`v\(version)`"), "README title: \(title)")
    }

    func testFinderCanOpenImagesWithTheApp() throws {
        let types = try XCTUnwrap(try infoPlist()["CFBundleDocumentTypes"] as? [[String: Any]], "CFBundleDocumentTypes")
        let image = try XCTUnwrap(types.first { ($0["LSItemContentTypes"] as? [String])?.contains("public.image") == true })
        XCTAssertEqual(image["CFBundleTypeRole"] as? String, "Viewer")
        XCTAssertEqual(image["LSHandlerRank"] as? String, "Alternate")
        XCTAssertEqual(image["CFBundleTypeName"] as? String, "Image")
    }

    func testBuildScriptSignsForNotarisation() throws {
        let script = try String(contentsOf: Self.repo.appendingPathComponent("Scripts/build-app.sh"), encoding: .utf8)
        XCTAssertTrue(script.contains("RAYGUN_SIGN_IDENTITY"), "the identity comes from RAYGUN_SIGN_IDENTITY")
        XCTAssertTrue(script.contains("--options runtime"), "hardened runtime")
        XCTAssertTrue(script.contains("--timestamp --sign"), "secure timestamp with the identity")
        XCTAssertFalse(script.contains("find-identity"), "no guessing from the keychain: the variable decides")
    }
}
