import SwiftUI

@main
struct FortMoxApp: App {
    @State private var opened = Result { Shell(vault: try Files.openVault()) }

    var body: some Scene {
        WindowGroup {
            switch opened {
            case .success(let shell):
                RootView(shell: shell)
                #if targetEnvironment(simulator)
                    .task { SimulatorCheck.runIfAsked(shell) }
                #endif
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
