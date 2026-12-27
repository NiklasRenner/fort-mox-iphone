import SwiftUI

/// Puts right what the scanner couldn't: one card after the other, with your photo, what it looks like, and a search.
struct CheckScreen: View {
    let session: Int
    /// Only this scan, which may also be one that is known.
    let only: Int?
    let route: Route
    /// The scans to go through, as they were when the page opened.
    @State private var queue: [Int] = []
    @State private var at = 0
    @State private var scan: ScanToCheck?
    @State private var art: Art?
    @State private var text = ""
    @State private var finds: [ScanFind]?
    @State private var act = Act()
    @Environment(Shell.self) private var shell
    @Environment(Navigator.self) private var navigator
    @Environment(\.screen) private var screen

    private var searching: Bool { !text.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        ZStack {  // not a Group, which would read the page again when it changes to the search
            if searching, let scan { search(scan) } else {
                Page(art: art, top: at) {
                    title
                    if let scan { choices(scan).id(scan.card.id).transition(.opacity) }
                }
                .scrollDismissesKeyboard(.immediately)
            }
        }
        .pageBar(BarLook(.search(text, filters: nil), right: only == nil ? .next : .nothing), text: $text, onAdd: next)
        .reading(at) {
            if queue.isEmpty {
                let page = try await shell.rules.sessionPage(session)
                queue = only.map { [$0] } ?? page?.cards.filter { $0.state.needsYou }.map(\.id) ?? []
                art = Art(page?.art, artist: page?.artist)
            }
            guard queue.indices.contains(at) else { return navigator.leave(route) }
            let read = try await shell.rules.scanToCheck(queue[at])
            try Task.checkCancellation()
            // with nothing to choose from, it starts with what was read on the card
            if scan?.card.id != read.card.id { text = read.options.isEmpty ? read.search : "" }
            withAnimation(.easeOut(duration: 0.2)) { scan = read }
        }
        .task(id: text) {
            guard searching else { return finds = nil }
            try? await CardsAsked.pause()
            guard !Task.isCancelled else { return }
            await act.reading {
                let read = try await shell.rules.scanFinds(text)
                try Task.checkCancellation()
                finds = read
            }
        }
        .trouble(of: act)
    }

