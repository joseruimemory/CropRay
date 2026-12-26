import AppKit
import CoreGraphics
import CropRayCore
import Foundation
import UniformTypeIdentifiers

struct CropRaySnapshot {
    let selectedPreset: CropPreset
    let customWidth: Int?
    let customHeight: Int?
    let customPreserveAspect: Bool
    let selectedFocus: CropFocus
    let selectedFormat: CropFormat
    let manualFocusCenter: CGPoint?
    let activeFocusCenter: CGPoint
    let currentResult: CropResult?
    let croppedPreview: NSImage?
    let savedURL: URL?
    let needsZap: Bool
    let peekingOriginal: Bool
    let statusBanner: String?
}

/// What a key press of Space does in the chamber (contract §7), as in group B (RGB-13).
enum SpaceKeyAction: Equatable { case toggle, swallow, passThrough }

@Observable
@MainActor
final class CropRayViewModel {
    static let maxHistoryDepth = 15

    /// Where the gun keeps its settings (mute, preset, custom size, crop count): the app's own defaults, or a suite
    /// of the tests' own.
    let defaults: UserDefaults

    private var isBootstrapping = true
    private var isRestoringHistory = false

    var selectedPreset: CropPreset = .blog {
        didSet {
            guard !isBootstrapping, !isRestoringHistory, oldValue != selectedPreset else { return }
            defaults.set(selectedPreset.rawValue, forKey: "cropray.preset")
            CRSoundEngine.shared.playClick(pitch: selectedPreset.sonicPitchMultiplier)
            markParametersChangedIfNeeded()
            DesktopCropGun.shared.refreshHUD()
        }
    }
    var customWidth: Int? = 1600 {
        didSet {
            guard !isBootstrapping, !isRestoringHistory, oldValue != customWidth else { return }
            defaults.set(customWidth ?? 0, forKey: "cropray.customW")
            DesktopCropGun.shared.refreshHUD()
        }
    }
    var customHeight: Int? = 1066 {
        didSet {
            guard !isBootstrapping, !isRestoringHistory, oldValue != customHeight else { return }
            defaults.set(customHeight ?? 0, forKey: "cropray.customH")
            DesktopCropGun.shared.refreshHUD()
        }
    }
    var customPreserveAspect: Bool = true {
        didSet {
            guard !isBootstrapping, !isRestoringHistory, oldValue != customPreserveAspect else { return }
            defaults.set(customPreserveAspect, forKey: "cropray.preserveAspect")
            DesktopCropGun.shared.refreshHUD()
        }
    }
    var selectedFocus: CropFocus = .smart {
        didSet {
            guard !isBootstrapping, !isRestoringHistory, oldValue != selectedFocus else { return }
            CRSoundEngine.shared.playClick(pitch: 1.06)
            markParametersChangedIfNeeded()
        }
    }
    var selectedFormat: CropFormat = .jpeg {
        didSet {
            guard !isBootstrapping, !isRestoringHistory, oldValue != selectedFormat else { return }
            CRSoundEngine.shared.playClick(pitch: 0.96)
            markParametersChangedIfNeeded()
        }
    }
    /// Remembered across launches (`cropray.muted`), as in the rest of the family.
    var isMuted: Bool = false {
        didSet {
            CRSoundEngine.shared.isMuted = isMuted
            guard !isBootstrapping, oldValue != isMuted else { return }
            defaults.set(isMuted, forKey: "cropray.muted")
        }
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
    var lifetimeCrops: Int = 0

    // Sheet de medida personalizada (sempre sincronizada por openCustomEditor())
    var showingCustomSheet: Bool = false
    var draftWidth: String = "1600"
    var draftHeight: String = "1066"
    var draftPreserveAspect: Bool = true
    var isSyncingFields: Bool = false

    private(set) var undoStack: [CropRaySnapshot] = []
    private(set) var redoStack: [CropRaySnapshot] = []

    private var isReframing: Bool = false
    private var zapGeneration: UInt64 = 0
    /// Bumped by every setting change, with or without a result: a render that started on an older revision is stale.
    private var settingsRevision: UInt64 = 0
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

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let ud = defaults
        isMuted = ud.bool(forKey: "cropray.muted")
        lifetimeCrops = ud.integer(forKey: "cropray.lifetime")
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
        let mode = activeTarget.preserveAspect ? String(localized: "Proporção") : selectedPreset.displayName
        return "\(activeTarget.displayLabel) px · \(mode) · \(selectedFormat.label)"
    }

