import SwiftUI

struct ScanView: View {
    @Bindable var model: ScanModel
    @State private var showsResults = false

    var body: some View {
        ZStack {
            CameraView(session: model.camera.session)
            GuideFrame()
        }
        .ignoresSafeArea()
        .overlay(alignment: .top) { controls }
        .overlay(alignment: .bottom) { if let last = model.records.last { LastScan(model: model, scan: last) } }
        .background(.black)
        .task { await model.startCamera() }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            model.stopCamera()
        }
        .sheet(isPresented: $showsResults) { ResultsView(model: model) }
        .toolbar(.hidden, for: .navigationBar)
    }

    private var controls: some View {
        VStack(spacing: 10) {
            HStack {
                Picker("Zoom", selection: $model.zoom) {
                    ForEach([1.0, 1.5, 2.0, 3.0], id: \.self) { Text("\($0.formatted())×").tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle(isOn: $model.light) { Label("Light", systemImage: "flashlight.on.fill").labelStyle(.iconOnly) }.toggleStyle(.button)
                Button("\(model.records.count) scans") { showsResults = true }.buttonStyle(.bordered)
            }
            Text(model.hint).font(.headline).padding(.horizontal, 14).padding(.vertical, 6).background(.black.opacity(0.6), in: .capsule).foregroundStyle(.white)
        }
        .padding(10)
        .background(.ultraThinMaterial.opacity(0.7))
    }
}

/// The frame sits where the scanner expects the card. The camera picture fills the screen, so its sides are cut off.
private struct GuideFrame: View {
    var body: some View {
        GeometryReader { screen in
            let scale = max(screen.size.width / 1080, screen.size.height / 1920), g = CardScanner.guide
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(.white, lineWidth: 3)
                .shadow(radius: 3)
                .frame(width: g.width * 1080 * scale, height: g.height * 1920 * scale)
                .position(x: screen.size.width / 2 + (g.midX - 0.5) * 1080 * scale, y: screen.size.height / 2 + (g.midY - 0.5) * 1920 * scale)
        }
        .allowsHitTesting(false)
    }
}

private struct LastScan: View {
    let model: ScanModel
    let scan: ScanRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                CardPicture(address: scan.answer?.address).frame(width: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(scan.answer?.name ?? "Not found").font(.headline).lineLimit(2)
                    if let answer = scan.answer { Text("\(answer.set.uppercased()) \(answer.number)").foregroundStyle(.secondary) }
                    ScanState(scan: scan)
                }
                Spacer()
                Text("\((scan.total / 1000).formatted(.number.precision(.fractionLength(2)))) s").monospacedDigit().foregroundStyle(.secondary)
            }
            if scan.askVersion, scan.picked == nil { VersionPicker(model: model, scan: scan) }
            ScanButtons(model: model, scan: scan, again: true)
        }
        .padding(12)
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
        .padding(8)
    }
}

/// Words and a shape, so it doesn't depend on colour.
struct ScanState: View {
    let scan: ScanRecord

    var body: some View {
        switch scan.verdict {
        case "sure": Label(scan.askVersion && scan.picked == nil ? "Sure of the card, which version?" : "Sure", systemImage: "checkmark.circle.fill")
        case "check": Label(scan.nameDisagrees ? "Check: the printed name differs" : "Check this one", systemImage: "questionmark.circle")
        default: Label("Not found", systemImage: "xmark.octagon")
        }
    }
}

struct VersionPicker: View {
    let model: ScanModel
    let scan: ScanRecord

    var body: some View {
        ScrollView(.horizontal) {
            HStack {
                ForEach(scan.versions, id: \.self) { version in
                    Button { model.pick(scan.id, version) } label: {
                        VStack {
                            CardPicture(address: version.address).frame(width: 74)
                            Text("\(version.set.uppercased()) \(version.number)").font(.caption)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

struct ScanButtons: View {
    let model: ScanModel
    let scan: ScanRecord
    var again = false

    var body: some View {
        HStack {
            if scan.verdict != "none" {
                button("Wrong card", .wrongCard)
                button("Wrong version", .wrongVersion)
            }
            Spacer()
            if again { Button("Scan again") { model.scanAgain() }.buttonStyle(.bordered) }
        }
        .font(.subheadline)
    }

    private func button(_ title: String, _ mark: ScanRecord.Mark) -> some View {
        Button { model.mark(scan.id, mark) } label: { Label(title, systemImage: scan.mark == mark ? "checkmark.square.fill" : "square") }
            .buttonStyle(.bordered)
    }
}

struct CardPicture: View {
    let address: String?

    var body: some View {
        AsyncImage(url: address.flatMap(URL.init)) { $0.resizable() } placeholder: { Color.gray.opacity(0.3) }
            .aspectRatio(63 / 88, contentMode: .fit)
            .clipShape(.rect(cornerRadius: 4))
    }
}
