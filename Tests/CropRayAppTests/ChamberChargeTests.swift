import AVFoundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import CropRayApp

/// DESCARREGADA (EMPTY 0/1), ported from Raybox: a single-shot gun spends its one charge on a ZAP, and pulling the
/// trigger on a spent chamber only dry-fires (no second ZAP) until a setting changes or another image is loaded.
/// Dragging the photo inside the crop re-renders it silently and leaves the chamber spent, as after any ZAP.
@MainActor
final class ChamberChargeTests: XCTestCase {
    private var vm: CropRayViewModel!
    private var source: URL!
    private var suite: TestDefaults!
    private var lockedFolder: URL?

    override func setUp() async throws {
        suite = TestDefaults()
        vm = CropRayViewModel(defaults: suite.defaults) // a fresh suite: the start preset, BLOGUE
        vm.isMuted = true // the test machine stays silent
        source = try Self.gradientPNG(width: 96, height: 64) // wider than 1:1, narrower than BLOGUE: the crop can pan
    }

    override func tearDown() async throws {
        if let lockedFolder { setWritable(lockedFolder, true) }
        vm.clearChamber()
        try? FileManager.default.removeItem(at: source)
        suite.remove()
    }

    /// The tests keep the gun's settings (mute, preset, custom size, crop count) in a defaults suite of their own,
    /// never in the test runner's or the app's domain; mute is remembered across launches (group B audit, RGB-06, RGB-11).
    func testSettingsLiveInTheDefaultsTheGunWasGivenAndMuteIsRemembered() async throws {
        let keys = ["cropray.muted", "cropray.preset", "cropray.customW", "cropray.customH", "cropray.preserveAspect", "cropray.lifetime"]
        let standard = keys.map { UserDefaults.standard.object(forKey: $0) as? NSObject }
        vm.loadSourceURL(source)
        vm.applyCustomDimensions(width: 640, height: 480, preserveAspect: false)
        vm.pullTrigger()
        try await waitForZap()
        XCTAssertEqual(suite.defaults.integer(forKey: "cropray.lifetime"), 1)
        XCTAssertTrue(suite.defaults.bool(forKey: "cropray.muted"))
        XCTAssertEqual(suite.defaults.string(forKey: "cropray.preset"), "custom")
        XCTAssertEqual(suite.defaults.integer(forKey: "cropray.customW"), 640)
        XCTAssertEqual(keys.map { UserDefaults.standard.object(forKey: $0) as? NSObject }, standard, "the runner's domain is untouched")
        let relaunched = CropRayViewModel(defaults: suite.defaults)
        XCTAssertTrue(relaunched.isMuted, "mute survives a relaunch")
        XCTAssertEqual(relaunched.selectedPreset, .custom)
        XCTAssertEqual(relaunched.customWidth, 640)
        XCTAssertEqual(relaunched.lifetimeCrops, 1)
    }

    /// Makes the session folder read-only (or writable again), so the next render's write fails.
    private func setWritable(_ folder: URL, _ writable: Bool) {
        try? FileManager.default.setAttributes([.posixPermissions: writable ? 0o755 : 0o555], ofItemAtPath: folder.path)
        lockedFolder = writable ? nil : folder
    }

