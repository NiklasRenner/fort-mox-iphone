import SwiftUI

/// The camera above a sheet with what has been scanned. Everything on the sheet is saved already; adding puts it in the collection.
struct ScanView: View {
    let model: ScanModel
    @State private var scanned: Scanned?
    /// The card you tapped, by its scan.
    @State private var chosen: Int?
    @State private var finding: ScannedCard?
    @State private var asking = false
    @State private var clearing = false
    @State private var added: Int?
    @State private var busy = false
    @State private var trouble: String?
    @Environment(Shell.self) private var shell
    @Environment(Navigator.self) private var navigator
    @Environment(\.screen) private var screen
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .top) {
            // the camera's picture fills the width; the place for the card lies just under the clock
            Color.black
                .overlay(alignment: .top) { CameraView(session: model.camera.session).frame(width: screen.width, height: pictureHeight).offset(y: -lift) }
                .ignoresSafeArea()
            if model.stage == .ready { Guide(taken: model.items.count, size: guide).padding(.top, Self.above) } else { waiting.frame(height: guide.height).padding(.top, Self.above) }
            topRow
            VStack(spacing: 10) {
                Color.clear.frame(height: Self.above + guide.height).allowsHitTesting(false)
                    .overlay(alignment: .bottom) { hint.padding(.bottom, 14) }
                CameraButtons(model: model).opacity(model.stage == .ready ? 1 : 0)
                bottom
            }
        }
        .foregroundStyle(Color.ink).font(.geist(15)).tint(.ember).buttonStyle(Pressed())
        .preferredColorScheme(.dark)
        .task { await model.open() }
        .reading(model.changes) {
            let read = try await shell.rules.scanned()
            try Task.checkCancellation()
            withAnimation(.snappy) { scanned = read }
            if !read.cards.isEmpty { added = nil }
        }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            model.close()
        }
        .sheet(item: $finding) { card in FindScannedSheet(card: card) }
        .sheet(isPresented: $asking) { AddScansSheet { added = $0 } }
        .confirmationDialog("Remove every scanned card?", isPresented: $clearing, titleVisibility: .visible) {
            Button("Remove all", role: .destructive) { act { for session in try await shell.rules.scanSessions() { try await shell.rules.deleteScanSession(session.id) } } }
        }
        .trouble($trouble)
    }

    // MARK: the camera

    private static let above: CGFloat = 4
    private var pictureHeight: CGFloat { screen.width * 1920 / 1080 }
    private var guide: CGSize { CGSize(width: CardScanner.guide.width * screen.width, height: CardScanner.guide.height * pictureHeight) }
    /// How far the picture moves up, from the top of the screen.
    private var lift: CGFloat { CardScanner.guide.minY * pictureHeight - screen.top - Self.above }

    @ViewBuilder private var waiting: some View {
        if case .failed(let why) = model.stage { Text(why).multilineTextAlignment(.center).padding(.horizontal, 60) } else { ProgressView("Getting the scanner ready") }
    }

    private var topRow: some View {
        HStack {
            RoundButton(.close, "Close") { dismiss() }
            Spacer()
            Menu {
                Button("Add to a deck") { navigator.cover = .web("/scan/add") }.disabled((scanned?.ready ?? 0) == 0)
                ShareLink("Share a scan report", item: model.report)
                Button("Remove all", role: .destructive) { clearing = true }.disabled(scanned?.cards.isEmpty != false)
            } label: { RoundIcon(icon: .more) }.accessibilityLabel("More")
        }
        .padding(.horizontal, Screen.margin).padding(.top, 4)
    }

    @ViewBuilder private var hint: some View {
        let text = model.trouble ?? (model.stage == .ready ? model.hint : "")
        if !text.isEmpty { Text(text).font(.geist(14, .medium)).multilineTextAlignment(.center).padding(.horizontal, 14).padding(.vertical, 7).background(Color(hex: 0x1B1410, opacity: 0.85), in: .rect(cornerRadius: 16)).padding(.horizontal, 40) }
    }

    // MARK: what was scanned

    private var bottom: some View {
        let cards = scanned?.cards ?? [], shown = cards.first { $0.id == chosen } ?? cards.first { !$0.versions.isEmpty || $0.problem != nil }
        return VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(added.map { "Added \(Format.plural($0, "card"))" } ?? "Scanned: \(Format.plural(cards.count, "card"))").font(.grenze(26)).accessibilityAddTraits(.isHeader)
                Spacer()
                if let value = scanned?.valueCents, value > 0 { Text(Format.money(value)).font(.geist(17)) }
            }
            .monospacedDigit().contentTransition(.numericText()).frame(height: 50).padding(.horizontal, Screen.margin).padding(.top, 4)
            ScrollView {
                VStack(spacing: 9) {
                    if !cards.isEmpty { strip(cards, shown: shown?.id) }
                    if let shown {
                        Hairline().padding(.horizontal, Screen.margin)
                        ScannedPanel(card: shown, newest: shown.id == cards.first?.id, model: model, onFind: { finding = shown }, trouble: $trouble).id(shown.id)
                    }
                }
                .padding(.bottom, 8)
            }
            .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
            let ready = scanned?.ready ?? 0
            BigButton(title: ready > 0 ? "Add \(Format.plural(ready, "card"))" : "Add", action: add).disabled(ready == 0 || busy).padding(.horizontal, Screen.margin).padding(.top, 8).padding(.bottom, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28).fill(Color(hex: 0x1A1411)).ignoresSafeArea() }
        .sensoryFeedback(.success, trigger: added) { $1 != nil }
    }

    private func strip(_ cards: [ScannedCard], shown: Int?) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 10) {
                ForEach(cards) { card in
                    Button { chosen = card.id == chosen ? nil : card.id } label: {
                        VStack(spacing: 5) {
                            picture(card).overlay { if card.id == shown { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.ink, lineWidth: 2) } }
                            Text(card.reading ? "Reading" : card.name == nil ? "Unknown" : !card.versions.isEmpty ? "Which?" : Format.money(card.valueCents)).font(.geist(13)).foregroundStyle(card.reading ? Color.quiet : .ink).lineLimit(1)
                        }
                        .monospacedDigit().frame(width: 64)
                    }
                    .accessibilityElement(children: .ignore).accessibilityLabel(card.reading ? "Being recognised" : card.name ?? "Not recognised").accessibilityAddTraits(card.id == shown ? [.isButton, .isSelected] : .isButton)
                }
            }
        }
        .scrollIndicators(.hidden).contentMargins(.horizontal, Screen.margin, for: .scrollContent).frame(height: 112)
    }

    @ViewBuilder private func picture(_ card: ScannedCard) -> some View {
        if card.reading || card.image == nil {
            Color.field.frame(width: 64, height: 89)
                .overlay { if let photo = model.items.first(where: { $0.id.uuidString == card.uuid })?.photo { Image(decorative: photo, scale: 1).resizable().scaledToFill().opacity(0.6) } }
                .clipShape(.rect(cornerRadius: 4))
                .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.quiet, style: StrokeStyle(lineWidth: 1, dash: [3, 3])) }
                .overlay { if card.reading { ProgressView().tint(.ink) } else { Text(verbatim: "?").font(.grenze(30)) } }
        } else {
            CardPicture(address: card.image, width: 64, name: card.name ?? "").overlay(alignment: .topTrailing) { if card.finish == .foil || card.finish == .etched { Text(verbatim: "✦").font(.system(size: 13)).foregroundStyle(Color.foil).padding(3).background(Color(hex: 0x1B1410, opacity: 0.85), in: .circle).padding(3) } }
        }
    }

    /// Straight away when there is nothing to ask.
    private func add() {
        act {
            let plan = try await shell.rules.scanPlan(false, ownedToo: false)
            if plan.skip.isEmpty, plan.remove.isEmpty { added = try await shell.rules.acceptScans(plan.add, skip: []).added } else { asking = true }
        }
    }

    private func act(_ work: @escaping () async throws -> Void) {
        busy = true
        Task {
            defer { busy = false }
            do { try await work() } catch { trouble = error.localizedDescription }
        }
    }
}

