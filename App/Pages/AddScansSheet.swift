import SwiftUI

/// Which collection scanned cards go into, what is the same for all of them, and whether they become a deck too.
struct AddScansSheet: View {
    let page: SessionPage
    /// The ones that aren't ready stay behind.
    let scans: [Int]
    /// They become a deck too, or go into one.
    @State var decks = false
    var done: () -> Void = {}

    private enum Deck { case new, known }
    @State private var destination = Destination()
    @State private var paid: Int?
    @State private var how = ScansHow(repeatsToo: false, owned: .leave)
    @State private var plan: ScanPlan?
    @State private var deck = Deck.new
    @State private var known = Destination()
    @State private var name = ""
    @State private var format = DeckFormat.commander
    @State private var commanders: Set<Int> = []
    @State private var act = Act()
    @AppStorage("add.condition") private var condition = "NM"
    @Environment(Shell.self) private var shell
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismiss) private var dismiss

    /// Every card of the session, not some you selected.
    private var whole: Bool { scans.count == page.cards.count }
    private var ready: Int { page.cards.count { $0.state == .ready && scans.contains($0.id) } }
    private var leaders: [ScannedCard] { page.cards.filter { page.leaders.contains($0.id) && scans.contains($0.id) } }
    private var led: Bool { page.ledFormats.contains(format) && !leaders.isEmpty }

    var body: some View {
        SheetForm(title: "Add \(Format.plural(ready, "card"))", ready: plan != nil) {
            DestinationFields(destination: $destination, kinds: [.collection])
            ConditionAndPaid(condition: $condition, paid: $paid)
            if let plan, plan.have > 0 {
                SheetField("\(plan.have) of them you already have") {
                    Choice(name: "Cards you already have", value: $how.owned, options: [(.leave, "Leave them"), (.move, "Move here"), (.again, "Add again")], wide: true)
                }
                .padding(.horizontal, Screen.margin)
            }
            VStack(spacing: 0) {
                if let plan, plan.twice > 0 { toggle("Scanned twice in a row", plan.twice == 1 ? "1 card. Is it an extra copy?" : "\(plan.twice) cards. Are they extra copies?", $how.repeatsToo) }
                toggle("Make a deck with them too", nil, $decks)
            }
            .padding(.horizontal, Screen.margin)
            if decks { deckFields }
            if whole, page.session.toCheck > 0 {
                HStack {
                    Text("\(Format.plural(page.session.toCheck, "card")) to check \(page.session.toCheck == 1 ? "stays" : "stay") behind for now").foregroundStyle(Color.quiet)
                    Spacer()
                    Button {
                        dismiss()
                        navigator.push(.checking(session: page.session.id))
                    } label: { Text(page.session.toCheck == 1 ? "Check it" : "Check them").font(.geist(14, .semibold)).foregroundStyle(Color.ember).frame(height: 44).contentShape(.rect) }
                }
                .font(.geist(14)).monospacedDigit().padding(.horizontal, Screen.margin)
            }
        } actions: {
            BigButton(title: title, action: add).lineLimit(1).disabled(plan == nil || destination.chosen == nil || decks && deck == .known && known.chosen == nil || act.busy)
        }
        .fills($destination, kinds: [.collection], first: page.collectionId.map { PlaceKey(kind: .collection, id: $0) })
        .fills($known, kinds: [.deck], first: page.deckId.map { PlaceKey(kind: .deck, id: $0) })
        .trouble(of: act)
        .onAppear {
            name = page.deckName
            commanders = Set(leaders.prefix(1).map(\.id))
            if page.deckId != nil { (decks, deck) = (true, .known) }  // these belong with the ones that went before
        }
        .task(id: how) { await act.reading { plan = try await shell.rules.scanPlan(scans, how: how) } }
    }

    // MARK: a deck

    @ViewBuilder private var deckFields: some View {
        if !known.all(.deck).isEmpty {
            Choice(name: "Which deck", value: $deck, options: [(.new, "New deck"), (.known, "A deck you have")], wide: true).padding(.horizontal, Screen.margin)
        }
        switch deck {
        case .known: DestinationFields(destination: $known, kinds: [.deck], makes: false)
        case .new:
            HStack(alignment: .top, spacing: 14) {
                SheetField("Name") { TextField("Name", text: $name).font(.geist(16)).autocorrectionDisabled().padding(.horizontal, 16).frame(height: 44).background(Color.field, in: .capsule) }
                SheetField("Format") {
                    Menu { Picker("Format", selection: $format) { ForEach(DeckFormat.allCases, id: \.self) { Text($0.name).tag($0) } } } label: { Pill(title: format.name, icon: .down) }
                }
                .fixedSize()
            }
            .padding(.horizontal, Screen.margin)
            if led {
                VStack(alignment: .leading, spacing: 0) {
                    FieldName("Commander").padding(.horizontal, Screen.margin)
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 10) {
                            ForEach(leaders, id: \.id) { card in
                                let on = commanders.contains(card.id)
                                Button { if on { commanders.remove(card.id) } else { commanders.insert(card.id) } } label: { CardPicture(address: card.image, width: 72, name: card.name ?? "").ringed(on, width: 72) }
                                    .accessibilityAddTraits(on ? .isSelected : [])
                            }
                        }
                    }
                    .scrollIndicators(.hidden).contentMargins(.horizontal, Screen.margin, for: .scrollContent).contentMargins(.vertical, 3, for: .scrollContent).frame(height: 107)
                }
            }
        }
    }

    private func toggle(_ title: String, _ more: String?, _ on: Binding<Bool>) -> some View {
        Toggle(isOn: on.animation(.snappy(duration: 0.25))) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.geist(15, .medium))
                if let more { Text(more).font(.geist(13)).foregroundStyle(Color.quiet) }
            }
        }
        .frame(minHeight: more == nil ? 58 : 70).overlay(alignment: .top) { Hairline() }
    }

    // MARK: adding

    private var title: String {
        guard let plan else { return "Add" }
        let makes = decks && deck == .new
        if plan.adds == 0 {
            if how.owned == .move { return "Move \(Format.plural(plan.have, "card"))\(makes ? " and make the deck" : "")" }
            return decks ? makes ? "Make the deck" : "Put them in the deck" : "Clear the scans"
        }
        return "Add \(Format.plural(plan.adds, "card"))\(makes ? " and make the deck" : "")"
    }

    private func add() {
        guard let place = destination.chosen else { return }
        let into = ScansInto(collection: place.id, condition: condition, unitPriceCents: paid)
        let target: ScansDeck? = if !decks { nil } else {
            switch deck {
            case .new: ScansDeck(name: name, format: format.rawValue, commanders: led ? Array(commanders) : [])
            case .known: ScansDeck(deckId: known.chosen?.id, commanders: [])
            }
        }
        act {
            let went = try await shell.rules.acceptScans(scans, how: how, into: into, deck: target)
            navigator.added(to: place.key)
            if whole { navigator.show(.home, []) }
            let words = [went.added > 0 ? "Added \(Format.plural(went.added, "card"))" : nil, went.moved > 0 ? "\(went.added > 0 ? "moved" : "Moved") \(went.added > 0 ? "\(went.moved)" : Format.plural(went.moved, "card"))" : nil].compactMap { $0 }
            navigator.notice = Notice(text: words.isEmpty ? "The scans are cleared" : "\(words.joined(separator: " and ")) to \(place.name)", action: went.deckId.map { .openDeck($0) })
            dismiss()
            done()
        }
    }
}