    /// A failed silent re-render has no new result; it is over when its error replaces `previous` in the status line.
    private func waitForBanner(other previous: String?) async throws {
        for _ in 0..<500 where vm.statusBanner == previous { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertNotEqual(vm.statusBanner, previous, "the silent re-render did not finish")
    }

    private func waitForZap() async throws {
        for _ in 0..<500 where vm.isZapping { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertFalse(vm.isZapping, "the ZAP did not finish")
    }

    /// The silent re-render after a drag has no `isZapping`; it is done when a new result replaces `previous`.
    private func waitForResult(after previous: URL?) async throws {
        for _ in 0..<500 where vm.currentResult?.outputURL == previous { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertNotEqual(vm.currentResult?.outputURL, previous, "the silent re-render did not finish")
    }

    func testOneZapSpendsTheChargeAndAnEmptyChamberDoesNotFireAgain() async throws {
        vm.loadSourceURL(source)
        XCTAssertFalse(vm.isChamberSpent, "a freshly loaded image is armed")
        vm.pullTrigger()
        XCTAssertTrue(vm.isZapping)
        try await waitForZap()
        let firstResult = try XCTUnwrap(vm.currentResult?.outputURL)
        XCTAssertTrue(vm.isChamberSpent, "one ZAP spends the single-shot chamber (0/1)")

        let shots = vm.lifetimeCrops
        let undoDepth = vm.undoStack.count
        vm.pullTrigger()
        XCTAssertFalse(vm.isZapping, "pulling the trigger on an empty chamber must not fire")
        try await waitForZap()
        XCTAssertEqual(vm.currentResult?.outputURL, firstResult)
        XCTAssertEqual(vm.lifetimeCrops, shots)
        XCTAssertEqual(vm.undoStack.count, undoDepth, "a dry fire leaves no undo step")
        XCTAssertTrue(vm.isChamberSpent)
    }

    func testChangingASettingRearmsAndUndoKeepsTheChargeOfEachState() async throws {
        vm.loadSourceURL(source)
        vm.pullTrigger()
        try await waitForZap()
        XCTAssertTrue(vm.isChamberSpent)

        vm.selectPreset(.square)
        XCTAssertFalse(vm.isChamberSpent, "a new setting re-arms the gun")
        vm.pullTrigger()
        XCTAssertTrue(vm.isZapping)
        try await waitForZap()
        XCTAssertTrue(vm.isChamberSpent)

        vm.undo() // QUADRADO chosen, the BLOGUE result on screen: armed
        XCTAssertFalse(vm.isChamberSpent)
        vm.undo() // the BLOGUE result with its own settings: spent
        XCTAssertTrue(vm.isChamberSpent)
    }

    func testEveryControlRearmsTheChamber() async throws {
        vm.loadSourceURL(source)
        vm.pullTrigger()
        try await waitForZap()
        let controls: [(String, () -> Void)] = [
            ("FOCO", { self.vm.toggleFocus() }),
            ("SAÍDA", { self.vm.toggleFormat() }),
            ("preset", { self.vm.selectPreset(.square) }),
            ("custom size", { self.vm.applyCustomDimensions(width: 640, height: 480, preserveAspect: false) }),
        ]
        for (name, change) in controls {
            XCTAssertTrue(vm.isChamberSpent)
            change()
            XCTAssertFalse(vm.isChamberSpent, "\(name) re-arms the gun")
            vm.pullTrigger()
            XCTAssertTrue(vm.isZapping, "\(name): the re-armed trigger fires")
            try await waitForZap()
        }
        XCTAssertTrue(vm.isChamberSpent)
    }

    /// Dragging the photo inside the crop keeps its own silent re-render (`reframeCurrent`, no ZAP counted); the
    /// chamber it leaves is spent, whether it was spent or re-armed by a setting before the drag.
    func testDraggingThePhotoReRendersSilentlyAndLeavesTheChamberSpent() async throws {
        vm.loadSourceURL(source)
        XCTAssertTrue(vm.canPanCrop)
        vm.pullTrigger()
        try await waitForZap()
        let shots = vm.lifetimeCrops

        var previous = vm.currentResult?.outputURL
        vm.reframeCurrent(to: CGPoint(x: 0.3, y: 0.5))
        XCTAssertFalse(vm.isZapping, "a drag is not a ZAP")
        try await waitForResult(after: previous)
        XCTAssertEqual(vm.currentResult?.usedManualFocus, true)
        XCTAssertTrue(vm.isChamberSpent, "after the silent re-render the chamber is spent")
        XCTAssertEqual(vm.lifetimeCrops, shots, "a drag counts no shot")

        previous = vm.currentResult?.outputURL
        vm.resetManualFraming()
        try await waitForResult(after: previous)
        XCTAssertEqual(vm.currentResult?.usedManualFocus, false)
        XCTAssertTrue(vm.isChamberSpent, "the double-click re-renders silently too")

        vm.pullTrigger()
        XCTAssertFalse(vm.isZapping, "the trigger dry-fires after the drag")
    }

    /// With a parameter changed since the last shot, a drag (or a double-click) only moves the framing and re-arms;
    /// it never applies the new parameters silently. The trigger then renders both (group A audit, RGA-10).
    func testADragAfterASettingChangeRearmsInsteadOfRenderingSilently() async throws {
        vm.loadSourceURL(source)
        vm.pullTrigger()
        try await waitForZap()
        let first = try XCTUnwrap(vm.currentResult?.outputURL)
        let shots = vm.lifetimeCrops

        vm.toggleFormat()
        vm.reframeCurrent(to: CGPoint(x: 0.3, y: 0.5))
        try await Task.sleep(nanoseconds: 600_000_000) // a silent re-render of this photo takes a few milliseconds
        XCTAssertEqual(vm.currentResult?.outputURL, first, "no silent re-render with the new format")
        XCTAssertTrue(vm.needsZap)
        XCTAssertFalse(vm.isChamberSpent)
        XCTAssertEqual(vm.manualFocusCenter, CGPoint(x: 0.3, y: 0.5), "the framing moved")
        vm.pullTrigger()
        XCTAssertTrue(vm.isZapping, "the trigger fires the new format and the new framing")
        try await waitForZap()
        XCTAssertEqual(vm.currentResult?.outputURL.pathExtension, "png")
        XCTAssertEqual(vm.currentResult?.usedManualFocus, true)
        XCTAssertEqual(vm.lifetimeCrops, shots + 1)
        XCTAssertTrue(vm.isChamberSpent)

        let second = vm.currentResult?.outputURL
        vm.toggleFormat() // back to JPG (FOCO would clear the manual framing itself)
        vm.resetManualFraming()
        try await Task.sleep(nanoseconds: 600_000_000)
        XCTAssertEqual(vm.currentResult?.outputURL, second, "no silent re-render with the new format")
        XCTAssertNil(vm.manualFocusCenter)
        XCTAssertFalse(vm.isChamberSpent)
        vm.pullTrigger()
        XCTAssertTrue(vm.isZapping)
        try await waitForZap()
        XCTAssertEqual(vm.currentResult?.outputURL.pathExtension, "jpg")
        XCTAssertEqual(vm.currentResult?.usedManualFocus, false)
        XCTAssertTrue(vm.isChamberSpent)
    }

    /// The trigger pulled while a drag's silent re-render is in flight dry-fires: no ZAP, no shot counted, no undo
    /// step (group B audit, RGB-02). A guard: Crop's silent re-render never sets `isZapping`.
    func testTheTriggerPulledDuringASilentReRenderDoesNotFire() async throws {
        vm.loadSourceURL(source)
        vm.pullTrigger()
        try await waitForZap()
        let shots = vm.lifetimeCrops
        let previous = vm.currentResult?.outputURL
        vm.reframeCurrent(to: CGPoint(x: 0.3, y: 0.5))
        let undoDepth = vm.undoStack.count
        XCTAssertTrue(vm.isChamberSpent, "the silent re-render keeps the spent chamber")
        vm.pullTrigger()
        XCTAssertFalse(vm.isZapping, "the trigger must not fire during the silent re-render")
        try await waitForResult(after: previous)
        XCTAssertEqual(vm.lifetimeCrops, shots)
        XCTAssertEqual(vm.undoStack.count, undoDepth)
        XCTAssertEqual(vm.currentResult?.usedManualFocus, true, "the drag's crop, not a ZAP's")
        XCTAssertTrue(vm.isChamberSpent)
    }

    /// A setting changed while the ZAP is in flight is not in the result (the render took the settings it started
    /// with), so the chamber the ZAP leaves is armed, not spent on a stale result. First render: no result yet.
    func testASettingChangedDuringTheFirstZapLeavesTheChamberArmed() async throws {
        vm.loadSourceURL(source)
        vm.pullTrigger()
        XCTAssertTrue(vm.isZapping)
        vm.toggleFormat()
        try await waitForZap()
        XCTAssertNotNil(vm.currentResult)
        XCTAssertTrue(vm.needsZap, "the result predates the new setting")
        XCTAssertFalse(vm.isChamberSpent)
        vm.pullTrigger()
        XCTAssertTrue(vm.isZapping, "the trigger fires the new setting")
        try await waitForZap()
        XCTAssertTrue(vm.isChamberSpent)
    }

    /// The framing moved (drag or double-click reset) while the first ZAP is still rendering, before any result exists:
    /// the result has the old framing, so the chamber stays armed (second review round).
    func testReframingDuringTheFirstZapLeavesTheChamberArmed() async throws {
        vm.loadSourceURL(source)
        vm.pullTrigger()
        XCTAssertTrue(vm.isZapping)
        vm.reframeCurrent(to: CGPoint(x: 0.3, y: 0.5))
        try await waitForZap()
        XCTAssertNotNil(vm.currentResult)
        XCTAssertTrue(vm.needsZap, "the result predates the new framing")
        XCTAssertFalse(vm.isChamberSpent)

        vm.clearChamber()
        vm.loadSourceURL(source)
        vm.reframeCurrent(to: CGPoint(x: 0.3, y: 0.5)) // framing set before any result
        vm.pullTrigger()
        XCTAssertTrue(vm.isZapping)
        vm.resetManualFraming()
        try await waitForZap()
        XCTAssertTrue(vm.needsZap, "the result predates the reset")
        XCTAssertFalse(vm.isChamberSpent)
    }

    func testASettingChangedDuringALaterZapLeavesTheChamberArmed() async throws {
        vm.loadSourceURL(source)
        vm.pullTrigger()
        try await waitForZap()
        vm.selectPreset(.square)
        vm.pullTrigger()
        XCTAssertTrue(vm.isZapping)
        vm.toggleFocus()
        try await waitForZap()
        XCTAssertTrue(vm.needsZap, "the result predates the new setting")
        XCTAssertFalse(vm.isChamberSpent)
    }

    /// The same for the silent re-renders of a drag and of a double-click (back to the automatic focus).
    func testASettingChangedDuringADragReRenderLeavesTheChamberArmed() async throws {
        vm.loadSourceURL(source)
        vm.pullTrigger()
        try await waitForZap()

        var previous = vm.currentResult?.outputURL
        vm.reframeCurrent(to: CGPoint(x: 0.3, y: 0.5))
        vm.toggleFormat()
        try await waitForResult(after: previous)
        XCTAssertTrue(vm.needsZap, "the dragged crop predates the new format")
        XCTAssertFalse(vm.isChamberSpent)

        vm.pullTrigger()
        try await waitForZap()
        XCTAssertTrue(vm.isChamberSpent)
        previous = vm.currentResult?.outputURL
        vm.resetManualFraming()
        vm.toggleFocus()
        try await waitForResult(after: previous)
        XCTAssertTrue(vm.needsZap, "the re-centred crop predates the new focus")
        XCTAssertFalse(vm.isChamberSpent)
    }

    func testASettingChangedDuringADesktopShotLeavesTheWindowArmed() async throws {
        let shot = expectation(description: "Desktop shot")
        var output: URL?
        vm.zapDesktopURL(source) { result in
            output = try? result.get().outputURL
            shot.fulfill()
        }
        vm.toggleFormat()
        await fulfillment(of: [shot], timeout: 10)
        defer { if let output { try? FileManager.default.removeItem(at: output) } }
        XCTAssertNotNil(vm.currentResult)
        XCTAssertTrue(vm.needsZap, "the Desktop result predates the new format")
        XCTAssertFalse(vm.isChamberSpent)
    }

    /// A silent re-render that fails leaves the old crop on screen: the chamber re-arms, so the trigger fires again.
    func testAFailedDragReRenderRearmsTheChamber() async throws {
        vm.loadSourceURL(source)
        vm.pullTrigger()
        try await waitForZap()
        let folder = try XCTUnwrap(vm.currentResult?.outputURL.deletingLastPathComponent())

        setWritable(folder, false)
        var banner = vm.statusBanner
        vm.reframeCurrent(to: CGPoint(x: 0.3, y: 0.5))
        try await waitForBanner(other: banner)
        XCTAssertTrue(vm.needsZap, "the drag's crop was not rendered")
        XCTAssertFalse(vm.isChamberSpent)

        setWritable(folder, true)
        vm.pullTrigger()
        XCTAssertTrue(vm.isZapping, "the re-armed trigger fires")
        try await waitForZap()
        XCTAssertEqual(vm.currentResult?.usedManualFocus, true)
        XCTAssertTrue(vm.isChamberSpent)

        setWritable(folder, false)
        banner = vm.statusBanner
        vm.resetManualFraming()
        try await waitForBanner(other: banner)
        XCTAssertTrue(vm.needsZap, "the double-click's crop was not rendered")
        XCTAssertFalse(vm.isChamberSpent)
    }

    /// The Desktop shot crops its own file with the automatic focus and takes the window with it (new source, manual
    /// framing cleared), cancelling a drag re-render in flight. What it leaves on screen is what the window now holds,
    /// so the chamber is rightly spent. A guard, not a red test: this already held.
    func testADesktopShotDuringADragLeavesAWindowThatMatchesItsResult() async throws {
        vm.loadSourceURL(source)
        vm.pullTrigger()
        try await waitForZap()
        vm.reframeCurrent(to: CGPoint(x: 0.3, y: 0.5))
        let shot = expectation(description: "Desktop shot")
        var output: URL?
        vm.zapDesktopURL(source) { result in
            output = try? result.get().outputURL
            shot.fulfill()
        }
        await fulfillment(of: [shot], timeout: 10)
        defer { if let output { try? FileManager.default.removeItem(at: output) } }
        XCTAssertEqual(vm.currentResult?.outputURL, output)
        XCTAssertNil(vm.manualFocusCenter, "the window's framing is the Desktop shot's automatic one")
        XCTAssertEqual(vm.currentResult?.usedManualFocus, false)
        XCTAssertTrue(vm.isChamberSpent)
    }

    func testAnotherImageRearmsTheChamber() async throws {
        vm.loadSourceURL(source)
        vm.pullTrigger()
        try await waitForZap()
        XCTAssertTrue(vm.isChamberSpent)
        let other = try Self.gradientPNG(width: 40, height: 40)
        defer { try? FileManager.default.removeItem(at: other) }
        vm.loadSourceURL(other)
        XCTAssertFalse(vm.isChamberSpent)
        vm.pullTrigger()
        XCTAssertTrue(vm.isZapping)
        try await waitForZap()
    }

    /// The Desktop gun keeps its own shot (`zapDesktopURL`); what it leaves in the window is a spent chamber too.
    func testADesktopShotLeavesTheWindowSpent() async throws {
        let shot = expectation(description: "Desktop shot")
        var output: URL?
        vm.zapDesktopURL(source) { result in
            output = try? result.get().outputURL
            shot.fulfill()
        }
        await fulfillment(of: [shot], timeout: 10)
        defer { if let output { try? FileManager.default.removeItem(at: output) } }
        XCTAssertNotNil(output)
        XCTAssertTrue(vm.isChamberSpent)
        vm.pullTrigger()
        XCTAssertFalse(vm.isZapping, "the window's trigger dry-fires after a Desktop shot")
    }

    func testNoImageNoTrigger() {
        XCTAssertFalse(vm.isChamberSpent)
        vm.pullTrigger()
        XCTAssertFalse(vm.isZapping)
        XCTAssertNil(vm.currentResult)
    }

    /// The dry-fire click is Raybox's, sample for sample (`RayboxAudioHaptics.makeDryFireClick`): 32 ms of noise,
    /// a 1420 Hz pin and a 240 Hz body, clipped at ±0.7.
    func testDryFireClickIsRayboxsClickSampleForSample() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let buffer = CRSoundEngine.makeDryFireClick(format: format)
        let sr = format.sampleRate
        let frames = Int(sr * 0.032)
        XCTAssertEqual(Int(buffer.frameLength), frames)
        let samples = try XCTUnwrap(buffer.floatChannelData?[0])
        var seed: UInt32 = 0x2F6E_2B11
        var peak: Float = 0
        var mismatches = 0, maxError: Float = 0
        for i in 0..<frames {
            let t = Double(i) / sr
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let noise = Float(Double(seed >> 8) / 8_388_608.0 - 1.0) * Float(exp(-t * 520.0)) * 0.24
            let pin = Float(sin(2.0 * .pi * 1420.0 * t)) * Float(exp(-t * 210.0)) * 0.20
            let body = Float(sin(2.0 * .pi * 240.0 * t)) * Float(exp(-t * 140.0)) * 0.16
            let expected = max(-0.7, min(0.7, noise + pin + body))
            let error = abs(samples[i] - expected)
            if error > 1e-6 { mismatches += 1 }
            maxError = max(maxError, error)
            peak = max(peak, abs(samples[i]))
        }
        XCTAssertEqual(mismatches, 0, "\(mismatches) of \(frames) samples differ from Raybox (max error \(maxError))")
        XCTAssertGreaterThan(peak, 0.1, "the click is audible")
        let zap = CRSoundEngine.makeZapBuffer(pitch: 1, format: format)
        XCTAssertLessThan(Int(buffer.frameLength) * 10, Int(zap.frameLength), "far shorter than a ZAP")
    }

    static func gradientPNG(width: Int, height: Int) throws -> URL {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        for y in 0..<height {
            for x in 0..<width {
                let t = CGFloat(x + y) / CGFloat(width + height)
                ctx.setFillColor(CGColor(colorSpace: cs, components: [t, 0.5 * t + 0.2, 1 - t, 1])!)
                ctx.fill(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cropray-chamber-\(UUID().uuidString).png")
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, try XCTUnwrap(ctx.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return url
    }
}