/// Four corners where the scanner expects the card. They flash when it was taken.
private struct Guide: View {
    let taken: Int, size: CGSize

    var body: some View {
        Corners().stroke(.white, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
            .shadow(color: .black.opacity(0.5), radius: 2)
            .phaseAnimator([false, true, false], trigger: taken) { corners, flash in
                corners.background { RoundedRectangle(cornerRadius: 14).fill(.white.opacity(flash ? 0.4 : 0)) }
            } animation: { $0 ? .easeOut(duration: 0.08) : .easeIn(duration: 0.3) }
            .frame(width: size.width, height: size.height)
            .allowsHitTesting(false).accessibilityHidden(true)
    }

    private struct Corners: Shape {
        func path(in r: CGRect) -> Path {
            Path { path in
                let arm: CGFloat = 26, round: CGFloat = 13
                for (corner, dx, dy) in [(CGPoint(x: r.minX, y: r.minY), 1.0, 1.0), (CGPoint(x: r.maxX, y: r.minY), -1, 1), (CGPoint(x: r.maxX, y: r.maxY), -1, -1), (CGPoint(x: r.minX, y: r.maxY), 1, -1)] {
                    path.move(to: CGPoint(x: corner.x + dx * arm, y: corner.y))
                    path.addLine(to: CGPoint(x: corner.x + dx * round, y: corner.y))
                    path.addQuadCurve(to: CGPoint(x: corner.x, y: corner.y + dy * round), control: corner)
                    path.addLine(to: CGPoint(x: corner.x, y: corner.y + dy * arm))
                }
            }
        }
    }
}

/// Shows what the camera really does, not what was asked.
private struct CameraButtons: View {
    let model: ScanModel

