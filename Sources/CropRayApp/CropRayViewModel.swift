import AppKit
import CropRayCore
import Foundation
import UniformTypeIdentifiers

@Observable
@MainActor
final class CropRayViewModel {
    var selectedPreset: CropPreset = .blog {
        didSet {
            UserDefaults.standard.set(selectedPreset.rawValue, forKey: "cropray.preset")
            CRSoundEngine.shared.playClick(pitch: selectedPreset.sonicPitchMultiplier)
            DesktopCropGun.shared.refreshHUD()
        }
    }
    var customWidth: Int? = 1600 {
        didSet {
            UserDefaults.standard.set(customWidth ?? 0, forKey: "cropray.customW")
            DesktopCropGun.shared.refreshHUD()
        }
    }
    var customHeight: Int? = 1066 {
        didSet {
            UserDefaults.standard.set(customHeight ?? 0, forKey: "cropray.customH")
            DesktopCropGun.shared.refreshHUD()
        }
    }
    var customPreserveAspect: Bool = true {
        didSet {
            UserDefaults.standard.set(customPreserveAspect, forKey: "cropray.preserveAspect")
            DesktopCropGun.shared.refreshHUD()
        }
    }
    var selectedFocus: CropFocus = .smart {
        didSet { CRSoundEngine.shared.playClick(pitch: 1.06) }
    }
    var selectedFormat: CropFormat = .jpeg {
        didSet { CRSoundEngine.shared.playClick(pitch: 0.96) }
    }
    var isMuted: Bool = false {
        didSet { CRSoundEngine.shared.isMuted = isMuted }
    }

    var sourceURL: URL?
    var sourcePixelSize: (width: Int, height: Int)?
    var originalPreview: NSImage?
    var currentResult: CropResult?
    var savedURL: URL?
    var croppedPreview: NSImage?
    var isZapping: Bool = false
    var showChamberFlash: Bool = false
    var flashID = UUID()
    var statusBanner: String?
    var lifetimeCrops: Int = UserDefaults.standard.integer(forKey: "cropray.lifetime")
    var showingCustomSheet: Bool = false

    private let sessionFolder: URL = {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("CropRay-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    init() {
        let ud = UserDefaults.standard
        if let raw = ud.string(forKey: "cropray.preset"), let p = CropPreset(rawValue: raw) {
            self.selectedPreset = p
        }
        if ud.object(forKey: "cropray.customW") != nil {
            let w = ud.integer(forKey: "cropray.customW")
            self.customWidth = w > 0 ? w : nil
        }
        if ud.object(forKey: "cropray.customH") != nil {
            let h = ud.integer(forKey: "cropray.customH")
            self.customHeight = h > 0 ? h : nil
        }
        if ud.object(forKey: "cropray.preserveAspect") != nil {
            self.customPreserveAspect = ud.bool(forKey: "cropray.preserveAspect")
        }
    }

    var customTarget: CropTarget {
        CropTarget(width: customWidth, height: customHeight, preserveAspect: customPreserveAspect)
    }

    var activeTarget: CropTarget {
        selectedPreset == .custom ? customTarget : selectedPreset.target
    }

    var specLine: String {
        let mode = activeTarget.preserveAspect ? "Proporção" : selectedPreset.title.capitalized
        return "\(activeTarget.displayLabel) px · \(mode) · \(selectedFormat.label)"
    }

    var canZap: Bool { sourceURL != nil && !isZapping }

    func selectPreset(_ preset: CropPreset) {
        if preset == .custom && selectedPreset == .custom {
            showingCustomSheet = true
            return
        }
        selectedPreset = preset
        if sourceURL != nil { zapCurrent() }
    }

    func applyCustomDimensions(width: Int?, height: Int?, preserveAspect: Bool) {
        let cleanW = width.flatMap { $0 > 0 ? max(16, min(16_384, $0)) : nil }
        let cleanH = height.flatMap { $0 > 0 ? max(16, min(16_384, $0)) : nil }
        if !preserveAspect {
            customWidth = cleanW ?? 1760
            customHeight = cleanH ?? 780
        } else {
            // Com proporção ligada, basta pelo menos uma dimensão (ou ambas para "caber dentro")
            customWidth = (cleanW == nil && cleanH == nil) ? 1600 : cleanW
            customHeight = cleanH
        }
        customPreserveAspect = preserveAspect
        selectedPreset = .custom
        showingCustomSheet = false
        CRSoundEngine.shared.playClick(pitch: 1.04)
        if sourceURL != nil { zapCurrent() }
    }

    func toggleFocus() {
        selectedFocus = (selectedFocus == .smart) ? .center : .smart
        if sourceURL != nil { zapCurrent() }
    }

    func toggleFormat() {
        selectedFormat = (selectedFormat == .jpeg) ? .png : .jpeg
        if sourceURL != nil { zapCurrent() }
    }

    func loadSourceURL(_ url: URL, autoFire: Bool = true) {
        guard let ut = UTType(filenameExtension: url.pathExtension), ut.conforms(to: .image) else {
            statusBanner = "Ficheiro não é imagem"
            return
        }
        sourceURL = url
        originalPreview = NSImage(contentsOf: url)
        if let cg = CropEngine.loadOrientedImage(from: url) {
            sourcePixelSize = (cg.width, cg.height)
        } else {
            sourcePixelSize = nil
        }
        currentResult = nil
        savedURL = nil
        croppedPreview = nil
        statusBanner = nil
        if autoFire { zapCurrent() }
    }

    func zapCurrent() {
        guard let url = sourceURL, !isZapping else { return }
        isZapping = true
        let target = activeTarget
        let focus = selectedFocus
        let format = selectedFormat
        let pitch = selectedPreset.sonicPitchMultiplier
        let outDir = sessionFolder

        CRSoundEngine.shared.playZap(pitch: pitch)
        flashID = UUID()
        showChamberFlash = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.showChamberFlash = false
        }

        Task.detached(priority: .userInitiated) {
            do {
                let res = try CropEngine.crop(url: url, target: target, focus: focus, format: format, outputDirectory: outDir)
                let preview = NSImage(contentsOf: res.outputURL)
                await MainActor.run {
                    self.currentResult = res
                    self.savedURL = nil
                    self.croppedPreview = preview
                    self.lifetimeCrops += 1
                    UserDefaults.standard.set(self.lifetimeCrops, forKey: "cropray.lifetime")
                    let kb = max(1, res.outputBytes / 1024)
                    self.statusBanner = "\(res.targetWidth)×\(res.targetHeight) · \(kb) KB"
                    self.isZapping = false
                }
            } catch {
                await MainActor.run {
                    self.statusBanner = error.localizedDescription
                    self.isZapping = false
                }
            }
        }
    }

