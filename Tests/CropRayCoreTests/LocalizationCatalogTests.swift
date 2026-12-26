import Foundation
import XCTest

/// English through a String Catalog, as in Raybox and AutoMatte. PT-PT is the source language (the keys are the
/// Portuguese text, pre-1990 spelling); every key needs an English value with the same placeholders, and the app
/// declares en, pt-PT and pt (pt gets the PT-PT text, as in Raybox).
final class LocalizationCatalogTests: XCTestCase {
    private static let repo = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private static func catalog() throws -> (source: String?, strings: [String: [String: Any]]) {
        let url = repo.appendingPathComponent("Resources/Localizable.xcstrings")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        return (json["sourceLanguage"] as? String, json["strings"] as? [String: [String: Any]] ?? [:])
    }

    private static func values(_ localization: Any?) -> [String] {
        guard let loc = localization as? [String: Any] else { return [] }
        if let unit = loc["stringUnit"] as? [String: Any], let value = unit["value"] as? String { return [value] }
        var out: [String] = []
        for case let kind as [String: Any] in (loc["variations"] as? [String: Any] ?? [:]).values {
            for form in kind.values { out += values(form) }
        }
        return out
    }

    /// Format placeholders with positions and flags removed, sorted: "%1$@ · %2$lld" → ["@", "lld"].
    static func placeholders(_ s: String) -> [String] {
        let pattern = #"%(?:\d+\$)?[-+ #0]*\d*(?:\.\d+)?((?:hh|h|ll|l|q|z|t|j)?[@dDiuUxXoOfeEgGcCsSpaA])"#
        let regex = try! NSRegularExpression(pattern: pattern)
        let text = s.replacingOccurrences(of: "%%", with: "")
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).map {
            String(text[Range($0.range(at: 1), in: text)!])
        }.sorted()
    }

    func testCatalogIsPortugueseSourcedAndEveryStringHasEnglish() throws {
        let (source, strings) = try Self.catalog()
        XCTAssertEqual(source, "pt-PT")
        XCTAssertGreaterThan(strings.count, 20, "the app's text is in the catalog")
        for (key, entry) in strings.sorted(by: { $0.key < $1.key }) {
            XCTAssertNotEqual(entry["extractionState"] as? String, "stale", "stale key (no longer in the code): \(key)")
            if entry["shouldTranslate"] as? Bool == false { continue }
            let localizations = entry["localizations"] as? [String: Any]
            let english = localizations?["en"] as? [String: Any]
            let values = Self.values(english)
            XCTAssertFalse(values.isEmpty, "no English for «\(key)»")
            let isPlural = english?["variations"] != nil
            let sourceText = Self.values(localizations?["pt-PT"]).first ?? key
            for value in values where !isPlural {
                XCTAssertEqual(Self.placeholders(value), Self.placeholders(sourceText), "placeholders differ: «\(key)» → «\(value)»")
            }
        }
    }

    /// The English is British, as in AutoMatte and across the family: colour, centre, grey (group A audit, RGA-12).
    func testEnglishIsBritish() throws {
        let american = try NSRegularExpression(pattern: #"\b(center|centered|centering|color|colors|colored|gray|grayscale)\b"#, options: [.caseInsensitive])
        let (_, strings) = try Self.catalog()
        for (key, entry) in strings.sorted(by: { $0.key < $1.key }) {
            let english = (entry["localizations"] as? [String: Any])?["en"]
            for value in Self.values(english) {
                let range = NSRange(value.startIndex..., in: value)
                XCTAssertNil(american.firstMatch(in: value, range: range), "American spelling: «\(key)» → «\(value)»")
            }
        }
    }

    func testInfoPlistOffersEnglishAndBothPortuguese() throws {
        let data = try Data(contentsOf: Self.repo.appendingPathComponent("Resources/Info.plist"))
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        XCTAssertEqual(plist["CFBundleDevelopmentRegion"] as? String, "en", "other languages fall back to English")
        XCTAssertEqual(Set(plist["CFBundleLocalizations"] as? [String] ?? []), ["en", "pt-PT", "pt"])
    }

    func testBuildScriptCompilesTheCatalogIntoTheApp() throws {
        let script = try String(contentsOf: Self.repo.appendingPathComponent("Scripts/build-app.sh"), encoding: .utf8)
        XCTAssertTrue(script.contains("xcstringstool compile"), "build-app.sh compiles Resources/Localizable.xcstrings")
        XCTAssertTrue(script.contains("pt.lproj"), "build-app.sh gives pt the PT-PT text")
    }
}
