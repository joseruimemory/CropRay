import AppKit
import CoreGraphics
import CropRayCore
import Foundation
import UniformTypeIdentifiers

@Observable
@MainActor
final class CropRayViewModel {
    private var isBootstrapping = true

    var selectedPreset: CropPreset = .blog {
        didSet {
            guard !isBootstrapping, oldValue != selectedPreset else { return }
            UserDefaults.standard.set(selectedPreset.rawValue, forKey: "cropray.preset")
            CRSoundEngine.shared.playClick(pitch: selectedPreset.sonicPitchMultiplier)
            markParametersChangedIfNeeded()
            DesktopCropGun.shared.refreshHUD()
        }
    }
    var customWidth: Int? = 1600 {
        didSet {
            guard !isBootstrapping, oldValue != customWidth else { return }
            UserDefaults.standard.set(customWidth ?? 0, forKey: "cropray.customW")
            DesktopCropGun.shared.refreshHUD()
        }
    }
    var customHeight: Int? = 1066 {
        didSet {
            guard !isBootstrapping, oldValue != customHeight else { return }
            UserDefaults.standard.set(customHeight ?? 0, forKey: "cropray.customH")
            DesktopCropGun.shared.refreshHUD()
        }
    }
    var customPreserveAspect: Bool = true {
        didSet {
            guard !isBootstrapping, oldValue != customPreserveAspect else { return }
            UserDefaults.standard.set(customPreserveAspect, forKey: "cropray.preserveAspect")
            DesktopCropGun.shared.refreshHUD()
        }
    }
    var selectedFocus: CropFocus = .smart {
        didSet {
            guard !isBootstrapping, oldValue != selectedFocus else { return }
            CRSoundEngine.shared.playClick(pitch: 1.06)
            markParametersChangedIfNeeded()
        }
    }
    var selectedFormat: CropFormat = .jpeg {
        didSet {
            guard !isBootstrapping, oldValue != selectedFormat else { return }
            CRSoundEngine.shared.playClick(pitch: 0.96)
            markParametersChangedIfNeeded()
        }
    }
    var isMuted: Bool = false {
        didSet { CRSoundEngine.shared.isMuted = isMuted }
    }

    var sourceURL: URL?
    var sourcePixelSize: (width: Int, height: Int)?
    var originalPreview: NSImage?
    private var cachedSourceCGImage: CGImage?
    var currentResult: CropResult?
    var savedURL: URL?
    var croppedPreview: NSImage?
    var manualFocusCenter: CGPoint? = nil
    var activeFocusCenter: CGPoint = CGPoint(x: 0.5, y: 0.5)
    var isZapping: Bool = false
    var needsZap: Bool = false
    var peekingOriginal: Bool = false
    var showChamberFlash: Bool = false
    var flashID = UUID()
    var statusBanner: String?
    var lifetimeCrops: Int = UserDefaults.standard.integer(forKey: "cropray.lifetime")

    // Sheet de medida personalizada (sempre sincronizada por openCustomEditor())
    var showingCustomSheet: Bool = false
    var draftWidth: String = "1600"
    var draftHeight: String = "1066"
    var draftPreserveAspect: Bool = true
    var isSyncingFields: Bool = false

    private var zapGeneration: UInt64 = 0
    private var zapTask: Task<Void, Never>?
    private var flashTask: Task<Void, Never>?

    private let sessionFolder: URL = {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("CropRay-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            try? FileManager.default.removeItem(at: dir)
        }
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
        isBootstrapping = false
    }

    var customTarget: CropTarget {
        CropTarget(width: customWidth, height: customHeight, preserveAspect: customPreserveAspect)
    }

    var activeTarget: CropTarget {
        selectedPreset == .custom ? customTarget : selectedPreset.target
    }

    var specLine: String {
        let mode = activeTarget.preserveAspect ? "Proporção" : selectedPreset.displayName
        return "\(activeTarget.displayLabel) px · \(mode) · \(selectedFormat.label)"
    }

    var canZap: Bool { sourceURL != nil }
    var hasResult: Bool { currentResult != nil }

    var resolvedTargetSize: (width: Int, height: Int)? {
        guard let src = sourcePixelSize else { return nil }
        return activeTarget.resolvedSize(forSourceWidth: src.width, sourceHeight: src.height)
    }

