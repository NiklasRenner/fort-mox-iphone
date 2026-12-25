import SwiftUI

struct ScanView: View {
    let model: ScanModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            CameraView(session: model.camera.session)
            if model.stage == .ready { GuideFrame(taken: model.items.count) }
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
                    Text("\(model.count) \(model.count == 1 ? "card" : "cards")").font(.caption).monospacedDigit().contentTransition(.numericText())
                }
                Spacer()
                ShareLink(item: model.report) { Image(systemName: "square.and.arrow.up").imageScale(.large).padding(6) }
                    .accessibilityLabel("Share a scan report")
            }
            if let trouble = model.trouble {
                Label(trouble, systemImage: "exclamationmark.triangle.fill").font(.headline).padding(10).background(.black.opacity(0.8), in: .rect(cornerRadius: 10))
            } else if model.stage == .ready {
                Text(model.hint).font(.headline).padding(.horizontal, 14).padding(.vertical, 6).background(.black.opacity(0.6), in: .capsule)
            }
        }
        .foregroundStyle(.white)
        .padding(10)
        .animation(.snappy, value: model.count)
    }

    /// Low enough to leave the frame free, until you tap a card.
    @ViewBuilder private var bottom: some View {
        if model.stage == .ready {
            VStack(spacing: 8) {
                CameraButtons(model: model)
                if let item = model.shown {
                    VStack(alignment: .leading, spacing: 10) {
                        Strip(model: model, shown: item.id)
                        ItemPanel(model: model, item: item)
                    }
                    .padding(12)
                    .background(.regularMaterial, in: .rect(cornerRadius: 16))
                }
            }
            .padding(8)
        }
    }
}

/// Shows what the camera really does, not what was asked.
private struct CameraButtons: View {
    let model: ScanModel

    var body: some View {
        HStack(spacing: 4) {
            ForEach([1.0, 2.0, 3.0], id: \.self) { zoom in
                let on = abs(model.settings.zoom - zoom) < 0.05
                Button { model.set(zoom: zoom) } label: {
                    Text("\(zoom.formatted())×").font(.subheadline.weight(on ? .bold : .regular)).frame(width: 40, height: 40)
                        .foregroundStyle(on ? .black : .white).background(on ? AnyShapeStyle(.white) : AnyShapeStyle(.clear), in: .circle)
                }
                .accessibilityLabel("Zoom \(zoom.formatted())").accessibilityAddTraits(on ? .isSelected : [])
            }
            Divider().frame(height: 24).overlay(.white.opacity(0.4)).padding(.horizontal, 4)
            let light = model.settings.light
            Button { model.set(light: !light) } label: {
                Image(systemName: light ? "flashlight.on.fill" : "flashlight.off.fill").frame(width: 40, height: 40)
                    .foregroundStyle(light ? .black : .white).background(light ? AnyShapeStyle(.white) : AnyShapeStyle(.clear), in: .circle)
            }
            .accessibilityLabel("Light").accessibilityAddTraits(light ? .isSelected : [])
        }
        .buttonStyle(.plain)
        .padding(4)
        .background(.black.opacity(0.6), in: .capsule)
    }
}

extension Color {
    /// The app's accent, as in web/src/styles.css.
    static let ember = Color(red: 224 / 255, green: 138 / 255, blue: 74 / 255)
}

/// The frame sits where the scanner expects the card. The camera picture fills the screen, so its sides are cut off.
private struct GuideFrame: View {
    /// Flashes when this changes: a card was taken.
    let taken: Int

    var body: some View {
        GeometryReader { screen in
            let scale = max(screen.size.width / 1080, screen.size.height / 1920), g = CardScanner.guide
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(.white, lineWidth: 3)
                .shadow(radius: 3)
                .phaseAnimator([false, true, false], trigger: taken) { frame, flash in
                    frame.overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.white, lineWidth: 10).fill(.white.opacity(0.25)).opacity(flash ? 1 : 0) }
                } animation: { $0 ? .easeOut(duration: 0.08) : .easeIn(duration: 0.3) }
                .frame(width: g.width * 1080 * scale, height: g.height * 1920 * scale)
                .position(x: screen.size.width / 2 + (g.midX - 0.5) * 1080 * scale, y: screen.size.height / 2 + (g.midY - 0.5) * 1920 * scale)
        }
        .allowsHitTesting(false)
    }
}

