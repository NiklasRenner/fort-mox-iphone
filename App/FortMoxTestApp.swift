import SwiftUI

@main
struct FortMoxTestApp: App {
    init() { SimulatorCheck.runIfAsked() }

    var body: some Scene {
        WindowGroup { StartView() }
    }
}

struct StartView: View {
    @State private var model = ScanModel()

    var body: some View {
        NavigationStack {
            List {
                Section("Scanner") {
                    switch model.stage {
                    case .needsCards:
                        Text("The scanner needs Scryfall's card list first. It's about 56 MB, so use Wi-Fi.")
                        Button("Download card list") { Task { await model.downloadCards() } }
                    case .downloading(let part):
                        ProgressView(value: part) { Text(part < 1 ? "Downloading…" : "Reading the cards…") }
                    case .preparing:
                        ProgressView("Getting ready…")
                    case .ready:
                        NavigationLink("Start scanning") { ScanView(model: model) }.font(.headline)
                        Button("Download the newest card list") { Task { await model.downloadCards() } }
                    case .failed(let why):
                        Label(why, systemImage: "exclamationmark.triangle")
                        Button("Download card list") { Task { await model.downloadCards() } }
                        if CardListStore.exists { Button("Try again") { Task { await model.prepare() } } }
                    }
                    if !model.setUpReport.isEmpty { Text(model.setUpReport).font(.footnote).foregroundStyle(.secondary) }
                }
                Section("How the test works") {
                    Text("Lay a card in the frame and hold still. It scans by itself, then says Next card.")
                    Text("Only tap something when it's wrong, or when it asks for the version. Everything you leave alone counts as right.")
                    Text("When you're done, open the scans and press Share result. Photos stay on this phone.")
                }
            }
            .navigationTitle("Fort Mox test")
        }
        .task { await model.prepare() }
    }
}
