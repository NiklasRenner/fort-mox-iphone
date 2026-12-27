import SwiftUI

/// "100 cards · 3 to check"
struct SessionCount: View {
    let session: SessionRow
    var size: CGFloat = 13

    var body: some View {
        let check = Text("\(session.toCheck) to check").foregroundStyle(Color.ember)
        Group {
            if session.cards == 0 { Text("no cards yet") } else if session.toCheck == 0 { Text(Format.plural(session.cards, "card")) } else if session.toCheck == session.cards { check } else {
                Text("\(Format.plural(session.cards, "card")) · \(check)")
            }
        }
        .font(.geist(size)).monospacedDigit().foregroundStyle(Color.quiet).lineLimit(1)
    }
}

/// On Home: scanned cards that aren't in a collection yet, by session.
struct WaitingSessions: View {
    let scanned: Scanned
    @Environment(Navigator.self) private var navigator

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Scanned").font(.grenze(24)).accessibilityAddTraits(.isHeader)
                Text(Format.count(scanned.count)).monospacedDigit().foregroundStyle(Color.quiet)
            }
            .frame(height: 44)
            ForEach(scanned.sessions, id: \.id) { session in
                Hairline()
                Button { navigator.push(.session(session.id, ready: session.ready)) } label: { row(session) }
            }
        }
        .padding(.horizontal, Screen.margin).padding(.top, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.chosen.opacity(0.45))
    }

    private func row(_ session: SessionRow) -> some View {
        HStack(spacing: 12) {
            ZStack(alignment: .leading) {
                if session.pictures.isEmpty { fan(session.photos) { ScanPhoto(uuid: $0, width: 44) } } else { fan(session.pictures) { CardPicture(address: $0, width: 44) } }
            }
            .frame(width: 72, alignment: .leading).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(session.name).font(.geist(16, .medium)).lineLimit(1)
                SessionCount(session: session)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if session.valueCents > 0 { Text(Format.money(session.valueCents)).font(.geist(15, .medium)).monospacedDigit().fixedSize() }
            Icon.forward.view(16, line: 2).foregroundStyle(Color.quiet)
        }
        .frame(height: 88).contentShape(.rect).accessibilityElement(children: .combine)
    }

    /// The first card in front.
    private func fan(_ cards: [String], @ViewBuilder _ picture: @escaping (String) -> some View) -> some View {
        ForEach(Array(cards.enumerated()), id: \.offset) { i, card in
            picture(card).shadow(color: .black.opacity(0.5), radius: 3).offset(x: CGFloat(i) * 14).zIndex(Double(-i))
        }
    }
}

/// What can be done with a whole session, in the scanner and on its page.
struct SessionMenu<More: View>: View {
    let session: SessionRow, others: [SessionRow]
    @ViewBuilder let more: More
    @State private var naming = Naming()
    @State private var clearing = false
    @State private var act = Act()
    @Environment(Shell.self) private var shell

    var body: some View {
        Menu {
            more
            Button("Rename") { naming = Naming(from: session.name) }
            if !others.isEmpty {
                Menu("Join with") { ForEach(others, id: \.id) { other in Button(other.name) { act { try await shell.rules.joinScanSessions(session.id, into: other.id) } } } }
            }
            ShareLink("Share a scan report", item: shell.scanner.report)
            Divider()
            Button("Remove all", role: .destructive) { clearing = true }
        } label: { RoundIcon(icon: .more) }
        .accessibilityLabel("More")
        .renamesSession(session.id, $naming)
        .confirmationDialog("Remove the \(Format.plural(session.cards, "scanned card")) of \(session.name)?", isPresented: $clearing, titleVisibility: .visible) {
            Button("Remove all", role: .destructive) { act { try await shell.rules.removeScanSession(session.id) } }
        }
        .trouble(of: act)
    }
}

private struct RenamesSession: ViewModifier {
    let id: Int
    @Binding var naming: Naming
    @State private var act = Act()
    @Environment(Shell.self) private var shell
    func body(content: Content) -> some View {
        content.renames("Name", $naming) { name in act { try await shell.rules.renameScanSession(id, name: name) } }.trouble(of: act)
    }
}

extension View {
    func renamesSession(_ id: Int, _ naming: Binding<Naming>) -> some View { modifier(RenamesSession(id: id, naming: naming)) }
}

/// One session: its cards, the ones to check first, and what adds them.
struct SessionScreen: View {
    let id: Int, route: Route
    private enum Sheet: Identifiable {
        case card(ScannedCard), add([Int])
        var id: Int {
            switch self {
            case .card(let card): card.id
            case .add: 0
            }
        }
    }
    @State private var page: SessionPage?
    @State private var sheet: Sheet?
    /// Nil while you aren't selecting.
    @State private var selected: Set<Int>?
    @State private var act = Act()
    @Environment(Shell.self) private var shell
    @Environment(Navigator.self) private var navigator
    @Environment(\.screen) private var screen

