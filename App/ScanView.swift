import SwiftUI

struct ScanView: View {
    @Bindable var model: ScanModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            CameraView(session: model.camera.session)
            if model.stage == .ready { GuideFrame() }
        }
        .ignoresSafeArea()
        .overlay { if model.stage != .ready { waiting } }
        .overlay(alignment: .top) { top }
        .overlay(alignment: .bottom) { bottom }
        .background(.black)
        .preferredColorScheme(.dark)
        .tint(.ember)
        .task { await model.open() }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            model.close()
        }
    }

    @ViewBuilder private var waiting: some View {
        if case .failed(let why) = model.stage {
            ContentUnavailableView("The scanner can't start", systemImage: "camera.fill", description: Text(why))
        } else {
            ProgressView("Getting the scanner ready…")
        }
    }

    private var top: some View {
        VStack(spacing: 10) {
            HStack {
                Button("Done") { dismiss() }.buttonStyle(.borderedProminent).foregroundStyle(.black)
                Spacer()
                VStack {
                    Text(model.session.isEmpty ? "New session" : model.session).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text("\(model.count) \(model.count == 1 ? "card" : "cards")").font(.caption).monospacedDigit()
                }
                Spacer()
                Toggle(isOn: $model.light) { Label("Light", systemImage: model.light ? "flashlight.on.fill" : "flashlight.off.fill").labelStyle(.iconOnly) }.toggleStyle(.button)
                Menu {
                    Picker("Zoom", selection: $model.zoom) { ForEach([1.0, 1.5, 2.0, 3.0], id: \.self) { Text("Zoom \($0.formatted())×").tag($0) } }
                    ShareLink("Share a scan report", item: model.report)
                } label: { Image(systemName: "ellipsis.circle").imageScale(.large).padding(6) }
                    .accessibilityLabel("More")
            }
            if let trouble = model.trouble {
                Label(trouble, systemImage: "exclamationmark.triangle.fill").font(.headline).padding(10).background(.black.opacity(0.8), in: .rect(cornerRadius: 10))
            } else if model.stage == .ready {
                Text(model.hint).font(.headline).padding(.horizontal, 14).padding(.vertical, 6).background(.black.opacity(0.6), in: .capsule)
            }
        }
        .foregroundStyle(.white)
        .padding(10)
    }

    @ViewBuilder private var bottom: some View {
        if let last = model.last, model.stage == .ready { LastScan(model: model, last: last) }
    }
}

extension Color {
    /// The app's accent, as in web/src/styles.css.
    static let ember = Color(red: 224 / 255, green: 138 / 255, blue: 74 / 255)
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

/// What was scanned last. Every scan is saved already; this is for putting right what you see is wrong.
private struct LastScan: View {
    let model: ScanModel
    let last: ScanModel.Last
    private var scan: ScanRecord { last.scan }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                CardPicture(address: scan.answer?.address).frame(width: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(scan.answer?.name ?? "Not found").font(.headline).lineLimit(2).strikethrough(last.removed)
                    if let answer = scan.answer { Text("\(answer.set.uppercased()) \(answer.number)").foregroundStyle(.secondary) }
                    state
                }
                Spacer()
            }
            if !last.removed {
                if scan.askVersion, scan.picked == nil { versions }
                HStack {
                    if last.finishes.count > 1 {
                        Picker("Finish", selection: Binding { last.finish } set: { model.setFinish($0) }) {
                            ForEach(last.finishes, id: \.self) { Text($0 == "nonfoil" ? "Normal" : $0.capitalized).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    } else if let only = last.finishes.first, only != "nonfoil" { Text("\(only.capitalized) only").font(.subheadline) }
                    Spacer()
                    Button("Remove") { model.remove() }.buttonStyle(.bordered)
                    Button("Scan again") {
                        model.remove()
                        model.scanAgain()
                    }.buttonStyle(.bordered)
                }
                .font(.subheadline)
            }
        }
        .padding(12)
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
        .padding(8)
    }

    /// Words and a shape, so it doesn't depend on colour.
    @ViewBuilder private var state: some View {
        if last.removed { Label("Removed", systemImage: "trash") } else {
            switch scan.verdict {
            case "sure": Label(scan.askVersion && scan.picked == nil ? "Saved. Which version is it?" : "Saved", systemImage: "checkmark.circle.fill")
            case "check": Label(scan.nameDisagrees ? "Saved, but the printed name differs" : "Saved, but check it", systemImage: "questionmark.circle")
            default: Label("Photo saved, find the card later", systemImage: "xmark.octagon")
            }
        }
    }

    private var versions: some View {
        ScrollView(.horizontal) {
            HStack {
                ForEach(scan.versions, id: \.self) { version in
                    Button { model.pick(version) } label: {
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

struct CardPicture: View {
    let address: String?

    var body: some View {
        AsyncImage(url: address.flatMap(URL.init)) { $0.resizable() } placeholder: { Color.gray.opacity(0.3) }
            .aspectRatio(63 / 88, contentMode: .fit)
            .clipShape(.rect(cornerRadius: 4))
    }
}
