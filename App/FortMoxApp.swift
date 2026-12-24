import SwiftUI

@main
struct FortMoxApp: App {
    @State private var opened = Result { Shell(vault: try Files.openVault()) }

    var body: some Scene {
        WindowGroup {
            switch opened {
            case .success(let shell): MainView(shell: shell).task { SimulatorCheck.runIfAsked(shell) }
            case .failure(let why):
                ContentUnavailableView {
                    Label("Your cards can't be opened", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("Nothing has been deleted. \(why.localizedDescription)")
                } actions: {
                    Button("Try again") { opened = Result { Shell(vault: try Files.openVault()) } }
                }
            }
        }
    }
}

struct MainView: View {
    @Bindable var shell: Shell
    @Environment(\.scenePhase) private var phase

    var body: some View {
        WebScreen(shell: shell)
            .ignoresSafeArea()
            .preferredColorScheme(.dark)
            .fullScreenCover(isPresented: $shell.showsScanner, onDismiss: shell.scannerDidClose) { ScanView(model: shell.scanner) }
            .fileExporter(isPresented: Binding { shell.backupToSave != nil } set: { if !$0 { shell.backupToSave = nil } }, document: shell.backupToSave,
                          contentType: .data, defaultFilename: shell.backupToSave?.url.lastPathComponent) { result in
                shell.fileWindowClosed(try? result.get())
            } onCancellation: { shell.fileWindowClosed(nil) }
            .background {
                Color.clear.fileImporter(isPresented: $shell.showsBackupPicker, allowedContentTypes: [.item]) { result in
                    shell.fileWindowClosed(try? result.get())
                } onCancellation: { shell.fileWindowClosed(nil) }
            }
            .onChange(of: phase, initial: true) { if phase == .active { shell.opened() } }
    }
}
