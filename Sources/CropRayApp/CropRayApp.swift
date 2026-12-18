import AppKit
import Carbon.HIToolbox
import CropRayCore
import SwiftUI

@main
struct CropRayApp: App {
    @NSApplicationDelegateAdaptor(CropRayDelegate.self) private var delegate
    @State private var vm = CropRayViewModel()
    @State private var spaceMonitor: Any?

    var body: some Scene {
        Window("Crop Ray", id: "main") {
            CropRayView(vm: vm)
                .onAppear {
                    DesktopCropGun.shared.viewModel = vm
                    DesktopCropGun.shared.registerHotKey()
                    CRDockIcon.showOpen()
                    delegate.onOpenURLs = { urls in
                        if let first = urls.first {
                            vm.loadSourceURL(first, autoFire: false)
                        }
                    }
                    if let window = NSApp.windows.first(where: { $0.canBecomeMain }) {
                        window.titlebarAppearsTransparent = true
                        window.titleVisibility = .hidden
                        window.styleMask.remove(.fullSizeContentView)
                        window.backgroundColor = CRTheme.nsChassis
                        window.isMovableByWindowBackground = true
                    }
                    if spaceMonitor == nil {
                        spaceMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak vm] event in
                            guard let vm,
                                  Int(event.keyCode) == kVK_Space,
                                  event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
                                  !DesktopCropGun.shared.aiming,
                                  !vm.showingCustomSheet,
                                  !(NSApp.keyWindow?.firstResponder is NSTextView),
                                  vm.currentResult != nil else {
                                return event
                            }
                            vm.togglePeekOriginal()
                            return nil
                        }
                    }
                }
        }
        .windowResizability(.contentSize)
        .defaultSize(width: CRTheme.windowWidth, height: CRTheme.windowHeight)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Escolher Imagem…") { vm.openFilePicker() }
                    .keyboardShortcut("o", modifiers: .command)
                Button("Medida Personalizada (L×A)…") { vm.openCustomEditor() }
                    .keyboardShortcut("k", modifiers: .command)
                Divider()
                Button(vm.savedURL != nil ? "Mostrar no Finder" : "Guardar ao Lado da Original") { vm.saveCurrent() }
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(vm.currentResult == nil)
                Button("Guardar Como…") { vm.saveCurrentAs() }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(vm.currentResult == nil)
                Divider()
                Button("Limpar Câmara") { vm.clearChamber() }
                    .keyboardShortcut(.delete, modifiers: .command)
                    .disabled(vm.sourceURL == nil)
            }
            CommandGroup(replacing: .undoRedo) {
                Button(NSLocalizedString("Desfazer", comment: "Undo")) {
                    if let tv = NSApp.keyWindow?.firstResponder as? NSTextView, tv.isEditable {
                        NSApp.sendAction(Selector(("undo:")), to: nil, from: nil)
                    } else if !vm.showingCustomSheet && NSApp.keyWindow?.attachedSheet == nil && NSApp.keyWindow?.sheetParent == nil && !(NSApp.keyWindow is NSPanel) {
                        if vm.canUndo { vm.undo() }
                    }
                }
                .keyboardShortcut("z", modifiers: .command)

                Button(NSLocalizedString("Refazer", comment: "Redo")) {
                    if let tv = NSApp.keyWindow?.firstResponder as? NSTextView, tv.isEditable {
                        NSApp.sendAction(Selector(("redo:")), to: nil, from: nil)
                    } else if !vm.showingCustomSheet && NSApp.keyWindow?.attachedSheet == nil && NSApp.keyWindow?.sheetParent == nil && !(NSApp.keyWindow is NSPanel) {
                        if vm.canRedo { vm.redo() }
                    }
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .pasteboard) {
                Button("Cortar") {
                    NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil)
                }
                .keyboardShortcut("x", modifiers: .command)

                Button("Copiar Recorte") {
                    if let tv = NSApp.keyWindow?.firstResponder as? NSTextView {
                        tv.copy(nil)
                    } else if vm.currentResult != nil {
                        vm.copyCurrentToClipboard()
                    }
                }
                .keyboardShortcut("c", modifiers: .command)
                .disabled(vm.currentResult == nil && !vm.showingCustomSheet)

                Button("Colar Imagem") {
                    if let tv = NSApp.keyWindow?.firstResponder as? NSTextView {
                        tv.paste(nil)
                    } else {
                        vm.pasteFromClipboard()
                    }
                }
                .keyboardShortcut("v", modifiers: .command)

                Button("Seleccionar Tudo") {
                    NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
                }
                .keyboardShortcut("a", modifiers: .command)
            }
            CommandMenu("Pistola") {
                Button(DesktopCropGun.shared.aiming ? "Pousar Pistola" : "Pegar na Pistola") {
                    DesktopCropGun.shared.toggle()
                }
                .keyboardShortcut("c", modifiers: [.option, .command])
                Divider()
                ForEach(CropPreset.allCases) { preset in
                    Button("\(preset.displayName) (\(preset == .custom ? vm.customTarget.displayLabel : preset.subtitle))") {
                        if preset == .custom {
                            vm.openCustomEditor()
                        } else {
                            vm.selectPreset(preset)
                        }
                    }
                }
            }
            #if DEBUG
            CommandMenu("Dev") {
                Button(CRGridDebug.shared.isVisible ? "Esconder Grelha" : "Mostrar Grelha") {
                    CRGridDebug.shared.isVisible.toggle()
                }
                .keyboardShortcut("g", modifiers: [.option, .command])
            }
            #endif
        }
    }
}

final class CropRayDelegate: NSObject, NSApplicationDelegate {
    private var pendingURLs: [URL] = []
    var onOpenURLs: (([URL]) -> Void)? {
        didSet {
            guard let handler = onOpenURLs, !pendingURLs.isEmpty else { return }
            let queued = pendingURLs
            pendingURLs = []
            handler(queued)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if let handler = onOpenURLs {
            handler(urls)
        } else {
            pendingURLs.append(contentsOf: urls)
        }
    }
}