    var body: some View {
        HStack {
            HStack(spacing: 0) {
                Text("Zoom").fixedSize().padding(.leading, 14).padding(.trailing, 4)
                Choice(name: "Zoom", value: Binding { [1.0, 2, 3].first { abs($0 - model.settings.zoom) < 0.05 } ?? 0 } set: { model.set(zoom: $0) }, options: [(1.0, "1×"), (2, "2×"), (3, "3×")])
            }
            .background(Color.field, in: .capsule)
            Spacer()
            let light = model.settings.light
            Button { model.set(light: !light) } label: {
                HStack(spacing: 7) {
                    Icon.light.view(18)
                    Text(light ? "Light on" : "Light off")
                }
                .padding(.horizontal, 16).frame(height: 44).background(light ? Color.chosen : .field, in: .capsule).contentShape(.capsule)
            }
            .accessibilityAddTraits(light ? .isSelected : [])
        }
        .font(.geist(14, .medium)).padding(.horizontal, Screen.margin)
    }
}

/// One scanned card, and what you can put right about it.
private struct ScannedPanel: View {
    let card: ScannedCard
    let newest: Bool
    let model: ScanModel
    let onFind: () -> Void
    @Binding var trouble: String?
    @Environment(Shell.self) private var shell

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !card.versions.isEmpty {
                HStack(alignment: .center, spacing: 12) {
                    words("Which printing?", card.name).frame(minWidth: 110, alignment: .leading).layoutPriority(1)
                    ScrollView(.horizontal) {
                        HStack(spacing: 10) {
                            ForEach(card.versions) { version in
                                Button { if let id = UUID(uuidString: card.uuid) { model.pick(version.id, for: id) } } label: {
                                    VStack(spacing: 4) {
                                        CardPicture(address: version.imageNormal, width: 70, name: version.setName)
                                        Text("\(version.setCode.uppercased()) \(version.collectorNumber)").font(.geist(13)).lineLimit(1).minimumScaleFactor(0.7)
                                    }
                                    .frame(width: 70)
                                }
                            }
                        }
                    }
                    .scrollIndicators(.hidden).defaultScrollAnchor(.trailing)
                }
            } else {
                HStack(spacing: 12) {
                    words(card.reading ? "Reading" : card.name ?? "Not recognised", card.problem ?? [card.printing, card.valueCents.map { Format.money($0) }].compactMap { $0 }.joined(separator: ", "))
                    Spacer(minLength: 0)
                    if card.finishes.count > 1 {
                        Choice(name: "Finish", value: Binding { card.finish ?? .nonfoil } set: { finish in if let id = UUID(uuidString: card.uuid) { model.setFinish(finish.rawValue, for: id) } }, options: card.finishes.map { ($0, $0 == .nonfoil ? "Normal" : $0.rawValue.capitalized) })
                    }
                }
            }
            HStack(spacing: 8) {
                if !card.reading { Button(action: onFind) { Pill(title: card.name == nil ? "Find the card" : "Another card") } }
                if newest {
                    Button {
                        remove()
                        model.scanAgain()
                    } label: { Pill(title: "Scan again") }
                }
                Button(action: remove) { Pill(title: "Remove") }
            }
        }
        .padding(.horizontal, Screen.margin)
    }

    private func remove() { if let id = UUID(uuidString: card.uuid) { model.remove(id) } }

    private func words(_ title: String, _ more: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.geist(15, .semibold))
            if let more { Text(more).font(.geist(14)).monospacedDigit().foregroundStyle(Color.quiet) }
        }
        .lineLimit(2)
    }
}

