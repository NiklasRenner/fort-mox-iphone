import SwiftUI

/// Your collections, with what they are worth together, your lists, and scanned cards that wait for a collection.
struct HomeScreen: View {
    private enum Shown: String, CaseIterable {
        case collections, lists, cloud
    }

    @Environment(Shell.self) private var shell
    @Environment(Navigator.self) private var navigator
    @State private var home: HomeView?
    @State private var scanned: [ScannedCard] = []
    @State private var shelves: [PlaceKey: CardList] = [:]
    @AppStorage("home.shows") private var shown = Shown.collections
    /// The cards you looked at last.
    @State private var seen = CardList("Recently viewed", [])
    @State private var making = false
    @State private var at: Int?

    var body: some View {
        Page(art: home.flatMap { h in h.collections.lazy.flatMap(\.tiles).first { $0.art != nil }.flatMap { Art($0.art, artist: $0.artist) } } ?? (home == nil ? nil : .decks)) {
            HStack(spacing: 10) {
                Logo(size: 27).offset(y: -1.5)  // level with the capitals beside it
                Text("Fort Mox").besideButtons(34).accessibilityAddTraits(.isHeader)
                Spacer()
                RoundButton(.gear, "Settings") { navigator.cover = .web("/settings/data") }
            }
            .frame(height: 52).padding(.horizontal, Screen.margin)
            if let home {
                if home.cards == 0, home.lists.isEmpty, home.collections.count < 2, scanned.isEmpty { nothingYet } else { filled(home) }
                if !seen.tiles.isEmpty {
                    Heading(title: seen.name)
                    TileShelf(list: seen)
                }
                Legal()
            }
        }
        .reading(navigator.seen) {
            let read = try await shell.rules.home(), waiting = try await shell.rules.scanned().cards, looked = try await shell.rules.tiles(navigator.seen)
            shelves = Dictionary(uniqueKeysWithValues: read.collections.map { (PlaceKey(kind: .collection, id: $0.id), CardList($0.name, $0.tiles)) } + read.lists.map { (PlaceKey(kind: .list, id: $0.id), CardList($0.name, $0.tiles)) })
            if seen.tiles != looked { seen = CardList(seen.name, looked) }
            (home, scanned) = (read, waiting)
        }
        .newPlace($making, shown == .lists ? .list : .collection) { navigator.push(.place($0)) }
    }

    @ViewBuilder private func filled(_ home: HomeView) -> some View {
        let title = "\(home.collections.count > 1 ? "All collections" : home.collections.first?.name ?? "") · \(Format.plural(home.cards, "card"))"
        if scanned.isEmpty {
            let points = ChartRange.quarter.of(home.history.map { ChartPoint(day: $0.date, cents: $0.valueCents, estimated: $0.estimated) })
            let reading = at.flatMap { points.indices.contains($0) ? points[$0] : nil }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(Color.quiet)
                Text(Format.money(reading?.cents ?? home.valueCents)).font(.geist(38, .medium)).tracking(-0.8).lineLimit(1).minimumScaleFactor(0.6)
                if let reading { Text("\(Format.day(reading.day))\(reading.estimated ? " (estimated)" : "")").foregroundStyle(Color.quiet) } else if let change = home.changeCents { ThisMonth(cents: change) } else { Text(" ") }
            }
            .monospacedDigit().padding(.horizontal, Screen.margin).padding(.top, 10)
            if points.count > 1 { PriceChart(points: points, height: 118, at: $at).padding(.top, -8) }
        } else {
            PlaceWorth(title: title, cents: home.valueCents, change: home.changeCents, history: home.history).padding(.top, 10)
            WaitingScans(cards: scanned).padding(.top, 20)
        }
        UpdateLine().padding(.horizontal, Screen.margin).padding(.top, 6)
        HStack(spacing: 10) {
            Choice(name: "Show", value: $shown, options: Shown.allCases.map { ($0, $0.rawValue.capitalized) }, wide: true)
            if shown != .cloud { RoundButton(.plus, shown == .lists ? "New list" : "New collection") { making = true } }
        }
        .padding(.horizontal, Screen.margin).padding(.top, 18)
        switch shown {
        case .collections: ForEach(home.collections) { shelf($0, .collection) }
        case .lists:
            if home.lists.isEmpty { Text("No lists yet. A list holds cards you want, and doesn't count as yours.").foregroundStyle(Color.quiet).padding(.horizontal, Screen.margin).padding(.top, 26) }
            ForEach(home.lists) { shelf($0, .list) }
        case .cloud: Text("Your friends' collections will be here. That needs the backup to GitHub first, which isn't built yet.").foregroundStyle(Color.quiet).padding(.horizontal, Screen.margin).padding(.top, 26)
        }
    }

    private func shelf(_ shelf: Shelf, _ kind: PlaceKind) -> some View {
        let place = PlaceKey(kind: kind, id: shelf.id)
        return VStack(alignment: .leading, spacing: 8) {
            Button { navigator.push(.place(place)) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(shelf.name).font(.grenze(24)).lineLimit(1)
                    Text(Format.count(shelf.cards)).foregroundStyle(Color.quiet)
                    Spacer(minLength: 8)
                    Text(Format.money(shelf.valueCents)).font(.geist(15, .medium)).fixedSize()
                    if let change = shelf.changeCents { ChangeText(percent: Format.percent(from: shelf.valueCents - change, to: shelf.valueCents), size: 14) }
                }
                .monospacedDigit().frame(height: 44).contentShape(.rect)
            }
            .padding(.horizontal, Screen.margin)
            .accessibilityHint("Opens the \(kind.word)")
            if let list = shelves[place], !list.tiles.isEmpty { TileShelf(list: list) } else {
                Button { navigator.push(.place(place)) } label: { Text("No cards yet").foregroundStyle(Color.quiet).frame(height: 44).contentShape(.rect) }.padding(.horizontal, Screen.margin)
            }
        }
        .padding(.top, 18)
    }

    private var nothingYet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Your fort is empty").font(.grenze(26))
            Text("Scan your cards, import your Cardmarket orders, or open a Fort Mox file.").foregroundStyle(Color.quiet)
            UpdateLine()
            BigButton(title: "Scan cards") { navigator.cover = .scanner }.padding(.top, 8)
            HStack(spacing: 10) {
                Button { navigator.cover = .web("/settings/orders") } label: { Pill(title: "Import orders") }
                Button { navigator.cover = .web("/settings/backup") } label: { Pill(title: "Open a file") }
            }
        }
        .padding(.horizontal, Screen.margin).padding(.top, 60)
    }
}

