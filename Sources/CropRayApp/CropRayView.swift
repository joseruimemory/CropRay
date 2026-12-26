import AppKit
import CropRayCore
import SwiftUI
import UniformTypeIdentifiers

struct CropRayView: View {
    @Bindable var vm: CropRayViewModel
    @State private var isDropTargeted = false
    @State private var liveDragFocus: CGPoint? = nil

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                topDeck
                    .overlay(alignment: .bottom) { hairline }
                chamberView
                    .overlay(alignment: .bottom) { hairline }
                controlDeck
                    .overlay(alignment: .bottom) { hairline }
                triggerDeck
            }
            .background(CRTheme.chassisGradient)

            CRMatteGrainOverlay()
            #if DEBUG
            CRDebugGridOverlay()
            #endif
        }
        .frame(width: CRTheme.windowWidth, height: CRTheme.windowHeight)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers)
        }
        .sheet(isPresented: $vm.showingCustomSheet) {
            customDimensionsSheet
        }
    }

    private var hairline: some View {
        Rectangle().fill(CRTheme.hairline).frame(height: 1)
    }

    // MARK: - Top Instrument Strip (40 pt)

    private var ledColor: Color {
        if vm.isZapping { return CRTheme.rayVermilion }
        if vm.currentResult != nil && !vm.needsZap { return CRTheme.plasmaMint }
        if vm.sourceURL != nil { return CRTheme.rayAmber }
        return CRTheme.inkMuted.opacity(0.45)
    }

    private var topDeck: some View {
        HStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(CRTheme.recess)
                    .frame(width: 10, height: 10)
                    .overlay(Circle().strokeBorder(CRTheme.hairlineStrong, lineWidth: 0.75))
                Circle()
                    .fill(ledColor)
                    .frame(width: 5.5, height: 5.5)
            }

            Text("CROP RAY")
                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                .tracking(1.0)
                .foregroundColor(CRTheme.ink)
                .lineLimit(1)

            Spacer(minLength: 4)

            Button {
                DesktopCropGun.shared.toggle()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "scope")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text("PISTOLA")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                }
                .frame(width: 58)
            }
            .buttonStyle(CRKeycapButtonStyle(isActive: DesktopCropGun.shared.aiming, isCompact: true))
            .help("Disparar directamente sobre imagens no Desktop e Finder (⌥⌘C)")

            Button {
                vm.isMuted.toggle()
                if !vm.isMuted { CRSoundEngine.shared.playClick(pitch: 1.0) }
            } label: {
                Image(systemName: vm.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 10))
                    .frame(width: 14)
            }
            .buttonStyle(CRKeycapButtonStyle(isCompact: true))
            .help(vm.isMuted ? "Ligar som do raio" : "Silenciar som do raio")
        }
        .padding(.horizontal, CRTheme.margin)
        .frame(height: 40)
    }

    // MARK: - Chamber (260 pt)

    private var chamberView: some View {
        ZStack {
            CRTheme.chamberGradient

            if vm.sourceURL == nil && vm.croppedPreview == nil {
                emptyChamber
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                artworkStage
            }

            if isDropTargeted {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(CRTheme.rayAmber, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .padding(10)
                    .allowsHitTesting(false)
            }

            if vm.showChamberFlash {
                CRChamberFlash()
                    .id(vm.flashID)
                    .allowsHitTesting(false)
            }
        }
        .frame(height: 260)
    }

    private var emptyChamber: some View {
        let target = vm.activeTarget
        let ratio: CGFloat = {
            if let w = target.width, let h = target.height, h > 0 {
                return max(0.55, min(2.3, CGFloat(w) / CGFloat(h)))
            }
            return 1.4
        }()
        let frameW: CGFloat = ratio >= 1 ? 74 : 74 * ratio
        let frameH: CGFloat = ratio >= 1 ? 74 / ratio : 74

        return VStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(isDropTargeted ? CRTheme.rayAmber : CRTheme.hairlineStrong, lineWidth: 1)
                    .frame(width: 82, height: 82)
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .strokeBorder(isDropTargeted ? CRTheme.rayVermilion : CRTheme.inkMuted.opacity(0.65), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                    .frame(width: frameW, height: frameH)
                Circle()
                    .fill(isDropTargeted ? CRTheme.rayVermilion : CRTheme.inkMuted.opacity(0.55))
                    .frame(width: 6, height: 6)
            }
            .frame(width: 84, height: 84)
            .scaleEffect(isDropTargeted ? 1.06 : 1.0)
            .animation(.spring(response: 0.25, dampingFraction: 0.65), value: isDropTargeted)

            Text(vm.specLine)
                .font(.system(size: 10, design: .monospaced))
                .foregroundColor(CRTheme.inkMuted)
                .frame(height: 14)

            HStack(spacing: 8) {
                Button {
                    DesktopCropGun.shared.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "scope").font(.system(size: 9.5, weight: .semibold))
                        Text("Pistola (⌥⌘C)")
                    }
                }
                .buttonStyle(CRKeycapButtonStyle(isActive: DesktopCropGun.shared.aiming, isCompact: true))

                Button("Escolher…") { vm.openFilePicker() }
                    .buttonStyle(CRKeycapButtonStyle(isCompact: true))

                Button("Colar (⌘V)") { vm.pasteFromClipboard() }
                    .buttonStyle(CRKeycapButtonStyle(isCompact: true))
            }
        }
        .padding(.horizontal, CRTheme.margin)
    }

    private var artworkStage: some View {
        VStack(spacing: 0) {
            ZStack {
                if !vm.peekingOriginal,
                   vm.canPanCrop,
                   let orig = vm.originalPreview,
                   let src = vm.sourcePixelSize,
                   let dst = vm.resolvedTargetSize {
                    reframeableCropCanvas(original: orig, sourceSize: src, targetSize: dst)
                        .padding(14)
                } else {
                    let shown = vm.peekingOriginal ? vm.originalPreview : (vm.croppedPreview ?? vm.originalPreview)
                    if let img = shown {
                        let imgView = Image(nsImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(CRTheme.hairlineStrong, lineWidth: 0.75)
                            )
                            .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
                            .padding(14)

                        if let outURL = vm.currentResult?.outputURL, !vm.peekingOriginal {
                            imgView.draggable(outURL)
                        } else {
                            imgView
                        }
                    }
                }

                VStack {
                    HStack {
                        if vm.currentResult == nil || vm.peekingOriginal {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(CRTheme.rayAmber)
                                    .frame(width: 6, height: 6)
                                if let src = vm.sourcePixelSize {
                                    Text("ORIGINAL · \(String(src.width))×\(String(src.height))")
                                        .font(.system(size: 9.2, weight: .bold, design: .monospaced))
                                        .foregroundColor(.white)
                                } else {
                                    Text("ORIGINAL")
                                        .font(.system(size: 9.2, weight: .bold, design: .monospaced))
                                        .foregroundColor(.white)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.black.opacity(0.68)))
                        } else if let res = vm.currentResult {
                            let modeTag: String = {
                                if liveDragFocus != nil || res.usedManualFocus { return String(localized: "MANUAL") }
                                return res.usedSaliency ? String(localized: "SALIÊNCIA") : String(localized: "CENTRO")
                            }()
                            Text("\(String(res.targetWidth))×\(String(res.targetHeight)) · \(modeTag)")
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(Color.black.opacity(0.68)))
                        }
                        Spacer()
                    }
                    Spacer()
                }
                .padding(22)
                .allowsHitTesting(false)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 6) {
                let fileLabel = Text(vm.currentResult?.outputURL.lastPathComponent ?? vm.sourceURL?.lastPathComponent ?? "")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(CRTheme.inkSoft)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if let outURL = vm.currentResult?.outputURL {
                    fileLabel
                        .draggable(outURL)
                        .help("Arrasta o nome para exportar o ficheiro para o Finder ou outra app")
                } else {
                    fileLabel
                }

                Spacer(minLength: 4)

                Button {
                    vm.togglePeekOriginal()
                } label: {
                    Text(vm.peekingOriginal ? "CORTE" : "ORIG")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                }
                .buttonStyle(CRKeycapButtonStyle(isActive: vm.peekingOriginal, isCompact: true))
                .disabled(vm.currentResult == nil)
                .help("Comparar com o original (Espaço)")

                Button {
                    vm.copyCurrentToClipboard()
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(CRKeycapButtonStyle(isCompact: true))
                .disabled(vm.currentResult == nil)
                .help("Copiar imagem recortada (⌘C)")

                Button {
                    vm.saveCurrent()
                } label: {
                    Image(systemName: vm.savedURL != nil ? "checkmark.circle.fill" : "square.and.arrow.down")
                        .foregroundColor(vm.savedURL != nil ? CRTheme.plasmaMint : nil)
                }
                .buttonStyle(CRKeycapButtonStyle(isCompact: true))
                .disabled(vm.currentResult == nil)
                .help(vm.savedURL != nil ? "Guardado · clica para mostrar no Finder" : "Guardar ao lado da original (⌘S) · ⌥-clique Guardar como…")

                Button {
                    vm.clearChamber()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(CRKeycapButtonStyle(isCompact: true))
                .help("Limpar câmara (⌘⌫)")
            }
            .padding(.horizontal, CRTheme.margin)
            .frame(height: 40)
            .background(CRTheme.chassis.opacity(0.65))
            .overlay(alignment: .top) { hairline }
        }
    }

    /// Moldura interactiva ao píxel: arrastar a fotografia desliza-a ao vivo dentro da proporção alvo;
    /// duplo clique repõe o foco automático (Saliência/Centro).
    private func reframeableCropCanvas(
        original: NSImage,
        sourceSize: (width: Int, height: Int),
        targetSize: (width: Int, height: Int)
    ) -> some View {
        GeometryReader { geo in
            let availW = max(1, geo.size.width)
            let availH = max(1, geo.size.height)
            let targetAspect = CGFloat(targetSize.width) / CGFloat(max(1, targetSize.height))
            let frameW = min(availW, availH * targetAspect)
            let frameH = frameW / targetAspect

            let displayFocus = liveDragFocus ?? vm.activeFocusCenter
            let cropRect = CropEngine.computeCropRect(
                sourceWidth: sourceSize.width,
                sourceHeight: sourceSize.height,
                targetWidth: targetSize.width,
                targetHeight: targetSize.height,
                focusCenter: displayFocus
            )
            let scale = frameW / max(1, cropRect.width)
            let imgW = CGFloat(sourceSize.width) * scale
            let imgH = CGFloat(sourceSize.height) * scale

            ZStack(alignment: .topLeading) {
                Image(nsImage: original)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: imgW, height: imgH)
                    .offset(x: -cropRect.minX * scale, y: -cropRect.minY * scale)

                if liveDragFocus != nil {
                    Path { p in
                        for i in 1...2 {
                            let x = frameW * CGFloat(i) / 3.0
                            p.move(to: CGPoint(x: x, y: 0))
                            p.addLine(to: CGPoint(x: x, y: frameH))
                            let y = frameH * CGFloat(i) / 3.0
                            p.move(to: CGPoint(x: 0, y: y))
                            p.addLine(to: CGPoint(x: frameW, y: y))
                        }
                    }
                    .stroke(Color.white.opacity(0.55), lineWidth: 0.7)
                    .allowsHitTesting(false)
                }
                CropPanGestureSurface(
                    onDragChanged: { translation in
                        let baseRect = CropEngine.computeCropRect(
                            sourceWidth: sourceSize.width,
                            sourceHeight: sourceSize.height,
                            targetWidth: targetSize.width,
                            targetHeight: targetSize.height,
                            focusCenter: vm.activeFocusCenter
                        )
                        let sw = CGFloat(sourceSize.width)
                        let sh = CGFloat(sourceSize.height)
                        let maxX = max(0, sw - baseRect.width)
                        let maxY = max(0, sh - baseRect.height)
                        let newX = min(maxX, max(0, baseRect.minX - translation.width / max(0.0001, scale)))
                        let newY = min(maxY, max(0, baseRect.minY - translation.height / max(0.0001, scale)))
                        liveDragFocus = CGPoint(
                            x: (newX + baseRect.width * 0.5) / max(1, sw),
                            y: (newY + baseRect.height * 0.5) / max(1, sh)
                        )
                    },
                    onDragEnded: {
                        if let finalFocus = liveDragFocus {
                            liveDragFocus = nil
                            vm.reframeCurrent(to: finalFocus)
                        }
                    },
                    onDoubleClick: {
                        liveDragFocus = nil
                        vm.resetManualFraming()
                    }
                )
                .frame(width: frameW, height: frameH)
            }
            .frame(width: frameW, height: frameH, alignment: .topLeading)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(liveDragFocus != nil ? CRTheme.rayVermilion : CRTheme.hairlineStrong, lineWidth: liveDragFocus != nil ? 1.25 : 0.75)
                    .allowsHitTesting(false)
            )
            .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
            .help("Arrasta a fotografia para reenquadrar · Duplo clique repõe o foco automático")
        }
    }

    // MARK: - Control Bay (120 pt = 6×20 · alinhamento ao píxel do Arsenal)

    private var controlDeck: some View {
        VStack(spacing: 0) {
            Spacer().frame(height: 14)

            // Row 1 (y = 314...346, 32 pt): C1–C2 (140 pt) + gutter (20 pt) + C3–C4 (140 pt)
            HStack(spacing: CRTheme.gutter) {
                Button {
                    vm.toggleFocus()
                } label: {
                    HStack(spacing: 5) {
                        Text("FOCO")
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundColor(.white)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(vm.selectedFocus == .smart ? CRTheme.rayVermilion : CRTheme.inkMuted)
                            )
                        Text(vm.selectedFocus.label)
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .tracking(0.5)
                            .foregroundColor(CRTheme.ink)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .frame(width: CRTheme.twoColWidth, height: 32)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(CRTheme.card))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(CRTheme.hairlineStrong, lineWidth: 0.9))
                }
                .buttonStyle(.plain)
                .help("Alternar recorte inteligente por saliência ou centrado")

                Button {
                    vm.toggleFormat()
                } label: {
                    HStack(spacing: 5) {
                        Text("SAÍDA")
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundColor(CRTheme.inkMuted)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(CRTheme.recess))
                        Text(vm.selectedFormat.label)
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .tracking(0.5)
                            .foregroundColor(CRTheme.ink)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .frame(width: CRTheme.twoColWidth, height: 32)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(CRTheme.card))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(CRTheme.hairlineStrong, lineWidth: 0.9))
                }
                .buttonStyle(.plain)
                .help(String(localized: "Alternar formato de saída entre JPG \(90)% e PNG")) // 90 as an argument: the % stays literal
            }

            Spacer().frame(height: 16)

            // Row 2 (y = 362...406, 44 pt): 3 teclas de formato (92 pt × 3 + 12 pt × 2 = 300 pt)
            HStack(spacing: 12) {
                ForEach(CropPreset.allCases) { preset in
                    let isSelected = vm.selectedPreset == preset
                    let subLabel = (preset == .custom) ? vm.customTarget.displayLabel : preset.subtitle
                    Button {
                        if preset == .custom {
                            vm.openCustomEditor()
                        } else {
                            vm.selectPreset(preset)
                        }
                    } label: {
                        VStack(spacing: 2) {
                            HStack(spacing: 3) {
                                Circle()
                                    .fill(isSelected ? CRTheme.rayVermilion : CRTheme.hairlineStrong)
                                    .frame(width: 5, height: 5)
                                Text(preset.title)
                                    .font(.system(size: preset == .custom ? 8.6 : 10, weight: .bold, design: .monospaced))
                                    .tracking(preset == .custom ? 0.2 : 0.6)
                                    .foregroundColor(isSelected ? CRTheme.ink : CRTheme.inkSoft)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                                if preset == .custom {
                                    Image(systemName: "slider.horizontal.3")
                                        .font(.system(size: 7.5, weight: .semibold))
                                        .foregroundColor(isSelected ? CRTheme.rayVermilion : CRTheme.inkMuted)
                                }
                            }
                            .padding(.horizontal, 4)
                            Text(subLabel)
                                .font(.system(size: 8.5, design: .monospaced))
                                .foregroundColor(CRTheme.inkMuted)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(isSelected ? CRTheme.card : CRTheme.recess.opacity(0.85))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(isSelected ? CRTheme.ink : CRTheme.hairlineStrong, lineWidth: isSelected ? 1.25 : 0.75)
                        )
                    }
                    .buttonStyle(.plain)
                    .help(preset == .custom ? "Editar medida personalizada L×A e proporção (⌘K)" : "\(preset.displayName) · \(preset.subtitle)")
                }
            }

            Spacer().frame(height: 14)
        }
        .padding(.horizontal, CRTheme.margin)
        .frame(height: 120)
    }

    // MARK: - Trigger Deck (60 pt = 3×20)

    private var triggerDeck: some View {
        HStack(spacing: CRTheme.gutter) {
            VStack(alignment: .leading, spacing: 2) {
                Text(vm.needsZap ? "ALTERADO" : (vm.statusBanner != nil ? "SAÍDA" : "RECORTES"))
                    .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                    .tracking(0.9)
                    .foregroundColor(vm.needsZap ? CRTheme.rayAmber : CRTheme.inkMuted)
                Text(vm.statusBanner ?? (vm.lifetimeCrops == 0 ? String(localized: "Pronto") : String(localized: "\(vm.lifetimeCrops) prontos")))
                    .font(.system(size: vm.needsZap ? 9.5 : 10.5, weight: .medium, design: .monospaced))
                    .foregroundColor(vm.needsZap ? CRTheme.rayAmber : CRTheme.ink)
                    .lineLimit(vm.needsZap ? 2 : 1)
                    .truncationMode(.tail)
            }
            .frame(width: CRTheme.twoColWidth, alignment: .leading)
            .onTapGesture {
                vm.openCustomEditor()
            }
            .help("Clica para definir largura × altura personalizada (⌘K)")

            Button {
                vm.pullTrigger()
            } label: {
                HStack(spacing: 5) {
                    if vm.isChamberSpent {
                        // DESCARREGADA (EMPTY 0/1), as on Raybox's trigger.
                        Text(verbatim: "0/1")
                            .font(.system(size: 10, weight: .black, design: .monospaced))
                        Text("DESCARREGADA")
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    } else {
                        Image(systemName: vm.isZapping ? "sparkles" : "bolt.fill")
                            .font(.system(size: 11, weight: .bold))
                        Text(vm.isZapping ? "A CORTAR…" : "ZAP!")
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(CRZapTriggerButtonStyle(isSpent: vm.isChamberSpent))
            .frame(width: CRTheme.twoColWidth)
            .disabled(!vm.canZap)
            .keyboardShortcut(.return, modifiers: .command)
            .help(vm.isChamberSpent ? "Descarregada: afina um parâmetro ou carrega outra imagem para voltar a disparar (⌘↩)" : "Executar recorte exacto (⌘↩)")
        }
        .padding(.horizontal, CRTheme.margin)
        .frame(height: 60)
    }

    private var customDimensionsSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("MEDIDA PERSONALIZADA")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .tracking(1.0)
                    .foregroundColor(CRTheme.ink)
                Spacer()
                if let src = vm.sourcePixelSize {
                    Text("Orig: \(String(src.width))×\(String(src.height))")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundColor(CRTheme.inkMuted)
                }
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("LARGURA (px)")
                        .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(CRTheme.inkMuted)
                    TextField("auto", text: $vm.draftWidth)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .onChange(of: vm.draftWidth) { _, newVal in
                            guard !vm.isSyncingFields, vm.draftPreserveAspect, let src = vm.sourcePixelSize, src.width > 0,
                                  let w = Int(newVal.trimmingCharacters(in: .whitespaces)), w > 0 else { return }
                            vm.isSyncingFields = true
                            vm.draftHeight = "\(max(1, Int((Double(w) * Double(src.height) / Double(src.width)).rounded())))"
                            vm.isSyncingFields = false
                        }
                }

                VStack(spacing: 2) {
                    Spacer().frame(height: 14)
                    Button {
                        vm.draftPreserveAspect.toggle()
                    } label: {
                        Image(systemName: vm.draftPreserveAspect ? "lock.fill" : "lock.open")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(vm.draftPreserveAspect ? CRTheme.rayVermilion : CRTheme.inkMuted)
                            .frame(width: 26, height: 24)
                    }
                    .buttonStyle(CRKeycapButtonStyle(isActive: false, isCompact: true))
                    .help(vm.draftPreserveAspect ? "A manter proporção original" : "Recorte exacto L×A (livre)")
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("ALTURA (px)")
                        .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(CRTheme.inkMuted)
                    TextField("auto", text: $vm.draftHeight)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .onChange(of: vm.draftHeight) { _, newVal in
                            guard !vm.isSyncingFields, vm.draftPreserveAspect, let src = vm.sourcePixelSize, src.height > 0,
                                  let h = Int(newVal.trimmingCharacters(in: .whitespaces)), h > 0 else { return }
                            vm.isSyncingFields = true
                            vm.draftWidth = "\(max(1, Int((Double(h) * Double(src.width) / Double(src.height)).rounded())))"
                            vm.isSyncingFields = false
                        }
                }
            }

            Toggle(isOn: $vm.draftPreserveAspect) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Manter proporção")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(CRTheme.ink)
                    Text(vm.draftPreserveAspect
                         ? "Escala proporcionalmente sem cortar (podes deixar um campo vazio)."
                         : "Recorte exacto L×A (cover-fill sem distorção).")
                        .font(.system(size: 9.5))
                        .foregroundColor(CRTheme.inkMuted)
                }
            }
            .toggleStyle(.checkbox)

            HStack {
                Spacer()
                Button("Cancelar") { vm.showingCustomSheet = false }
                    .buttonStyle(CRKeycapButtonStyle(isCompact: true))
                Button("Aplicar") {
                    let w = Int(vm.draftWidth.trimmingCharacters(in: .whitespaces))
                    let h = Int(vm.draftHeight.trimmingCharacters(in: .whitespaces))
                    vm.applyCustomDimensions(width: w, height: h, preserveAspect: vm.draftPreserveAspect)
                }
                .buttonStyle(CRKeycapButtonStyle(isActive: true, isCompact: true))
            }
        }
        .padding(20)
        .frame(width: 310)
        .background(CRTheme.chassis)
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                var url: URL?
                if let data = item as? Data { url = URL(dataRepresentation: data, relativeTo: nil) }
                else if let u = item as? URL { url = u }
                if let url {
                    Task { @MainActor in vm.loadSourceURL(url, autoFire: false) }
                }
            }
            return true
        }
        return false
    }
}