    private var cards: [ScannedCard] { page?.cards.filter { !$0.state.needsYou } ?? [] }

    var body: some View {
        Page(art: Art(page?.art, artist: page?.artist), room: Screen.barRoom + (selected == nil ? 0 : 54)) {
            TitleRow(title: page?.session.name ?? " ") {
                if let page { SessionMenu(session: page.session, others: page.others) { Button("Select") { selected = [] }.disabled(cards.isEmpty) } }
            }
            if let page {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Format.plural(page.session.cards, "card")).foregroundStyle(Color.quiet)
                    Text(Format.money(page.session.valueCents)).font(.geist(32, .medium)).tracking(-0.8)
                }
                .monospacedDigit().padding(.horizontal, Screen.margin).padding(.top, 2)
                if page.session.toCheck > 0 { toCheck(page.session).padding(.top, 20) }
                grid.padding(.top, 22)
            }
        }
        .pageBar(BarLook(.session(ready: page?.session.ready ?? ready)), onAdd: { if let page { sheet = .add(page.cards.map(\.id)) } }, onTap: scanMore, selecting: selecting)
        .reading(shell.scanner.changes) {
            let read = try await shell.rules.sessionPage(id)
            try Task.checkCancellation()
            guard let read else { return navigator.leave(route) }
            withAnimation(.snappy(duration: 0.2)) { page = read }
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .card(let card): ScanSheet(card: card, session: id, after: page?.cards.first?.id == card.id ? nil : page?.cards.count { $0.id > card.id })
            case .add(let scans): if let page { AddScansSheet(page: page, scans: scans) { selected = nil } }
            }
        }
        .trouble(of: act)
    }

    private var ready: Int { if case .session(_, let ready) = route { ready } else { 0 } }

    private func scanMore() {
        act {
            try await shell.rules.openScanSession(id)
            navigator.scanning = true
        }
    }

    private func toCheck(_ session: SessionRow) -> some View {
        Button { navigator.push(.checking(session: id)) } label: {
            HStack(spacing: 8) {
                ForEach(session.photos, id: \.self) { ScanPhoto(uuid: $0, width: 48) }
                Text("\(session.toCheck) to check").font(.geist(16, .semibold)).monospacedDigit().padding(.leading, 8)
                Spacer()
                Icon.forward.view(16, line: 2)
            }
            .padding(.horizontal, Screen.margin).padding(.vertical, 12).background(Color.chosen.opacity(0.6)).contentShape(.rect)
        }
        .accessibilityElement(children: .combine)
    }

    private var grid: some View {
        let gap: CGFloat = 10, width = ((screen.width - 2 * Screen.margin - 2 * gap) / 3).rounded(.down)
        return LazyVGrid(columns: Array(repeating: GridItem(.fixed(width), spacing: gap, alignment: .top), count: 3), spacing: 16) {
            ForEach(cards, id: \.id) { card in
                let on = selected?.contains(card.id) == true
                VStack(alignment: .leading, spacing: 6) {
                    ScannedPicture(card: card, width: width).ringed(on, width: width)
                    HStack(spacing: 4) {
                        Text(card.printing ?? card.title).foregroundStyle(Color.quiet)
                        if let finish = card.finish, finish != .nonfoil { FoilMark(name: finish.name) }
                        Spacer(minLength: 2)
                        Text(card.state == .reading ? "" : Format.money(card.valueCents)).font(.geist(13, .medium)).layoutPriority(1)
                    }
                    .font(.geist(12)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                }
                .opacity(selected?.isEmpty == false && !on ? 0.5 : 1).contentShape(.rect)
                .onTapGesture { if selected == nil { sheet = .card(card) } else { toggle(card.id) } }
                .onLongPressGesture(minimumDuration: 0.4) { if selected == nil { withAnimation(.snappy(duration: 0.2)) { selected = [card.id] } } else { toggle(card.id) } }
                .sensoryFeedback(.selection, trigger: on)
                .accessibilityElement(children: .combine).accessibilityLabel(card.title).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: selecting

    private func toggle(_ card: Int) { withAnimation(.snappy(duration: 0.15)) { if selected?.remove(card) == nil { selected?.insert(card) } } }

    private var selecting: Selecting? {
        selected.map { chosen in
            Selecting(count: chosen.count, actions: [
                .init(name: "Add", icon: .plus) { sheet = .add(cards.map(\.id).filter { selected?.contains($0) == true }) },
                .init(name: "Remove", icon: .trash) {
                    let scans = Array(selected ?? [])
                    act {
                        try await shell.rules.removeScans(scans)
                        selected = nil
                    }
                },
            ], onAll: { selected = Set(cards.map(\.id)) }, onClose: { withAnimation(.snappy(duration: 0.2)) { selected = nil } })
        }
    }
}