/// Cards from the scanner that aren't in a collection yet. All go in, unless you tap one to leave it out.
private struct WaitingScans: View {
    let cards: [ScannedCard]
    @State private var out: Set<Int> = []
    @State private var adding = false
    @Environment(Navigator.self) private var navigator

    var body: some View {
        let ready = cards.filter { $0.problem == nil && !$0.reading }, chosen = ready.filter { !out.contains($0.id) }, unsure = cards.count - ready.count
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(Format.plural(cards.count, "scanned card")).font(.grenze(24)).accessibilityAddTraits(.isHeader)
                Spacer()
                if !ready.isEmpty { Text("Tap one to leave it out").font(.geist(14)).foregroundStyle(Color.quiet) }
            }
            .padding(.horizontal, Screen.margin)
            if !ready.isEmpty {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 12) {
                        ForEach(ready) { card in
                            let on = !out.contains(card.id)
                            Button { withAnimation(.snappy(duration: 0.15)) { if on { out.insert(card.id) } else { out.remove(card.id) } } } label: {
                                CardPicture(address: card.image, width: 92, name: card.name ?? "").opacity(on ? 1 : 0.4)
                                    .padding(3).overlay { if on { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.ink, lineWidth: 2) } }
                            }
                            .accessibilityLabel(card.name ?? "Card").accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                }
                .scrollIndicators(.hidden).contentMargins(.horizontal, Screen.margin - 3, for: .scrollContent).frame(height: 136)
            }
            VStack(spacing: 6) {
                if !ready.isEmpty { BigButton(title: "Put \(Format.plural(chosen.count, "card")) in a collection") { adding = true }.disabled(chosen.isEmpty) }
                if unsure > 0 {
                    Button { navigator.cover = .scanner } label: { Text("\(Format.plural(unsure, "card")) can't be added yet, look in the scanner").font(.geist(14)).foregroundStyle(Color.ember).frame(height: 44).contentShape(.rect) }
                }
            }
            .padding(.horizontal, Screen.margin)
        }
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.chosen.opacity(0.45))
        .sheet(isPresented: $adding) { AddScansSheet(scans: chosen.map(\.id)) }
    }
}