/// For a card the scanner didn't know, or had wrong.
private struct FindScannedSheet: View {
    let card: ScannedCard
    @State private var trouble: String?
    @Environment(Shell.self) private var shell
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            SheetTitle(title: "Find the card") {}
            CardFinder(printings: true, text: card.name ?? "") { found in
                guard let printing = found.printingId else { return }
                Task {
                    do {
                        try await shell.rules.chooseCard(card.id, printingId: printing, finish: nil, versionPicked: true)
                        dismiss()
                    } catch { trouble = error.localizedDescription }
                }
            }
        }
        .sheetLook()
        .trouble($trouble)
    }
}

/// Asks about cards that look counted twice, before the scans go into the collection.
private struct AddScansSheet: View {
    let done: (Int) -> Void
    @State private var repeatsToo = false
    @State private var ownedToo = false
    @State private var plan: ScanPlan?
    /// What it is without a yes to either: how many cards each question is about.
    @State private var twice = 0
    @State private var owned = 0
    @State private var busy = false
    @State private var trouble: String?
    @Environment(Shell.self) private var shell
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetTitle(title: "Add to your collection") {}
            VStack(spacing: 0) {
                if twice > 0 { question("Scanned twice in a row", "\(Format.plural(twice, "card")). Add them as extra copies?", $repeatsToo) }
                if owned > 0 { question("Already in your collection", "\(Format.plural(owned, "card")). Add them as extra copies?", $ownedToo) }
            }
            .padding(.horizontal, Screen.margin)
            Spacer(minLength: 12)
            BigButton(title: (plan?.add.count).map { $0 > 0 ? "Add \(Format.plural($0, "card"))" : "Add nothing, clear the scans" } ?? "Add") {
                guard let plan else { return }
                busy = true
                Task {
                    defer { busy = false }
                    do {
                        done(try await shell.rules.acceptScans(plan.add, skip: plan.skip, remove: plan.remove).added)
                        dismiss()
                    } catch { trouble = error.localizedDescription }
                }
            }
            .disabled(plan == nil || busy).padding(Screen.margin)
        }
        .sheetLook([.height(330)])
        .trouble($trouble)
        .task(id: [repeatsToo, ownedToo]) {
            do {
                let read = try await shell.rules.scanPlan(repeatsToo, ownedToo: ownedToo)
                if plan == nil { (twice, owned) = (read.remove.count, read.skip.count) }
                plan = read
            } catch { trouble = error.localizedDescription }
        }
    }

    private func question(_ title: String, _ more: String, _ on: Binding<Bool>) -> some View {
        Toggle(isOn: on) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.geist(15, .medium))
                Text(more).font(.geist(13)).foregroundStyle(Color.quiet)
            }
        }
        .frame(minHeight: 68).overlay(alignment: .bottom) { Hairline() }
    }
}