    private var title: some View {
        HStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(scan.map { $0.card.state == .card ? "Which card?" : "Which printing?" } ?? " ").font(.grenze(34)).accessibilityAddTraits(.isHeader)
                if queue.count > 1 { Text("\(min(at + 1, queue.count)) of \(queue.count)").monospacedDigit().foregroundStyle(Color.quiet).contentTransition(.numericText()) }
            }
            .lineLimit(1).minimumScaleFactor(0.7).offset(y: -3).frame(maxWidth: .infinity, alignment: .leading)
            RoundButton(.trash, "Remove this scan") {
                guard let scan else { return }
                act {
                    try await shell.rules.removeScans([scan.card.id])
                    next()
                }
            }
        }
        .frame(height: 52).padding(.horizontal, Screen.margin)
    }

    // MARK: what it could be

    @ViewBuilder private func choices(_ scan: ScanToCheck) -> some View {
        let card = scan.card, full = screen.width - 2 * Screen.margin
        if card.state == .card {
            ScanPhotoButton(uuid: card.uuid, width: full * (scan.options.isEmpty ? 0.8 : 0.6)).frame(maxWidth: .infinity).padding(.top, 10)
            if scan.options.isEmpty { Text("Nothing looks like it. Search for its name.").foregroundStyle(Color.quiet).padding(.horizontal, Screen.margin).padding(.top, 20) } else {
                Heading(title: "Looks like")
                ScrollView(.horizontal) { LazyHStack(alignment: .top, spacing: 12) { ForEach(scan.options, id: \.printingId) { option($0, width: 116) } } }
                    .scrollIndicators(.hidden).contentMargins(.horizontal, Screen.margin, for: .scrollContent).frame(height: 230)
            }
        } else {
            let corner = card.state == .printing
            HStack(alignment: .bottom, spacing: 14) {
                ScanPhotoButton(uuid: card.uuid, width: 160)
                VStack(alignment: .leading, spacing: 4) {
                    Text(card.name ?? "").font(.geist(17, .medium)).fixedSize(horizontal: false, vertical: true)
                    Text(about(scan)).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
                    if corner, Files.exists(ScanLog.card(card.uuid)) {
                        CornerStrip(width: full - 174) { ScanPhoto(uuid: card.uuid, width: $0) }
                            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.ember, lineWidth: 1.5) }.padding(.top, 6)
                        Text("The corner in your photo").font(.geist(13)).foregroundStyle(Color.quiet)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, Screen.margin).padding(.top, 10)
            if !scan.options.isEmpty {
                Heading(title: corner ? "Which one is it?" : "Other printings")
                grid(scan.options, columns: corner ? 2 : 3, width: full, corner: corner).padding(.horizontal, Screen.margin)
            }
        }
    }

    private func about(_ scan: ScanToCheck) -> String {
        switch scan.card.state {
        case .printing: "The same picture is on \(scan.options.count) printings"
        case .unsold: "Cardmarket doesn't sell \(scan.card.printing ?? "this printing"), so it can't be added"
        case .reading, .card, .ready: scan.card.printing ?? ""
        }
    }

    private func grid(_ options: [ScanOption], columns: Int, width: CGFloat, corner: Bool = false) -> some View {
        let gap: CGFloat = 10, each = ((width - CGFloat(columns - 1) * gap) / CGFloat(columns)).rounded(.down)
        return LazyVGrid(columns: Array(repeating: GridItem(.fixed(each), spacing: gap, alignment: .top), count: columns), alignment: .leading, spacing: 18) {
            ForEach(options, id: \.printingId) { option($0, width: each, corner: corner) }
        }
    }

    private func option(_ option: ScanOption, width: CGFloat, corner: Bool = false) -> some View {
        Button { choose(option) } label: {
            VStack(alignment: .leading, spacing: 2) {
                if corner { CornerStrip(width: width) { CardPicture(address: option.image, width: $0) }.padding(.bottom, 6) }
                CardPicture(address: option.image, width: width, name: option.name).padding(.bottom, 5)
                Text(option.label).font(.geist(13)).foregroundStyle(Color.quiet)
                Text(Format.money(option.valueCents)).font(.geist(14, .medium)).monospacedDigit()
                if let stamp = option.stamp { Text(stamp).font(.geist(13)).foregroundStyle(Color.quiet).lineLimit(3).multilineTextAlignment(.leading) }
            }
            .lineLimit(1).frame(width: width, alignment: .leading).contentShape(.rect)
        }
        .accessibilityElement(children: .combine).accessibilityLabel("\(option.name), \(option.setName), \(option.label)")
    }

    // MARK: searching

    /// The photo stays in sight, also above the keyboard.
    private func search(_ scan: ScanToCheck) -> some View {
        let photo: CGFloat = 124, rest = screen.width - 2 * Screen.margin - photo - 14
        return VStack(spacing: 0) {
            title
            HStack(alignment: .top, spacing: 14) {
                ScanPhotoButton(uuid: scan.card.uuid, width: photo).padding(.top, 10)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        ForEach(finds ?? [], id: \.name) { find in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(find.name).font(.geist(15, .medium)).accessibilityAddTraits(.isHeader)
                                grid(find.printings, columns: 2, width: rest)
                            }
                        }
                        if finds?.isEmpty == true { Text("No card matches.").foregroundStyle(Color.quiet) }
                    }
                    .padding(.top, 10).padding(.bottom, Screen.barRoom)
                }
                .frame(width: rest).scrollIndicators(.hidden).scrollDismissesKeyboard(.immediately)
            }
            .padding(.horizontal, Screen.margin).frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.ground.ignoresSafeArea()).toolbarVisibility(.hidden, for: .navigationBar)
    }

    // MARK: going on

    private func choose(_ option: ScanOption) {
        guard let scan else { return }
        act {
            try await shell.rules.chooseCard(scan.card.id, printingId: option.printingId, finish: nil)
            next()
        }
    }

    private func next() {
        navigator.bar.typing = false
        withAnimation(.snappy(duration: 0.25)) { at += 1 }
    }
}
