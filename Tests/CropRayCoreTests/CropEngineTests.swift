import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import CropRayCore

final class CropEngineTests: XCTestCase {
    private func makeSyntheticImage(width: Int, height: Int, to url: URL) throws {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(CGColor(colorSpace: cs, components: [0.22, 0.34, 0.48, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(CGColor(colorSpace: cs, components: [0.85, 0.28, 0.22, 1])!)
        ctx.fillEllipse(in: CGRect(x: width / 4, y: height / 4, width: width / 2, height: height / 2))
        let img = ctx.makeImage()!
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, img, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }

    func testComputeCropRectBlogHighlightAspect() {
        // iPhone 4:3 (4032x3024) -> Blog 1760x780 (~2.256:1)
        let r = CropEngine.computeCropRect(
            sourceWidth: 4032, sourceHeight: 3024,
            targetWidth: 1760, targetHeight: 780,
            focusCenter: CGPoint(x: 0.5, y: 0.5)
        )
        XCTAssertEqual(r.width, 4032, accuracy: 1)
        XCTAssertEqual(r.height, 1787, accuracy: 2)
        XCTAssertEqual(r.minX, 0, accuracy: 1)
        XCTAssertEqual(r.midY, 1512, accuracy: 2)
    }

    func testComputeCropRectClampsFocusNearEdge() {
        let r = CropEngine.computeCropRect(
            sourceWidth: 2000, sourceHeight: 1000,
            targetWidth: 1200, targetHeight: 1200,
            focusCenter: CGPoint(x: 0.98, y: 0.5)
        )
        XCTAssertEqual(r.width, 1000, accuracy: 1)
        XCTAssertEqual(r.height, 1000, accuracy: 1)
        XCTAssertEqual(r.maxX, 2000, accuracy: 1)
    }

    func testCropProducesExact1760x780BlogOutput() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("CropRayTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let src = dir.appendingPathComponent("foto.png")
        try makeSyntheticImage(width: 2400, height: 1800, to: src)

        let res = try CropEngine.crop(url: src, target: CropPreset.blog.target, focus: .center, format: .jpeg, outputDirectory: dir)
        XCTAssertEqual(res.targetWidth, 1760)
        XCTAssertEqual(res.targetHeight, 780)
        XCTAssertGreaterThan(res.outputBytes, 1000)

        let outImg = CropEngine.loadOrientedImage(from: res.outputURL)
        XCTAssertEqual(outImg?.width, 1760)
        XCTAssertEqual(outImg?.height, 780)
    }

    func testPreserveAspectFitAndSingleDimension() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("CropRayAspectTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let src = dir.appendingPathComponent("foto4x3.png")
        try makeSyntheticImage(width: 2400, height: 1800, to: src)

        // Fit dentro de 1760x780 mantendo proporção 4:3 -> 1040x780
        let fitTarget = CropTarget(width: 1760, height: 780, preserveAspect: true)
        let fitRes = try CropEngine.crop(url: src, target: fitTarget, focus: .center, format: .jpeg, outputDirectory: dir)
        XCTAssertEqual(fitRes.targetWidth, 1040)
        XCTAssertEqual(fitRes.targetHeight, 780)

        // Apenas largura 1200 com proporção -> 1200x900
        let widthOnly = CropTarget(width: 1200, height: nil, preserveAspect: true)
        let wRes = try CropEngine.crop(url: src, target: widthOnly, focus: .center, format: .jpeg, outputDirectory: dir)
        XCTAssertEqual(wRes.targetWidth, 1200)
        XCTAssertEqual(wRes.targetHeight, 900)
    }

    func testManualFocusOverrideReframesOutput() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("CropRayManualTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // 2000x1000: esquerda azul, direita vermelha
        let src = dir.appendingPathComponent("split.png")
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: 2000, height: 1000, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(colorSpace: cs, components: [0.1, 0.2, 0.9, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: 1000, height: 1000))
        ctx.setFillColor(CGColor(colorSpace: cs, components: [0.9, 0.1, 0.1, 1])!)
        ctx.fill(CGRect(x: 1000, y: 0, width: 1000, height: 1000))
        let img = ctx.makeImage()!
        let dest = CGImageDestinationCreateWithURL(src as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, img, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))

        let rightRes = try CropEngine.crop(
            url: src,
            target: CropPreset.square.target,
            focus: .center,
            format: .png,
            focusOverride: CGPoint(x: 0.95, y: 0.5),
            outputDirectory: dir
        )
        XCTAssertTrue(rightRes.usedManualFocus)
        XCTAssertFalse(rightRes.usedSaliency)
        XCTAssertEqual(rightRes.appliedFocusCenter.x, 0.75, accuracy: 0.01)
    }
}