    /// Verdadeiro quando o enquadramento tem margem horizontal ou vertical para arrastar a fotografia.
    var canPanCrop: Bool {
        guard !activeTarget.preserveAspect,
              let src = sourcePixelSize,
              let dst = resolvedTargetSize,
              src.width > 0, src.height > 0, dst.width > 0, dst.height > 0 else {
            return false
        }
        let srcAspect = Double(src.width) / Double(src.height)
        let dstAspect = Double(dst.width) / Double(dst.height)
        return abs(srcAspect - dstAspect) > 0.005
    }

    private func markParametersChangedIfNeeded() {
        if currentResult != nil {
            needsZap = true
            savedURL = nil
            statusBanner = "Parâmetros alterados · carrega ZAP"
        }
    }

    func openCustomEditor() {
        isSyncingFields = true
        draftWidth = customWidth.map(String.init) ?? ""
        draftHeight = customHeight.map(String.init) ?? ""
        draftPreserveAspect = customPreserveAspect
        isSyncingFields = false
        showingCustomSheet = true
    }

    func selectPreset(_ preset: CropPreset, allowSheet: Bool = true) {
        if preset == .custom && selectedPreset == .custom {
            if allowSheet { openCustomEditor() }
            return
        }
        guard preset != selectedPreset else { return }
        manualFocusCenter = nil
        selectedPreset = preset
    }

    func applyCustomDimensions(width: Int?, height: Int?, preserveAspect: Bool) {
        let cleanW = width.flatMap { $0 > 0 ? max(16, min(16_384, $0)) : nil }
        let cleanH = height.flatMap { $0 > 0 ? max(16, min(16_384, $0)) : nil }
        let newW: Int?
        let newH: Int?
        if !preserveAspect {
            newW = cleanW ?? 1760
            newH = cleanH ?? 780
        } else {
            newW = (cleanW == nil && cleanH == nil) ? 1600 : cleanW
            newH = cleanH
        }
        let changed = (newW != customWidth) || (newH != customHeight) || (preserveAspect != customPreserveAspect) || (selectedPreset != .custom)
        customWidth = newW
        customHeight = newH
        customPreserveAspect = preserveAspect
        manualFocusCenter = nil
        showingCustomSheet = false

        if selectedPreset != .custom {
            selectedPreset = .custom
        } else if changed {
            CRSoundEngine.shared.playClick(pitch: 1.04)
            markParametersChangedIfNeeded()
        }
    }

    func toggleFocus() {
        manualFocusCenter = nil
        selectedFocus = (selectedFocus == .smart) ? .center : .smart
    }

    func toggleFormat() {
        selectedFormat = (selectedFormat == .jpeg) ? .png : .jpeg
    }

    func togglePeekOriginal() {
        guard currentResult != nil else { return }
        peekingOriginal.toggle()
        CRSoundEngine.shared.playClick(pitch: peekingOriginal ? 0.94 : 1.06)
    }

    private func removeObsoleteSessionOutputs(keeping keepURLs: Set<URL>) {
        let fm = FileManager.default
        let sessionPath = sessionFolder.standardizedFileURL.path
        guard let items = try? fm.contentsOfDirectory(at: sessionFolder, includingPropertiesForKeys: nil) else { return }
        let keepPaths = Set(keepURLs.map { $0.standardizedFileURL.path })
        for item in items {
            let p = item.standardizedFileURL.path
            if p.hasPrefix(sessionPath) && !keepPaths.contains(p) {
                try? fm.removeItem(at: item)
            }
        }
    }