/// Which collection scanned cards go into, and what is the same for all of them. Asks about cards that look counted twice.
struct AddScansSheet: View {
    let scans: [Int]
    @State private var destination = Destination()
    @State private var paid: Int?
    @State private var repeatsToo = false
    @State private var ownedToo = false
    @State private var plan: ScanPlan?
    /// What it is without a yes to either: how many cards each question is about.
    @State private var twice = 0
    @State private var owned = 0
    @State private var busy = false
    @State private var trouble: String?
    @AppStorage("add.condition") private var condition = "NM"
    @Environment(Shell.self) private var shell
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetForm(title: "Add \(Format.plural(scans.count, "card"))", ready: plan != nil) {
            DestinationFields(destination: $destination, kinds: [.collection])
            ConditionAndPaid(condition: $condition, paid: $paid)
            if twice + owned > 0 {
                VStack(spacing: 0) {
                    if twice > 0 { question("Scanned twice in a row", "\(Format.plural(twice, "card")). Add them as extra copies?", $repeatsToo) }
                    if owned > 0 { question("You have these already", "\(Format.plural(owned, "card")). Add them as extra copies?", $ownedToo) }
                }
                .padding(.horizontal, Screen.margin)
            }
        } actions: {
            BigButton(title: title, action: add).lineLimit(1).disabled(plan == nil || destination.chosen == nil || busy)
        }
        .fills($destination, kinds: [.collection])
        .trouble($trouble)
        .task(id: [repeatsToo, ownedToo]) {
            do {
                let read = try await shell.rules.scanPlan(scans, repeatsToo: repeatsToo, ownedToo: ownedToo)
                if plan == nil { (twice, owned) = (read.remove.count, read.skip.count) }
                plan = read
            } catch { trouble = error.localizedDescription }
        }
    }

    private var title: String {
        guard let plan, let place = destination.chosen else { return "Add" }
        return plan.add.isEmpty ? "Add nothing, clear the scans" : "Add \(Format.plural(plan.add.count, "card")) to \(place.name)"
    }

    private func add() {
        guard let plan, let place = destination.chosen else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let done = try await shell.rules.acceptScans(plan.add, skip: plan.skip, remove: plan.remove, into: ScansInto(collection: place.id, condition: condition, unitPriceCents: paid))
                navigator.added(to: place.key)
                navigator.notice = Notice(text: "Added \(Format.plural(done.added, "card")) to \(place.name)")
                dismiss()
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
        .frame(minHeight: 70).overlay(alignment: .top) { Hairline() }
    }
}

/// "Getting today's prices 40%", or what went wrong.
struct UpdateLine: View {
    @Environment(Shell.self) private var shell

    var body: some View {
        switch shell.updates.state {
        case .running(let step, let part):
            HStack(spacing: 8) {
                ProgressView().controlSize(.mini).tint(.quiet)
                Text(step + (part.map { " \(Int($0 * 100))%" } ?? ""))
            }
            .font(.geist(13)).monospacedDigit().foregroundStyle(Color.quiet).padding(.top, 2)
        case .idle(let error?, _): Text(error).font(.geist(13)).foregroundStyle(Color.down).padding(.top, 2)
        case .idle: EmptyView()
        }
    }
}

/// Who the cards, pictures and prices belong to. The Fan Content Policy asks for its sentence, so one page always shows this.
struct Legal: View {
    var body: some View {
        Text("Cards and pictures from [Scryfall](https://scryfall.com), prices from Cardmarket's price guide. Fort Mox is unofficial Fan Content permitted under the Fan Content Policy. Not approved/endorsed by Wizards. Portions of the materials used are property of Wizards of the Coast. ©Wizards of the Coast LLC.")
            .font(.geist(12)).foregroundStyle(Color.quiet).padding(.horizontal, Screen.margin).padding(.top, 44)
    }
}

/// Before the first cards and prices have been fetched.
struct WelcomeScreen: View {
    @Environment(Shell.self) private var shell

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Spacer()
            Logo(size: 56).foregroundStyle(Color.ember).offset(x: -12)
            Text("Fort Mox").font(.grenze(44))
            Text("Your Magic cards, what they're worth, and your decks.").font(.geist(17))
            if case .running(let step, let part) = shell.updates.state {
                VStack(alignment: .leading, spacing: 10) {
                    Text(step + (part.map { " \(Int($0 * 100))%" } ?? "")).monospacedDigit()
                    if let part { ProgressView(value: part) } else { ProgressView() }
                    Text("Keep the app open, it takes a minute or two.").font(.geist(13)).foregroundStyle(Color.quiet)
                }
                .padding(.top, 8)
            } else {
                Text("First it needs the list of all cards and today's prices, about 100 MB.").foregroundStyle(Color.quiet)
                BigButton(title: "Get the cards") { shell.updates.start(.needed) }.padding(.top, 8)
                UpdateLine()
            }
            Spacer()
            Legal().padding(.horizontal, -Screen.margin)
        }
        .padding(Screen.margin)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.ground.ignoresSafeArea())
    }
}
