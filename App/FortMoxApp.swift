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
    let shell: Shell
    @Environment(\.scenePhase) private var phase

    var body: some View {
        WebScreen(shell: shell)
            .ignoresSafeArea()
            .preferredColorScheme(.dark)
            .fullScreenCover(isPresented: Binding { if case .scanner = shell.window { true } else { false } } set: { if !$0 { shell.closeScanner() } }) { ScanView(model: shell.scanner) }
            // these two say through their results that they closed
            .fileMover(isPresented: Binding { backupToSave != nil } set: { _ in }, file: backupToSave) { result in
                shell.fileWindowClosed(try? result.get())
            } onCancellation: { shell.fileWindowClosed(nil) }
            .background {
                Color.clear.fileImporter(isPresented: Binding { if case .choosing = shell.window { true } else { false } } set: { _ in }, allowedContentTypes: [.item], allowsMultipleSelection: false) { result in
                    shell.fileWindowClosed(try? result.get().first)
                } onCancellation: { shell.fileWindowClosed(nil) }
            }
            .onChange(of: phase, initial: true) { if phase == .active { shell.opened() } }
    }

    private var backupToSave: URL? { if case .saving(let file, _) = shell.window { file.url } else { nil } }
}
