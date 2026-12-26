import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

public enum CropPreset: String, CaseIterable, Identifiable, Sendable {
    case blog
    case square
    case custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .blog: return String(localized: "BLOGUE")
        case .square: return String(localized: "QUADRADO")
        case .custom: return String(localized: "PERSONALIZADO")
        }
    }

    public var displayName: String {
        switch self {
        case .blog: return String(localized: "Blogue")
        case .square: return String(localized: "Quadrado")
        case .custom: return String(localized: "Personalizado")
        }
    }

    public var subtitle: String {
        "\(width)×\(height)"
    }

    public var width: Int {
        switch self {
        case .blog: return 1760
        case .square: return 1200
        case .custom: return 1600
        }
    }

    public var height: Int {
        switch self {
        case .blog: return 780
        case .square: return 1200
        case .custom: return 1066
        }
    }

    public var sonicPitchMultiplier: Double {
        switch self {
        case .blog: return 1.12
        case .square: return 1.00
        case .custom: return 0.90
        }
    }

    public var target: CropTarget {
        CropTarget(width: width, height: height, preserveAspect: false)
    }
}

public struct CropTarget: Equatable, Sendable {
    public let width: Int?
    public let height: Int?
    public let preserveAspect: Bool
    public let tag: String

    public init(width: Int?, height: Int?, preserveAspect: Bool = false, tag: String? = nil) {
        let clampedW = width.flatMap { $0 > 0 ? max(16, min(16_384, $0)) : nil }
        let clampedH = height.flatMap { $0 > 0 ? max(16, min(16_384, $0)) : nil }
        self.width = clampedW
        self.height = clampedH
        self.preserveAspect = preserveAspect
        if let tag {
            self.tag = tag
        } else if let w = clampedW, let h = clampedH {
            self.tag = preserveAspect ? "fit-\(w)x\(h)" : "\(w)x\(h)"
        } else if let w = clampedW {
            self.tag = "w\(w)"
        } else if let h = clampedH {
            self.tag = "h\(h)"
        } else {
            self.tag = "crop"
        }
    }

    public var displayLabel: String {
        switch (width, height) {
        case let (w?, h?):
            return preserveAspect ? "≤\(w)×\(h)" : "\(w)×\(h)"
        case let (w?, nil):
            return "\(w)×auto"
        case let (nil, h?):
            return "auto×\(h)"
        case (nil, nil):
            return "original"
        }
    }

    /// Calcula dimensões finais mantendo a proporção original quando `preserveAspect == true`.
    public func resolvedSize(forSourceWidth sw: Int, sourceHeight sh: Int) -> (width: Int, height: Int) {
        let safeW = max(1, sw)
        let safeH = max(1, sh)
        guard preserveAspect else {
            let w = width ?? safeW
            let h = height ?? safeH
            return (w, h)
        }
        let aspect = Double(safeW) / Double(safeH)
        switch (width, height) {
        case let (w?, h?):
            let scale = min(Double(w) / Double(safeW), Double(h) / Double(safeH))
            return (max(1, Int((Double(safeW) * scale).rounded())), max(1, Int((Double(safeH) * scale).rounded())))
        case let (w?, nil):
            let outH = max(1, Int((Double(w) / aspect).rounded()))
            return (w, outH)
        case let (nil, h?):
            let outW = max(1, Int((Double(h) * aspect).rounded()))
            return (outW, h)
        case (nil, nil):
            return (safeW, safeH)
        }
    }
}

public enum CropFocus: String, CaseIterable, Sendable {
    case smart
    case center

    public var label: String {
        switch self {
        case .smart: return String(localized: "SALIÊNCIA")
        case .center: return String(localized: "CENTRO")
        }
    }
}

public enum CropFormat: String, CaseIterable, Sendable {
    case jpeg
    case png

    public var label: String {
        switch self {
        case .jpeg: return "JPG 90%"
        case .png: return "PNG"
        }
    }

    public var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .png: return "png"
        }
    }

    public var utType: CFString {
        switch self {
        case .jpeg: return UTType.jpeg.identifier as CFString
        case .png: return UTType.png.identifier as CFString
        }
    }
}