/// The cards of this sitting, newest last. A mark says how each one is doing.
private struct Strip: View {
    let model: ScanModel
    let shown: UUID

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 6) {
                ForEach(model.items) { item in
                    Button { model.chosen = item.id } label: {
                        ItemPicture(item: item).frame(width: 36)
                            .overlay(alignment: .bottomTrailing) { Mark(state: item.state).offset(x: 3, y: 3) }
                            .padding(3)
                            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.white, lineWidth: item.id == shown ? 2 : 0) }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.title)
                }
            }
        }
        .frame(height: 60)
        .defaultScrollAnchor(.trailing)
    }
}

/// A shape for each state, so it doesn't depend on colour.
private struct Mark: View {
    let state: ScanModel.Item.State

    var body: some View {
        Group {
            switch state {
            case .looking: ProgressView().controlSize(.mini)
            case .known(let record, _, _): Image(systemName: record.isClear ? "checkmark" : "questionmark")
            case .notFound: Image(systemName: "xmark")
            case .removed: Image(systemName: "trash")
            }
        }
        .font(.system(size: 9, weight: .bold))
        .foregroundStyle(.white)
        .frame(width: 17, height: 17)
        .background(.black.opacity(0.85), in: .circle)
    }
}

private struct ItemPicture: View {
    let item: ScanModel.Item

    var body: some View {
        if case .known(let record, _, _) = item.state { CardPicture(address: record.answer?.address) } else {
            Color.gray.opacity(0.3)
                .overlay { if let photo = item.photo { Image(decorative: photo, scale: 1).resizable().scaledToFill() } }
                .aspectRatio(63 / 88, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 4))
                .opacity(item.isRemoved ? 0.4 : 1)
        }
    }
}

private extension ScanModel.Item {
    var isRemoved: Bool { if case .removed = state { true } else { false } }
    var title: String {
        switch state {
        case .looking: "Recognising…"
        case .known(let record, _, _): record.answer?.name ?? ""
        case .notFound: "Not recognised"
        case .removed: "Removed"
        }
    }
}

/// One scanned card, and what you can put right about it. It is saved already.
private struct ItemPanel: View {
    let model: ScanModel
    let item: ScanModel.Item

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { model.chosen = open ? nil : item.id } label: {
                HStack(spacing: 12) {
                    if open { ItemPicture(item: item).frame(width: 74) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.headline).lineLimit(open ? 2 : 1)
                        details.font(.subheadline)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: open ? "chevron.down" : "chevron.up").foregroundStyle(.secondary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint(open ? "Closes" : "Opens to change it")
            if open { changes }
        }
    }

    private var open: Bool { model.chosen == item.id }

    @ViewBuilder private var changes: some View {
        if case .known(let record, let finishes, let finish) = item.state {
            if record.askVersion, record.picked == nil { versions(record) }
            if finishes.count > 1 {
                Picker("Finish", selection: Binding { finish } set: { model.setFinish($0, for: item.id) }) {
                    ForEach(finishes, id: \.self) { Text($0 == "nonfoil" ? "Normal" : $0.capitalized).tag($0) }
                }
                .pickerStyle(.segmented)
            }
        }
        if !item.isRemoved {
            HStack {
                Button("Remove") { model.remove(item.id) }
                if item.id == model.items.last?.id {
                    Button("Scan again") {
                        model.remove(item.id)
                        model.scanAgain()
                    }
                }
            }
            .buttonStyle(.bordered).font(.subheadline)
        }
    }

    @ViewBuilder private var details: some View {
        switch item.state {
        case .known(let record, let finishes, _):
            if record.isClear || open, let answer = record.answer {
                Text("\(answer.set.uppercased()) \(answer.number)\(finishes == ["foil"] ? ", foil" : finishes == ["etched"] ? ", etched" : "")").foregroundStyle(.secondary)
            }
            if !record.isClear {
                Label(record.verdict != .sure ? "Is this the card?" : record.nameDisagrees ? "The printed name differs" : "Which version is it?", systemImage: "questionmark.circle")
            }
        case .notFound: Text("Pick the card when you add it.").foregroundStyle(.secondary)
        case .looking, .removed: Text(" ")
        }
    }

    private func versions(_ record: ScanRecord) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                ForEach(record.versions, id: \.self) { version in
                    Button { model.pick(version, for: item.id) } label: {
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