    var canZap: Bool { sourceURL != nil }

    /// DESCARREGADA (EMPTY 0/1), as in Raybox: Crop Ray is a single-shot gun. A ZAP (or a Desktop shot) spends the
    /// charge, and the result on screen is what these settings give; dragging the photo inside the crop re-renders it
    /// silently (`reframeCurrent`) and leaves the chamber spent too. It re-arms when a setting changes, another image
    /// is loaded, or Undo/Redo brings back a state that still needs its ZAP.
    var isChamberSpent: Bool { currentResult != nil && !needsZap && !isZapping }

    /// The trigger (ZAP button, ⌘↩): fires when armed, dry-fires on a spent chamber (no repeated ZAP).
    func pullTrigger() {
        guard canZap else { return }
        if isChamberSpent {
            CRSoundEngine.shared.playEmptyClick()
            return
        }
        zapCurrent()
    }
    var hasResult: Bool { currentResult != nil }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    private func makeSnapshot(peekingOverride: Bool? = nil) -> CropRaySnapshot {
        CropRaySnapshot(
            selectedPreset: selectedPreset,
            customWidth: customWidth,
            customHeight: customHeight,
            customPreserveAspect: customPreserveAspect,
            selectedFocus: selectedFocus,
            selectedFormat: selectedFormat,
            manualFocusCenter: manualFocusCenter,
            activeFocusCenter: activeFocusCenter,
            currentResult: currentResult,
            croppedPreview: croppedPreview,
            savedURL: savedURL,
            needsZap: needsZap,
            peekingOriginal: peekingOverride ?? peekingOriginal,
            statusBanner: statusBanner
        )
    }

    private func pushUndoSnapshot(peekingOverride: Bool? = nil) {
        undoStack.append(makeSnapshot(peekingOverride: peekingOverride))
        if undoStack.count > Self.maxHistoryDepth {
            undoStack.removeFirst(undoStack.count - Self.maxHistoryDepth)
        }
        redoStack.removeAll()
    }

    private func clearHistory() {
        undoStack.removeAll()
        redoStack.removeAll()
    }

    private func applySnapshot(_ snap: CropRaySnapshot) {
        isRestoringHistory = true
        defer { isRestoringHistory = false }
        selectedPreset = snap.selectedPreset
        customWidth = snap.customWidth
        customHeight = snap.customHeight
        customPreserveAspect = snap.customPreserveAspect
        selectedFocus = snap.selectedFocus
        selectedFormat = snap.selectedFormat
        manualFocusCenter = snap.manualFocusCenter
        activeFocusCenter = snap.activeFocusCenter
        currentResult = snap.currentResult
        if let res = snap.currentResult {
            croppedPreview = snap.croppedPreview ?? NSImage(contentsOf: res.outputURL)
        } else {
            croppedPreview = nil
        }
        savedURL = snap.savedURL
        needsZap = snap.needsZap
        peekingOriginal = false
        statusBanner = snap.statusBanner

        let ud = defaults
        ud.set(selectedPreset.rawValue, forKey: "cropray.preset")
        ud.set(customWidth ?? 0, forKey: "cropray.customW")
        ud.set(customHeight ?? 0, forKey: "cropray.customH")
        ud.set(customPreserveAspect, forKey: "cropray.preserveAspect")
        DesktopCropGun.shared.refreshHUD()
    }

