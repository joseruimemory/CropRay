import AppKit
import CropRayCore
import SwiftUI
import UniformTypeIdentifiers

struct CropRayView: View {
    @Bindable var vm: CropRayViewModel
    @State private var isDropTargeted = false
    @State private var peekingOriginal = false
    @State private var draftWidth = "1600"
    @State private var draftHeight = "1066"
    @State private var draftPreserveAspect = true
    @State private var isSyncingFields = false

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
            CRDebugGridOverlay()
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

    private var topDeck: some View {
        HStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(CRTheme.recess)
                    .frame(width: 10, height: 10)
                    .overlay(Circle().strokeBorder(CRTheme.hairlineStrong, lineWidth: 0.75))
                Circle()
                    .fill(
                        vm.isZapping ? CRTheme.rayVermilion :
                        (vm.currentResult != nil ? CRTheme.plasmaMint :
                         (vm.sourceURL != nil ? CRTheme.rayAmber : CRTheme.inkMuted.opacity(0.45)))
                    )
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
                let shown = peekingOriginal ? vm.originalPreview : (vm.croppedPreview ?? vm.originalPreview)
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

                    if let outURL = vm.currentResult?.outputURL, !peekingOriginal {
                        imgView.draggable(outURL)
                    } else {
                        imgView
                    }
                }

                VStack {
                    HStack {
                        if let res = vm.currentResult {
                            Text(peekingOriginal
                                 ? "ORIG · \(res.sourceWidth)×\(res.sourceHeight)"
                                 : "\(res.targetWidth)×\(res.targetHeight) · \(res.usedSaliency ? "SALIÊNCIA" : "CENTRO")")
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
                Text(vm.currentResult?.outputURL.lastPathComponent ?? vm.sourceURL?.lastPathComponent ?? "")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(CRTheme.inkSoft)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 4)

                Button {
                    peekingOriginal.toggle()
                } label: {
                    Text(peekingOriginal ? "CORTE" : "ORIG")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                }
                .buttonStyle(CRKeycapButtonStyle(isActive: peekingOriginal, isCompact: true))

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
                .help("Limpar câmara")
            }
            .padding(.horizontal, CRTheme.margin)
            .frame(height: 40)
            .background(CRTheme.chassis.opacity(0.65))
            .overlay(alignment: .top) { hairline }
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
                .help("Alternar formato de saída entre JPG 90% e PNG")
            }

            Spacer().frame(height: 16)