    func loadSourceURL(_ url: URL, autoFire: Bool = false) {
        guard url.isFileURL,
              let ut = UTType(filenameExtension: url.pathExtension),
              ut.conforms(to: .image) else {
            statusBanner = "Ficheiro não é imagem"
            return
        }
        zapTask?.cancel()
        flashTask?.cancel()
        zapGeneration &+= 1
        isZapping = false
        needsZap = false
        peekingOriginal = false
        showChamberFlash = false

        sourceURL = url
        if let cg = CropEngine.loadOrientedImage(from: url) {
            cachedSourceCGImage = cg
            sourcePixelSize = (cg.width, cg.height)
            originalPreview = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        } else {
            cachedSourceCGImage = nil
            sourcePixelSize = nil
            originalPreview = NSImage(contentsOf: url)
        }
        manualFocusCenter = nil
        activeFocusCenter = CGPoint(x: 0.5, y: 0.5)
        currentResult = nil
        savedURL = nil
        croppedPreview = nil
        statusBanner = nil
        removeObsoleteSessionOutputs(keeping: [url])

        CRSoundEngine.shared.playClick(pitch: 1.05)
        if autoFire { zapCurrent() }
    }

    func zapCurrent() {
        guard let url = sourceURL else { return }
        zapTask?.cancel()
        flashTask?.cancel()
        zapGeneration &+= 1
        let myGen = zapGeneration
        isZapping = true
        peekingOriginal = false

        let target = activeTarget
        let focus = selectedFocus
        let format = selectedFormat
        let overrideFocus = manualFocusCenter
        let pitch = selectedPreset.sonicPitchMultiplier
        let outDir = sessionFolder
        let preloaded = cachedSourceCGImage

        CRSoundEngine.shared.playZap(pitch: pitch)
        flashID = UUID()
        showChamberFlash = true
        flashTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            self?.showChamberFlash = false
        }

