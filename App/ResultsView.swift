import SwiftUI

struct ResultsView: View {
    let model: ScanModel
    @State private var asksToDelete = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section { Text(model.report).font(.footnote.monospaced()).textSelection(.enabled) }
                Section("Scans, newest first") {
                    ForEach(model.records.reversed()) { scan in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 10) {
                                AsyncImage(url: ScanLog.photo(scan.id)) { $0.resizable().scaledToFill() } placeholder: { Color.gray }
                                    .frame(width: 45, height: 63).clipped()
                                CardPicture(address: scan.answer?.address).frame(width: 45)
                                VStack(alignment: .leading) {
                                    Text(scan.answer?.label ?? "Not found")
                                    ScanState(scan: scan).font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                            if scan.askVersion { VersionPicker(model: model, scan: scan) }
                            ScanButtons(model: model, scan: scan)
                        }
                    }
                }
                Section { Button("Delete all scans", role: .destructive) { asksToDelete = true } }
            }
            .navigationTitle("Results")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { ShareLink("Share result", item: model.report) }
            }
            .confirmationDialog("Delete all \(model.records.count) scans and their photos from this phone?", isPresented: $asksToDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { model.deleteAll() }
            }
        }
    }
}
