import AppKit
import ObjectiveC
import SwiftUI
import XCTest
@testable import CropRayApp

/// Visual check without a screen: renders the window offscreen (SwiftUI ImageRenderer) in its three trigger states
/// (no image, armed, DESCARREGADA), light and dark, in Portuguese and in English, into two contact sheets.
/// Runs only when RAYGUN_RENDER_DIR names an output folder; a normal `swift test` skips it.
/// English comes from the String Catalog compiled with xcstringstool into a bundle that has only en.lproj, which the
/// test puts in place of the main bundle while it renders.
@MainActor
final class RenderSnapshotTests: XCTestCase {
    private static let repo = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    func testContactSheets() async throws {
        guard let dir = ProcessInfo.processInfo.environment["RAYGUN_RENDER_DIR"] else {
            throw XCTSkip("set RAYGUN_RENDER_DIR to render the contact sheets")
        }
        let out = URL(fileURLWithPath: dir, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        _ = UserDefaults.standard.bool(forKey: "raygun.render") // fix the defaults domain before any bundle swap

        try await renderSheet(to: out.appendingPathComponent("CropRay-pt.png"))
        let english = try Self.englishOnlyBundle()
        try await MainBundleSwap.with(english) {
            try await renderSheet(to: out.appendingPathComponent("CropRay-en.png"))
        }
    }

    private func renderSheet(to url: URL) async throws {
        // The photo has the BLOGUE aspect (1760×780), so the chamber shows the plain result and not the drag-to-reframe
        // surface, an AppKit view that ImageRenderer can only draw as a placeholder.
        let source = try ChamberChargeTests.gradientPNG(width: 352, height: 156)
        defer { try? FileManager.default.removeItem(at: source) }
        let suite = TestDefaults()
        defer { suite.remove() }
        let empty = CropRayViewModel(defaults: suite.defaults) // a fresh suite: the start preset, BLOGUE
        let armed = CropRayViewModel(defaults: suite.defaults)
        let spent = CropRayViewModel(defaults: suite.defaults)
        for vm in [empty, armed, spent] { vm.isMuted = true }
        armed.loadSourceURL(source)
        spent.loadSourceURL(source)
        spent.pullTrigger()
        for _ in 0..<500 where spent.isZapping { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(spent.isChamberSpent)

        let row = { (scheme: ColorScheme) in
            HStack(spacing: 0) {
                ForEach([empty, armed, spent].indices, id: \.self) { i in
                    CropRayView(vm: [empty, armed, spent][i])
                }
            }
            .environment(\.colorScheme, scheme)
        }
        let sheet = VStack(spacing: 0) { row(.light); row(.dark) }
            .environment(\.locale, Locale(identifier: Bundle.main.preferredLocalizations.first ?? "pt-PT"))
        let renderer = ImageRenderer(content: sheet)
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.cgImage)
        let png = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try png.write(to: url)
        for vm in [empty, armed, spent] { vm.clearChamber() }
    }

    /// The catalog compiled for English only, in a bundle whose sole localization is en.
    static func englishOnlyBundle() throws -> Bundle {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("raygun-en-\(UUID().uuidString).bundle")
        let resources = root.appendingPathComponent("Contents/Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        let plist: [String: Any] = ["CFBundleDevelopmentRegion": "en", "CFBundleIdentifier": "raygun.render.en"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: root.appendingPathComponent("Contents/Info.plist"))
        let compile = Process()
        compile.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        compile.arguments = ["xcstringstool", "compile", repo.appendingPathComponent("Resources/Localizable.xcstrings").path,
                             "--output-directory", resources.path, "--language", "en"]
        try compile.run()
        compile.waitUntilExit()
        XCTAssertEqual(compile.terminationStatus, 0)
        return try XCTUnwrap(Bundle(url: root))
    }
}

/// Swaps `Bundle.main` for another bundle while a block runs (test-only).
@MainActor
enum MainBundleSwap {
    nonisolated(unsafe) static var replacement: Bundle?

    static func with(_ bundle: Bundle, _ body: () async throws -> Void) async throws {
        replacement = bundle
        let original = class_getClassMethod(Bundle.self, #selector(getter: Bundle.main))!
        let swapped = class_getClassMethod(MainBundleSwapTarget.self, #selector(MainBundleSwapTarget.raygunMain))!
        method_exchangeImplementations(original, swapped)
        defer { method_exchangeImplementations(original, swapped) }
        try await body()
    }
}

final class MainBundleSwapTarget: NSObject {
    @objc class func raygunMain() -> Bundle { MainBundleSwap.replacement! }
}
