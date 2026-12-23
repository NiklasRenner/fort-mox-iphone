import SwiftUI

@main
struct FortMoxTestApp: App {
    var body: some Scene {
        WindowGroup { SelfTestView() }
    }
}

struct SelfTestView: View {
    @State private var report = ""
    @State private var running = false

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "Build \(info?["CFBundleVersion"] as? String ?? "?")"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(report.isEmpty ? "Runs each step of a scan on a drawn card and shows how long it takes." : report)
                    .font(.body.monospacedDigit())
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding()
            }
            .navigationTitle("Fort Mox test")
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    Button(running ? "Running…" : "Run test") { Task { await run() } }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(running)
                    if !report.isEmpty { ShareLink("Share result", item: report) }
                    Text(version).font(.footnote).foregroundStyle(.secondary)
                }
                .padding()
            }
        }
        .task {
            // The GitHub build starts the app with this argument and reads the result from its output.
            guard CommandLine.arguments.contains("--self-test") else { return }
            await run()
            print("SELF-TEST\n\(report)SELF-TEST END")
            exit(report.hasPrefix("Failed") ? 1 : 0)
        }
    }

    private func run() async {
        running = true
        report = await Task.detached(priority: .userInitiated) { SelfTest.run() }.value
        running = false
    }
}