public struct CropResult: Sendable {
    public let sourceURL: URL
    public let outputURL: URL
    public let sourceWidth: Int
    public let sourceHeight: Int
    public let targetWidth: Int
    public let targetHeight: Int
    public let outputBytes: Int64
    public let usedSaliency: Bool
    public let usedManualFocus: Bool
    public let appliedFocusCenter: CGPoint
    public let target: CropTarget
    public let format: CropFormat
}

public enum CropError: LocalizedError {
    case unreadableImage(URL)
    case renderFailed
    case writeFailed(URL)

    public var errorDescription: String? {
        switch self {
        case .unreadableImage(let u): return String(localized: "Não foi possível ler a imagem: \(u.lastPathComponent)")
        case .renderFailed: return String(localized: "Falha ao renderizar o recorte exacto.")
        case .writeFailed(let u): return String(localized: "Não foi possível guardar: \(u.lastPathComponent)")
        }
    }
}

public enum CropEngine {
    /// Calcula o rectângulo exacto de recorte (cover-fill) em coordenadas de imagem (`origin` no canto superior esquerdo),
    /// centrado em `focusCenter` (normalizado `[0, 1] × [0, 1]`, origem no canto superior esquerdo) e limitado aos bordos.
    public static func computeCropRect(
        sourceWidth: Int,
        sourceHeight: Int,
        targetWidth: Int,
        targetHeight: Int,
        focusCenter: CGPoint = CGPoint(x: 0.5, y: 0.5)
    ) -> CGRect {
        let sw = Double(max(1, sourceWidth))
        let sh = Double(max(1, sourceHeight))
        let targetAspect = Double(max(1, targetWidth)) / Double(max(1, targetHeight))
        let sourceAspect = sw / sh

        let cropW: Double
        let cropH: Double
        if sourceAspect > targetAspect {
            // Fonte mais larga que o alvo: cortar esquerda/direita
            cropH = sh
            cropW = sh * targetAspect
        } else {
            // Fonte mais alta que o alvo: cortar cima/baixo
            cropW = sw
            cropH = sw / targetAspect
        }

        let cx = min(1.0, max(0.0, Double(focusCenter.x))) * sw
        let cy = min(1.0, max(0.0, Double(focusCenter.y))) * sh

        let x = min(max(0.0, cx - cropW / 2.0), max(0.0, sw - cropW))
        let y = min(max(0.0, cy - cropH / 2.0), max(0.0, sh - cropH))

        return CGRect(
            x: x.rounded(.down),
            y: y.rounded(.down),
            width: max(1.0, min(sw - x.rounded(.down), cropW.rounded())),
            height: max(1.0, min(sh - y.rounded(.down), cropH.rounded()))
        )
    }