    private func referencedSessionURLs() -> Set<URL> {
        var keep: Set<URL> = []
        if let src = sourceURL { keep.insert(src) }
        if let out = currentResult?.outputURL { keep.insert(out) }
        for snap in undoStack {
            if let out = snap.currentResult?.outputURL { keep.insert(out) }
        }
        for snap in redoStack {
            if let out = snap.currentResult?.outputURL { keep.insert(out) }
        }
        return keep
    }

    func undo() {
        guard let snap = undoStack.popLast() else { return }
        let wasReframing = isReframing
        zapTask?.cancel()
        flashTask?.cancel()
        zapGeneration &+= 1
        isZapping = false
        isReframing = false
        showChamberFlash = false

        if !wasReframing {
            redoStack.append(makeSnapshot())
            if redoStack.count > Self.maxHistoryDepth {
                redoStack.removeFirst(redoStack.count - Self.maxHistoryDepth)
            }
        }
        applySnapshot(snap)
        CRSoundEngine.shared.playClick(pitch: 0.92)
        removeObsoleteSessionOutputs(keeping: referencedSessionURLs())
    }

    func redo() {
        guard let snap = redoStack.popLast() else { return }
        zapTask?.cancel()
        flashTask?.cancel()
        zapGeneration &+= 1
        isZapping = false
        isReframing = false
        showChamberFlash = false

        undoStack.append(makeSnapshot())
        if undoStack.count > Self.maxHistoryDepth {
            undoStack.removeFirst(undoStack.count - Self.maxHistoryDepth)
        }
        applySnapshot(snap)
        CRSoundEngine.shared.playClick(pitch: 1.08)
        removeObsoleteSessionOutputs(keeping: referencedSessionURLs())
    }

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
        settingsRevision &+= 1
        if currentResult != nil {
            needsZap = true
            savedURL = nil
            statusBanner = String(localized: "Parâmetros alterados · carrega ZAP")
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
        pushUndoSnapshot()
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
        if changed {
            pushUndoSnapshot()
        }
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
        pushUndoSnapshot()
        manualFocusCenter = nil
        selectedFocus = (selectedFocus == .smart) ? .center : .smart
    }

    func toggleFormat() {
        pushUndoSnapshot()
        selectedFormat = (selectedFormat == .jpeg) ? .png : .jpeg
    }

    /// What Space does in the chamber (contract §7): with a result it switches to the original and back; with none
    /// it does nothing, and it never reaches the focused button, which could be the ZAP trigger (RGA2-09, as RGB-13 in
    /// group B). Other windows, modified Space, a focused text field and the aiming Desktop gun keep their own Space.
    static func spaceKeyAction(isPlainSpace: Bool, inMainWindow: Bool, textHasFocus: Bool, hasResult: Bool) -> SpaceKeyAction {
        guard isPlainSpace, inMainWindow, !textHasFocus else { return .passThrough }
        return hasResult ? .toggle : .swallow
    }

    func togglePeekOriginal() {
        guard currentResult != nil else { return }
        peekingOriginal.toggle()
        CRSoundEngine.shared.playClick(pitch: peekingOriginal ? 0.94 : 1.06)
    }