            // Row 2 (y = 362...406, 44 pt): 3 teclas de formato (92 pt × 3 + 12 pt × 2 = 300 pt)
            HStack(spacing: 12) {
                ForEach(CropPreset.allCases) { preset in
                    let isSelected = vm.selectedPreset == preset
                    let subLabel = (preset == .custom) ? vm.customTarget.displayLabel : preset.subtitle
                    Button {
                        if preset == .custom {
                            openCustomEditor()
                        } else {
                            vm.selectPreset(preset)
                        }
                    } label: {
                        VStack(spacing: 2) {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(isSelected ? CRTheme.rayVermilion : CRTheme.hairlineStrong)
                                    .frame(width: 5, height: 5)
                                Text(preset.title)
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .tracking(0.6)
                                    .foregroundColor(isSelected ? CRTheme.ink : CRTheme.inkSoft)
                                if preset == .custom {
                                    Image(systemName: "slider.horizontal.3")
                                        .font(.system(size: 8, weight: .semibold))
                                        .foregroundColor(isSelected ? CRTheme.rayVermilion : CRTheme.inkMuted)
                                }
                            }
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
                    .help(preset == .custom ? "Editar medida personalizada L×A e proporção (⌘K)" : "\(preset.title) · \(preset.subtitle)")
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
                Text(vm.statusBanner != nil ? "SAÍDA" : "RECORTES")
                    .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                    .tracking(0.9)
                    .foregroundColor(CRTheme.inkMuted)
                Text(vm.statusBanner ?? (vm.lifetimeCrops == 0 ? "Pronto" : "\(vm.lifetimeCrops) prontos"))
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundColor(CRTheme.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(width: CRTheme.twoColWidth, alignment: .leading)
            .onTapGesture {
                openCustomEditor()
            }
            .help("Clica para definir largura × altura personalizada (⌘K)")

            Button {
                peekingOriginal = false
                vm.zapCurrent()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: vm.isZapping ? "sparkles" : "bolt.fill")
                        .font(.system(size: 11, weight: .bold))
                    Text(vm.isZapping ? "A CORTAR…" : (vm.currentResult == nil ? "ZAP!" : "RECORTAR"))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(CRZapTriggerButtonStyle())
            .frame(width: CRTheme.twoColWidth)
            .disabled(!vm.canZap)
            .keyboardShortcut(.return, modifiers: .command)
            .help("Executar recorte exacto (⌘↩)")
        }
        .padding(.horizontal, CRTheme.margin)
        .frame(height: 60)
    }

    private func openCustomEditor() {
        isSyncingFields = true
        draftWidth = vm.customWidth.map(String.init) ?? ""
        draftHeight = vm.customHeight.map(String.init) ?? ""
        draftPreserveAspect = vm.customPreserveAspect
        isSyncingFields = false
        vm.showingCustomSheet = true
    }

    private var customDimensionsSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("MEDIDA CUSTOM")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .tracking(1.0)
                    .foregroundColor(CRTheme.ink)
                Spacer()
                if let src = vm.sourcePixelSize {
                    Text("Orig: \(src.width)×\(src.height)")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundColor(CRTheme.inkMuted)
                }
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("LARGURA (px)")
                        .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(CRTheme.inkMuted)
                    TextField("auto", text: $draftWidth)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .onChange(of: draftWidth) { _, newVal in
                            guard !isSyncingFields, draftPreserveAspect, let src = vm.sourcePixelSize, src.width > 0,
                                  let w = Int(newVal.trimmingCharacters(in: .whitespaces)), w > 0 else { return }
                            isSyncingFields = true
                            draftHeight = "\(max(1, Int((Double(w) * Double(src.height) / Double(src.width)).rounded())))"
                            isSyncingFields = false
                        }
                }

                VStack(spacing: 2) {
                    Spacer().frame(height: 14)
                    Button {
                        draftPreserveAspect.toggle()
                    } label: {
                        Image(systemName: draftPreserveAspect ? "lock.fill" : "lock.open")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(draftPreserveAspect ? CRTheme.rayVermilion : CRTheme.inkMuted)
                            .frame(width: 26, height: 24)
                    }
                    .buttonStyle(CRKeycapButtonStyle(isActive: false, isCompact: true))
                    .help(draftPreserveAspect ? "A manter proporção original" : "Recorte exacto L×A (livre)")
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("ALTURA (px)")
                        .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(CRTheme.inkMuted)
                    TextField("auto", text: $draftHeight)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .onChange(of: draftHeight) { _, newVal in
                            guard !isSyncingFields, draftPreserveAspect, let src = vm.sourcePixelSize, src.height > 0,
                                  let h = Int(newVal.trimmingCharacters(in: .whitespaces)), h > 0 else { return }
                            isSyncingFields = true
                            draftWidth = "\(max(1, Int((Double(h) * Double(src.width) / Double(src.height)).rounded())))"
                            isSyncingFields = false
                        }
                }
            }

            Toggle(isOn: $draftPreserveAspect) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Manter proporção")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(CRTheme.ink)
                    Text(draftPreserveAspect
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
                    let w = Int(draftWidth.trimmingCharacters(in: .whitespaces))
                    let h = Int(draftHeight.trimmingCharacters(in: .whitespaces))
                    vm.applyCustomDimensions(width: w, height: h, preserveAspect: draftPreserveAspect)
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
                    Task { @MainActor in vm.loadSourceURL(url, autoFire: true) }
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