    /// Detecta o centro visual de interesse (atenção) via Vision, convertendo para coordenadas top-left `[0,1]`.
    public static func detectFocalCenter(in image: CGImage) -> CGPoint? {
        let request = VNGenerateAttentionBasedSaliencyImageRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
            guard let obs = request.results?.first as? VNSaliencyImageObservation,
                  let boxes = obs.salientObjects, !boxes.isEmpty else {
                return nil
            }
            var sumW = 0.0
            var sumX = 0.0
            var sumY = 0.0
            for box in boxes {
                let bb = box.boundingBox
                let area = Double(bb.width * bb.height)
                let weight = max(0.001, area * Double(box.confidence))
                sumX += Double(bb.midX) * weight
                // Vision usa origem em baixo-esquerda; converter para cima-esquerda
                sumY += (1.0 - Double(bb.midY)) * weight
                sumW += weight
            }
            guard sumW > 0 else { return nil }
            return CGPoint(x: sumX / sumW, y: sumY / sumW)
        } catch {
            return nil
        }
    }

    /// Carrega imagem respeitando orientação EXIF (ex.: fotos verticais do iPhone).
    public static func loadOrientedImage(from url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let w = (props?[kCGImagePropertyPixelWidth] as? Int) ?? 0
        let h = (props?[kCGImagePropertyPixelHeight] as? Int) ?? 0
        let maxDim = max(w, h)
        if maxDim > 0 {
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxDim
            ]
            if let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) {
                return img
            }
        }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    public static func uniqueOutputURL(for sourceURL: URL, target: CropTarget, format: CropFormat, in directory: URL? = nil) -> URL {
        let dir = directory ?? sourceURL.deletingLastPathComponent()
        let base = sourceURL.deletingPathExtension().lastPathComponent
        let ext = format.fileExtension
        let first = dir.appendingPathComponent("\(base)-\(target.tag).\(ext)")
        if !FileManager.default.fileExists(atPath: first.path) { return first }
        for n in 2...999 {
            let cand = dir.appendingPathComponent("\(base)-\(target.tag)-\(n).\(ext)")
            if !FileManager.default.fileExists(atPath: cand.path) { return cand }
        }
        return dir.appendingPathComponent("\(base)-\(target.tag)-\(Int(Date().timeIntervalSince1970)).\(ext)")
    }

    public static func crop(
        url: URL,
        target: CropTarget,
        focus: CropFocus = .smart,
        format: CropFormat = .jpeg,
        focusOverride: CGPoint? = nil,
        outputDirectory: URL? = nil,
        preloadedSource: CGImage? = nil
    ) throws -> CropResult {
        guard let source = preloadedSource ?? loadOrientedImage(from: url) else {
            throw CropError.unreadableImage(url)
        }

        let finalSize = target.resolvedSize(forSourceWidth: source.width, sourceHeight: source.height)
        let workingImage: CGImage
        let usedSaliency: Bool
        let usedManualFocus: Bool
        let appliedFocusCenter: CGPoint

        if target.preserveAspect {
            workingImage = source
            usedSaliency = false
            usedManualFocus = false
            appliedFocusCenter = CGPoint(x: 0.5, y: 0.5)
        } else {
            let center: CGPoint
            if let manual = focusOverride {
                center = manual
                usedSaliency = false
                usedManualFocus = true
            } else {
                let saliencyPoint: CGPoint? = (focus == .smart) ? detectFocalCenter(in: source) : nil
                center = saliencyPoint ?? CGPoint(x: 0.5, y: 0.5)
                usedSaliency = saliencyPoint != nil
                usedManualFocus = false
            }
            let cropRect = computeCropRect(
                sourceWidth: source.width,
                sourceHeight: source.height,
                targetWidth: finalSize.width,
                targetHeight: finalSize.height,
                focusCenter: center
            )
            guard let cropped = source.cropping(to: cropRect) else {
                throw CropError.renderFailed
            }
            workingImage = cropped
            appliedFocusCenter = CGPoint(
                x: cropRect.midX / CGFloat(max(1, source.width)),
                y: cropRect.midY / CGFloat(max(1, source.height))
            )
        }

        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let alphaInfo: CGImageAlphaInfo = (format == .png) ? .premultipliedLast : .noneSkipLast
        guard let ctx = CGContext(
            data: nil,
            width: finalSize.width,
            height: finalSize.height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: alphaInfo.rawValue
        ) else {
            throw CropError.renderFailed
        }

        ctx.interpolationQuality = .high
        ctx.setShouldAntialias(true)
        if format == .jpeg {
            ctx.setFillColor(CGColor(colorSpace: cs, components: [1, 1, 1, 1])!)
            ctx.fill(CGRect(x: 0, y: 0, width: finalSize.width, height: finalSize.height))
        }
        ctx.draw(workingImage, in: CGRect(x: 0, y: 0, width: finalSize.width, height: finalSize.height))
        guard let finalImage = ctx.makeImage() else {
            throw CropError.renderFailed
        }

        let outURL = uniqueOutputURL(for: url, target: target, format: format, in: outputDirectory)
        guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, format.utType, 1, nil) else {
            throw CropError.writeFailed(outURL)
        }
        var props: [CFString: Any] = [:]
        if format == .jpeg {
            props[kCGImageDestinationLossyCompressionQuality] = 0.90
        }
        CGImageDestinationAddImage(dest, finalImage, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw CropError.writeFailed(outURL)
        }

        let bytes = (try? FileManager.default.attributesOfItem(atPath: outURL.path)[.size] as? Int64) ?? 0
        return CropResult(
            sourceURL: url,
            outputURL: outURL,
            sourceWidth: source.width,
            sourceHeight: source.height,
            targetWidth: finalSize.width,
            targetHeight: finalSize.height,
            outputBytes: bytes,
            usedSaliency: usedSaliency,
            usedManualFocus: usedManualFocus,
            appliedFocusCenter: appliedFocusCenter,
            target: target,
            format: format
        )
    }
}