    private func removeObsoleteSessionOutputs(keeping keepURLs: Set<URL>) {
        guard !isZapping && !isReframing else { return }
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
            statusBanner = String(localized: "Ficheiro não é imagem")
            return
        }
        zapTask?.cancel()
        flashTask?.cancel()
        zapGeneration &+= 1
        isZapping = false
        isReframing = false
        needsZap = false
        peekingOriginal = false
        showChamberFlash = false
        clearHistory()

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
        let revision = settingsRevision
        let previousPeeking = peekingOriginal
        isZapping = true
        isReframing = false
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
                    guard myGen == self.zapGeneration, !Task.isCancelled else {
                        try? FileManager.default.removeItem(at: res.outputURL)
                        return
                    }
                    self.pushUndoSnapshot(peekingOverride: previousPeeking)
                    self.currentResult = res
                    self.activeFocusCenter = res.appliedFocusCenter
                    self.savedURL = nil
                    // A setting changed while the ZAP was in flight is not in this result: stay armed.
                    self.needsZap = self.settingsRevision != revision
                    self.peekingOriginal = false
                    self.croppedPreview = preview
                    self.isZapping = false
                    self.removeObsoleteSessionOutputs(keeping: self.referencedSessionURLs())
                    self.lifetimeCrops += 1
                    self.defaults.set(self.lifetimeCrops, forKey: "cropray.lifetime")
                    let kb = max(1, res.outputBytes / 1024)
                    self.statusBanner = self.needsZap
                        ? String(localized: "Parâmetros alterados · carrega ZAP")
                        : "\(res.targetWidth)×\(res.targetHeight) · \(kb) KB"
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
        if let prev = manualFocusCenter,
           abs(prev.x - center.x) < 0.0001 && abs(prev.y - center.y) < 0.0001 {
            return
        }
        if !isReframing {
            pushUndoSnapshot()
        }
        manualFocusCenter = center
        activeFocusCenter = center
        settingsRevision &+= 1 // a ZAP already rendering has the old framing (it must not leave the chamber spent)

        guard currentResult != nil else {
            CRSoundEngine.shared.playClick(pitch: 1.04)
            return
        }
        // A parameter changed since the last shot: the drag only moves the framing and the chamber stays armed, so the
        // new parameters are never applied silently; the trigger renders both. The silent re-render below is for
        // unchanged parameters only (group A audit, RGA-10).
        guard !needsZap else {
            cancelSilentReRender()
            CRSoundEngine.shared.playClick(pitch: 1.04)
            return
        }