private struct CRChamberFlash: View {
    @State private var opacity: Double = 0.36
    var body: some View {
        Rectangle()
            .fill(CRTheme.rayVermilion.opacity(0.32))
            .opacity(opacity)
            .onAppear { withAnimation(.easeOut(duration: 0.22)) { opacity = 0 } }
    }
}

/// Superfície AppKit nativa com `mouseDownCanMoveWindow = false` para arrastar a imagem dentro do recorte
/// sem que `window.isMovableByWindowBackground = true` arraste a janela inteira.
private struct CropPanGestureSurface: NSViewRepresentable {
    var onDragChanged: (CGSize) -> Void
    var onDragEnded: () -> Void
    var onDoubleClick: () -> Void

    func makeNSView(context: Context) -> PanSurfaceNSView {
        let view = PanSurfaceNSView()
        view.onDragChanged = onDragChanged
        view.onDragEnded = onDragEnded
        view.onDoubleClick = onDoubleClick
        return view
    }

    func updateNSView(_ nsView: PanSurfaceNSView, context: Context) {
        nsView.onDragChanged = onDragChanged
        nsView.onDragEnded = onDragEnded
        nsView.onDoubleClick = onDoubleClick
    }

    final class PanSurfaceNSView: NSView {
        var onDragChanged: ((CGSize) -> Void)?
        var onDragEnded: (() -> Void)?
        var onDoubleClick: (() -> Void)?

        private var dragStartWindowPoint: NSPoint?
        private var isDragging = false

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            super.resetCursorRects()
            addCursorRect(bounds, cursor: isDragging ? .closedHand : .openHand)
        }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                dragStartWindowPoint = nil
                isDragging = false
                onDoubleClick?()
                return
            }
            dragStartWindowPoint = event.locationInWindow
            isDragging = true
            NSCursor.closedHand.set()
            window?.invalidateCursorRects(for: self)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start = dragStartWindowPoint else { return }
            let cur = event.locationInWindow
            // AppKit window Y cresce para cima; em coordenadas de imagem/SwiftUI Y cresce para baixo.
            let translation = CGSize(width: cur.x - start.x, height: start.y - cur.y)
            onDragChanged?(translation)
        }

        override func mouseUp(with event: NSEvent) {
            guard dragStartWindowPoint != nil else { return }
            dragStartWindowPoint = nil
            isDragging = false
            NSCursor.openHand.set()
            window?.invalidateCursorRects(for: self)
            onDragEnded?()
        }
    }
}
