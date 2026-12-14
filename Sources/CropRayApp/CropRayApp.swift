import AppKit
import CropRayCore
import SwiftUI

@main
struct CropRayApp: App {
    @NSApplicationDelegateAdaptor(CropRayDelegate.self) private var delegate
    @State private var vm = CropRayViewModel()

    var body: some Scene {
        Window("Crop Ray", id: "main") {
            CropRayView(vm: vm)
                .onAppear {
                    DesktopCropGun.shared.viewModel = vm
                    DesktopCropGun.shared.registerHotKey()
                    CRDockIcon.showOpen()
                    if let window = NSApp.windows.first(where: { $0.canBecomeMain }) {
                        window.titlebarAppearsTransparent = true
                        window.titleVisibility = .hidden
                        window.styleMask.insert(.fullSizeContentView)
                        window.backgroundColor = CRTheme.nsChassis
                        window.isMovableByWindowBackground = true
                    }
                }
        }
        .windowResizability(.contentSize)
        .defaultSize(width: CRTheme.windowWidth, height: CRTheme.windowHeight)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Escolher Imagem…") { vm.openFilePicker() }
                    .keyboardShortcut("o", modifiers: .command)
                Button("Medida Personalizada (L×A)…") { vm.showingCustomSheet = true }
                    .keyboardShortcut("k", modifiers: .command)
                Divider()
                Button(vm.savedURL != nil ? "Mostrar no Finder" : "Guardar ao Lado da Original") { vm.saveCurrent() }
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(vm.currentResult == nil)
                Button("Guardar Como…") { vm.saveCurrentAs() }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(vm.currentResult == nil)
            }
            CommandGroup(replacing: .pasteboard) {
                Button("Colar Imagem") { vm.pasteFromClipboard() }
                    .keyboardShortcut("v", modifiers: .command)
                Button("Copiar Recorte") { vm.copyCurrentToClipboard() }
                    .keyboardShortcut("c", modifiers: .command)
                    .disabled(vm.currentResult == nil)
            }
            CommandMenu("Pistola") {
                Button(DesktopCropGun.shared.aiming ? "Pousar Pistola" : "Pegar na Pistola") {
                    DesktopCropGun.shared.toggle()
                }
                .keyboardShortcut("c", modifiers: [.option, .command])
                Divider()
                ForEach(CropPreset.allCases) { preset in
                    Button("\(preset.title) (\(preset.subtitle))") {
                        vm.selectPreset(preset)
                    }
                }
            }
            CommandMenu("Dev") {
                Button(CRGridDebug.shared.isVisible ? "Esconder Grelha" : "Mostrar Grelha") {
                    CRGridDebug.shared.isVisible.toggle()
                }
                .keyboardShortcut("g", modifiers: [.option, .command])
            }
        }
    }
}

final class CropRayDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