        savedURL = nil
        zapTask?.cancel()
        zapGeneration &+= 1
        let gen = zapGeneration
        let revision = settingsRevision
        isZapping = false
        isReframing = true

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
                    guard self.zapGeneration == gen, !Task.isCancelled else {
                        try? FileManager.default.removeItem(at: res.outputURL)
                        return
                    }
                    self.isReframing = false
                    self.currentResult = res
                    self.activeFocusCenter = res.appliedFocusCenter
                    // A setting changed while the re-render was in flight is not in this crop: stay armed.
                    self.needsZap = self.settingsRevision != revision
                    self.croppedPreview = preview
                    self.removeObsoleteSessionOutputs(keeping: self.referencedSessionURLs())
                    let kb = max(1, res.outputBytes / 1024)
                    self.statusBanner = self.needsZap
                        ? String(localized: "Parâmetros alterados · carrega ZAP")
                        : "\(res.targetWidth)×\(res.targetHeight) · \(kb) KB"
                }
            } catch {
                await MainActor.run {
                    guard self.zapGeneration == gen else { return }
                    self.isReframing = false
                    self.needsZap = true // the old crop stays on screen and is not this framing: re-arm
                    self.statusBanner = error.localizedDescription
                }
            }
        }
    }

    /// Drops a silent re-render still in flight: it carries an older framing, and its result must not replace the
    /// framing the user has just set while the chamber is armed.
    private func cancelSilentReRender() {
        guard isReframing else { return }
        zapTask?.cancel()
        zapGeneration &+= 1
        isReframing = false
    }

    /// Duplo clique na moldura: repõe pan manual em silêncio (sem `playZap` nem flash).
    func resetManualFraming() {
        guard manualFocusCenter != nil else { return }
        if !isReframing {
            pushUndoSnapshot()
        }
        manualFocusCenter = nil
        settingsRevision &+= 1 // a ZAP already rendering has the old framing (it must not leave the chamber spent)

        // No result yet, or a parameter changed since the last shot (RGA-10, as in `reframeCurrent`): no silent
        // re-render; the automatic focus is found by the next ZAP.
        guard let url = sourceURL, currentResult != nil, !needsZap else {
            cancelSilentReRender()
            activeFocusCenter = CGPoint(x: 0.5, y: 0.5)
            CRSoundEngine.shared.playClick(pitch: 0.96)
            return
        }

        savedURL = nil
        zapTask?.cancel()
        zapGeneration &+= 1
        let gen = zapGeneration
        let revision = settingsRevision
        isZapping = false
        isReframing = true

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
                    guard self.zapGeneration == gen, !Task.isCancelled else {
                        try? FileManager.default.removeItem(at: res.outputURL)
                        return
                    }
                    self.isReframing = false
                    self.currentResult = res
                    self.activeFocusCenter = res.appliedFocusCenter
                    // A setting changed while the re-render was in flight is not in this crop: stay armed.
                    self.needsZap = self.settingsRevision != revision
                    self.croppedPreview = preview
                    self.removeObsoleteSessionOutputs(keeping: self.referencedSessionURLs())
                    let kb = max(1, res.outputBytes / 1024)
                    self.statusBanner = self.needsZap
                        ? String(localized: "Parâmetros alterados · carrega ZAP")
                        : "\(res.targetWidth)×\(res.targetHeight) · \(kb) KB"
                }
            } catch {
                await MainActor.run {
                    guard self.zapGeneration == gen else { return }
                    self.isReframing = false
                    self.needsZap = true // the old crop stays on screen and is not this framing: re-arm
                    self.statusBanner = error.localizedDescription
                }
            }
        }
    }

    func zapDesktopURL(_ url: URL, completion: @escaping @MainActor (Result<CropResult, Error>) -> Void) {
        zapTask?.cancel()
        zapGeneration &+= 1
        let myGen = zapGeneration
        let revision = settingsRevision
        isZapping = true
        isReframing = false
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
                        self.clearHistory()
                        self.isZapping = false
                        self.isReframing = false
                        // A setting changed while the shot was in flight is not in this result: stay armed.
                        self.needsZap = self.settingsRevision != revision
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
                        self.removeObsoleteSessionOutputs(keeping: self.referencedSessionURLs())
                        self.lifetimeCrops += 1
                        self.defaults.set(self.lifetimeCrops, forKey: "cropray.lifetime")
                        let kb = max(1, res.outputBytes / 1024)
                        self.statusBanner = self.needsZap
                            ? String(localized: "Parâmetros alterados · carrega ZAP")
                            : "\(res.targetWidth)×\(res.targetHeight) · \(kb) KB"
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
        statusBanner = String(localized: "Copiado para a área de transferência")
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
            statusBanner = String(localized: "Guardado: \(dest.lastPathComponent)")
        } catch {
            statusBanner = String(localized: "Erro ao guardar: \(error.localizedDescription)")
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
        let tmpPath = FileManager.default.temporaryDirectory.standardizedFileURL.path
        if let src = sourceURL, !src.standardizedFileURL.path.hasPrefix(tmpPath) {
            panel.directoryURL = src.deletingLastPathComponent()
        }
        panel.allowedContentTypes = [contentType]
        panel.nameFieldStringValue = suggestedName
        if panel.runModal() == .OK, let dst = panel.url {
            do {
                let data = try Data(contentsOf: res.outputURL)
                try data.write(to: dst, options: .atomic)
                savedURL = dst
                CRSoundEngine.shared.playClick(pitch: 1.12)
                statusBanner = String(localized: "Guardado: \(dst.lastPathComponent)")
            } catch {
                statusBanner = String(localized: "Erro ao guardar: \(error.localizedDescription)")
            }
        }
    }

    func clearChamber() {
        zapTask?.cancel()
        flashTask?.cancel()
        zapGeneration &+= 1
        isZapping = false
        isReframing = false
        needsZap = false
        peekingOriginal = false
        showChamberFlash = false
        clearHistory()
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