    func zapDesktopURL(_ url: URL, completion: @escaping @MainActor (Result<CropResult, Error>) -> Void) {
        let target = activeTarget
        let focus = selectedFocus
        let format = selectedFormat
        Task.detached(priority: .userInitiated) {
            do {
                let res = try CropEngine.crop(url: url, target: target, focus: focus, format: format)
                let orig = NSImage(contentsOf: url)
                let out = NSImage(contentsOf: res.outputURL)
                await MainActor.run {
                    self.sourceURL = url
                    self.originalPreview = orig
                    self.currentResult = res
                    self.savedURL = res.outputURL
                    self.croppedPreview = out
                    self.lifetimeCrops += 1
                    UserDefaults.standard.set(self.lifetimeCrops, forKey: "cropray.lifetime")
                    let kb = max(1, res.outputBytes / 1024)
                    self.statusBanner = "\(res.targetWidth)×\(res.targetHeight) · \(kb) KB"
                    completion(.success(res))
                }
            } catch {
                await MainActor.run { completion(.failure(error)) }
            }
        }
    }

    func openFilePicker() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            loadSourceURL(url, autoFire: true)
        }
    }

    func pasteFromClipboard() {
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let first = urls.first {
            loadSourceURL(first, autoFire: true)
            return
        }
        if let img = NSImage(pasteboard: pb), let tiff = img.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("cropray-clip-\(Int(Date().timeIntervalSince1970)).png")
            if (try? png.write(to: tmp)) != nil {
                loadSourceURL(tmp, autoFire: true)
            }
        }
    }

    func copyCurrentToClipboard() {
        guard let url = currentResult?.outputURL, let img = NSImage(contentsOf: url) else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([img, url as NSURL])
        statusBanner = "Copiado para o Clipboard"
    }

    func saveCurrent() {
        if let savedURL {
            NSWorkspace.shared.activateFileViewerSelecting([savedURL])
            return
        }
        guard let res = currentResult else { return }
        if NSEvent.modifierFlags.contains(.option) {
            saveCurrentAs()
            return
        }
        let tmpPath = FileManager.default.temporaryDirectory.standardizedFileURL.path
        guard let src = sourceURL, !src.standardizedFileURL.path.hasPrefix(tmpPath) else {
            saveCurrentAs()
            return
        }
        let dest = CropEngine.uniqueOutputURL(for: src, target: activeTarget, format: selectedFormat, in: src.deletingLastPathComponent())
        if (try? FileManager.default.copyItem(at: res.outputURL, to: dest)) != nil {
            savedURL = dest
            CRSoundEngine.shared.playClick(pitch: 1.12)
            statusBanner = "Guardado: \(dest.lastPathComponent)"
        }
    }

    func saveCurrentAs() {
        guard let res = currentResult else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [selectedFormat == .png ? .png : .jpeg]
        panel.nameFieldStringValue = res.outputURL.lastPathComponent
        if panel.runModal() == .OK, let dst = panel.url {
            try? FileManager.default.removeItem(at: dst)
            if (try? FileManager.default.copyItem(at: res.outputURL, to: dst)) != nil {
                savedURL = dst
                CRSoundEngine.shared.playClick(pitch: 1.12)
                statusBanner = "Guardado: \(dst.lastPathComponent)"
            }
        }
    }

    func clearChamber() {
        sourceURL = nil
        sourcePixelSize = nil
        originalPreview = nil
        currentResult = nil
        savedURL = nil
        croppedPreview = nil
        statusBanner = nil
    }
}