        zapTask = Task.detached(priority: .userInitiated) {
            do {
                let res = try CropEngine.crop(
                    url: url,
                    target: target,
                    focus: focus,
                    format: format,
                    focusOverride: overrideFocus,
                    outputDirectory: outDir,
                    preloadedSource: preloaded
                )
                if Task.isCancelled {
                    try? FileManager.default.removeItem(at: res.outputURL)
                    return
                }
                let preview = NSImage(contentsOf: res.outputURL)
                await MainActor.run {
                    guard myGen == self.zapGeneration else {
                        try? FileManager.default.removeItem(at: res.outputURL)
                        return
                    }
                    self.currentResult = res
                    self.activeFocusCenter = res.appliedFocusCenter
                    self.savedURL = nil
                    self.needsZap = false
                    self.peekingOriginal = false
                    self.croppedPreview = preview
                    var keep: Set<URL> = [res.outputURL]
                    if let src = self.sourceURL { keep.insert(src) }
                    self.removeObsoleteSessionOutputs(keeping: keep)
                    self.lifetimeCrops += 1
                    UserDefaults.standard.set(self.lifetimeCrops, forKey: "cropray.lifetime")
                    let kb = max(1, res.outputBytes / 1024)
                    self.statusBanner = "\(res.targetWidth)×\(res.targetHeight) · \(kb) KB"
                    self.isZapping = false
                }
            } catch {
                await MainActor.run {
                    guard myGen == self.zapGeneration else { return }
                    self.statusBanner = error.localizedDescription
                    self.isZapping = false
                }
            }
        }
    }

    /// Re-renderiza o recorte em silêncio após arrastar a fotografia dentro da moldura (sem `playZap`, sem flash,
    /// usando a imagem orientada em cache). Se ainda estiver em `ORIGINAL`, actualiza apenas a posição visual.
    func reframeCurrent(to center: CGPoint) {
        guard let url = sourceURL else { return }
        manualFocusCenter = center
        activeFocusCenter = center

        guard currentResult != nil else {
            CRSoundEngine.shared.playClick(pitch: 1.04)
            return
        }

        savedURL = nil
        zapTask?.cancel()
        zapGeneration &+= 1
        let gen = zapGeneration
        isZapping = false

        let target = activeTarget
        let focus = selectedFocus
        let format = selectedFormat
        let outDir = sessionFolder
        let preloaded = cachedSourceCGImage
        CRSoundEngine.shared.playClick(pitch: 1.08)

        zapTask = Task.detached(priority: .userInitiated) {
            do {
                let res = try CropEngine.crop(
                    url: url,
                    target: target,
                    focus: focus,
                    format: format,
                    focusOverride: center,
                    outputDirectory: outDir,
                    preloadedSource: preloaded
                )
                if Task.isCancelled {
                    try? FileManager.default.removeItem(at: res.outputURL)
                    return
                }
                let preview = NSImage(contentsOf: res.outputURL)
                await MainActor.run {
                    guard self.zapGeneration == gen else {
                        try? FileManager.default.removeItem(at: res.outputURL)
                        return
                    }
                    self.currentResult = res
                    self.activeFocusCenter = res.appliedFocusCenter
                    self.needsZap = false
                    self.croppedPreview = preview
                    var keep: Set<URL> = [res.outputURL]
                    if let src = self.sourceURL { keep.insert(src) }
                    self.removeObsoleteSessionOutputs(keeping: keep)
                    let kb = max(1, res.outputBytes / 1024)
                    self.statusBanner = "\(res.targetWidth)×\(res.targetHeight) · \(kb) KB"
                }
            } catch {
                await MainActor.run {
                    guard self.zapGeneration == gen else { return }
                    self.statusBanner = error.localizedDescription
                }
            }
        }
    }

    /// Duplo clique na moldura: repõe pan manual em silêncio (sem `playZap` nem flash).
    func resetManualFraming() {
        guard manualFocusCenter != nil else { return }
        manualFocusCenter = nil

        guard let url = sourceURL, currentResult != nil else {
            activeFocusCenter = CGPoint(x: 0.5, y: 0.5)
            CRSoundEngine.shared.playClick(pitch: 0.96)
            return
        }

        savedURL = nil
        zapTask?.cancel()
        zapGeneration &+= 1
        let gen = zapGeneration
        isZapping = false

        let target = activeTarget
        let focus = selectedFocus
        let format = selectedFormat
        let outDir = sessionFolder
        let preloaded = cachedSourceCGImage
        CRSoundEngine.shared.playClick(pitch: 0.96)

        zapTask = Task.detached(priority: .userInitiated) {
            do {
                let res = try CropEngine.crop(
                    url: url,
                    target: target,
                    focus: focus,
                    format: format,
                    focusOverride: nil,
                    outputDirectory: outDir,
                    preloadedSource: preloaded
                )
                if Task.isCancelled {
                    try? FileManager.default.removeItem(at: res.outputURL)
                    return
                }
                let preview = NSImage(contentsOf: res.outputURL)
                await MainActor.run {
                    guard self.zapGeneration == gen else {
                        try? FileManager.default.removeItem(at: res.outputURL)
                        return
                    }
                    self.currentResult = res
                    self.activeFocusCenter = res.appliedFocusCenter
                    self.needsZap = false
                    self.croppedPreview = preview
                    var keep: Set<URL> = [res.outputURL]
                    if let src = self.sourceURL { keep.insert(src) }
                    self.removeObsoleteSessionOutputs(keeping: keep)
                    let kb = max(1, res.outputBytes / 1024)
                    self.statusBanner = "\(res.targetWidth)×\(res.targetHeight) · \(kb) KB"
                }
            } catch {
                await MainActor.run {
                    guard self.zapGeneration == gen else { return }
                    self.statusBanner = error.localizedDescription
                }
            }
        }
    }

    func zapDesktopURL(_ url: URL, completion: @escaping @MainActor (Result<CropResult, Error>) -> Void) {
        zapTask?.cancel()
        zapGeneration &+= 1
        let myGen = zapGeneration
        isZapping = true
        peekingOriginal = false

        let target = activeTarget
        let focus = selectedFocus
        let format = selectedFormat

        zapTask = Task.detached(priority: .userInitiated) {
            do {
                let oriented = CropEngine.loadOrientedImage(from: url)
                let res = try CropEngine.crop(
                    url: url,
                    target: target,
                    focus: focus,
                    format: format,
                    preloadedSource: oriented
                )
                let orig = oriented.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
                    ?? NSImage(contentsOf: url)
                let out = NSImage(contentsOf: res.outputURL)
                await MainActor.run {
                    if myGen == self.zapGeneration {
                        self.isZapping = false
                        self.needsZap = false
                        self.peekingOriginal = false
                        self.sourceURL = url
                        self.cachedSourceCGImage = oriented
                        self.sourcePixelSize = (res.sourceWidth, res.sourceHeight)
                        self.originalPreview = orig
                        self.manualFocusCenter = nil
                        self.activeFocusCenter = res.appliedFocusCenter
                        self.currentResult = res
                        self.savedURL = res.outputURL
                        self.croppedPreview = out
                        self.lifetimeCrops += 1
                        UserDefaults.standard.set(self.lifetimeCrops, forKey: "cropray.lifetime")
                        let kb = max(1, res.outputBytes / 1024)
                        self.statusBanner = "\(res.targetWidth)×\(res.targetHeight) · \(kb) KB"
                    }
                    completion(.success(res))
                }
            } catch {
                await MainActor.run {
                    if myGen == self.zapGeneration {
                        self.isZapping = false
                    }
                    completion(.failure(error))
                }
            }
        }
    }

    func openFilePicker() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            loadSourceURL(url, autoFire: false)
        }
    }

    func pasteFromClipboard() {
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let first = urls.first {
            loadSourceURL(first, autoFire: false)
            return
        }
        if let img = NSImage(pasteboard: pb), let tiff = img.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
            let tmp = sessionFolder.appendingPathComponent("cropray-clip-\(UUID().uuidString.prefix(8)).png")
            if (try? png.write(to: tmp, options: .atomic)) != nil {
                loadSourceURL(tmp, autoFire: false)
            }
        }
    }

    func copyCurrentToClipboard() {
        guard let url = currentResult?.outputURL, let img = NSImage(contentsOf: url) else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([img])
        CRSoundEngine.shared.playClick(pitch: 1.08)
        statusBanner = "Copiado para a área de transferência"
    }

    private func realFormat(for res: CropResult) -> CropFormat {
        let ext = res.outputURL.pathExtension.lowercased()
        if ext == "png" { return .png }
        if ext == "jpg" || ext == "jpeg" { return .jpeg }
        return res.format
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
        let format = realFormat(for: res)
        let dest = CropEngine.uniqueOutputURL(for: src, target: res.target, format: format, in: src.deletingLastPathComponent())
        do {
            let data = try Data(contentsOf: res.outputURL)
            try data.write(to: dest, options: .atomic)
            savedURL = dest
            CRSoundEngine.shared.playClick(pitch: 1.12)
            statusBanner = "Guardado: \(dest.lastPathComponent)"
        } catch {
            statusBanner = "Erro ao guardar: \(error.localizedDescription)"
        }
    }

    func saveCurrentAs() {
        guard let res = currentResult else { return }
        let realExt = res.outputURL.pathExtension.lowercased()
        let contentType = UTType(filenameExtension: realExt) ?? (realExt == "png" ? .png : .jpeg)
        let suggestedName: String = {
            if let src = sourceURL {
                let stem = src.deletingPathExtension().lastPathComponent
                return "\(stem)-\(res.target.tag).\(res.outputURL.pathExtension)"
            }
            return res.outputURL.lastPathComponent
        }()

        let panel = NSSavePanel()
        panel.allowedContentTypes = [contentType]
        panel.nameFieldStringValue = suggestedName
        if panel.runModal() == .OK, let dst = panel.url {
            do {
                let data = try Data(contentsOf: res.outputURL)
                try data.write(to: dst, options: .atomic)
                savedURL = dst
                CRSoundEngine.shared.playClick(pitch: 1.12)
                statusBanner = "Guardado: \(dst.lastPathComponent)"
            } catch {
                statusBanner = "Erro ao guardar: \(error.localizedDescription)"
            }
        }
    }

    func clearChamber() {
        zapTask?.cancel()
        flashTask?.cancel()
        zapGeneration &+= 1
        isZapping = false
        needsZap = false
        peekingOriginal = false
        showChamberFlash = false
        sourceURL = nil
        cachedSourceCGImage = nil
        sourcePixelSize = nil
        originalPreview = nil
        manualFocusCenter = nil
        activeFocusCenter = CGPoint(x: 0.5, y: 0.5)
        currentResult = nil
        savedURL = nil
        croppedPreview = nil
        statusBanner = nil
        cleanupSessionFolder()
    }

    func cleanupSessionFolder() {
        let fm = FileManager.default
        if let items = try? fm.contentsOfDirectory(at: sessionFolder, includingPropertiesForKeys: nil) {
            for item in items { try? fm.removeItem(at: item) }
        }
    }
}
