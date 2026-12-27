import SwiftUI

/// Your collections, with what they are worth together, your lists, and scanned cards that wait for a collection.
struct HomeScreen: View {
    private enum Shown: String, CaseIterable {
        case collections, lists, cloud
    }
    private struct Asked: Equatable {
        let seen: [CardSeen], scans: Int
    }

    @Environment(Shell.self) private var shell
    @Environment(Navigator.self) private var navigator
    @State private var home: HomeView?
    @State private var scanned: Scanned?
    @State private var shelves: [PlaceKey: CardList] = [:]
    @AppStorage("home.shows") private var shown = Shown.collections
    /// The cards you looked at last.
    @State private var seen = CardList("Recently viewed", [])
    @State private var making = false
    @State private var at: Int?

    private var waiting: Scanned? { scanned.flatMap { $0.count > 0 ? $0 : nil } }

    var body: some View {
        Page(art: home.flatMap { h in h.collections.lazy.flatMap(\.tiles).first { $0.art != nil }.flatMap { Art($0.art, artist: $0.artist) } } ?? (home == nil ? nil : .decks)) {
            HStack(spacing: 10) {
                Logo(size: 27).offset(y: -1.5)  // level with the capitals beside it
                Text("Fort Mox").besideButtons(34).accessibilityAddTraits(.isHeader)
                Spacer()
                RoundButton(.gear, "Settings") { navigator.cover = WebPage(path: "/settings/data") }
            }
            .frame(height: 52).padding(.horizontal, Screen.margin)
            if let home {
                if home.cards == 0, home.lists.isEmpty, home.collections.count < 2, waiting == nil { nothingYet } else { filled(home) }
                if !seen.tiles.isEmpty {
                    Heading(title: seen.name)
                    TileShelf(list: seen)
                }
                Legal()
            }
        }
        .reading(Asked(seen: navigator.seen, scans: shell.scanner.changes)) {
            let read = try await shell.rules.home(), scanned = try await shell.rules.scanned(), looked = try await shell.rules.tiles(navigator.seen)
            let places = read.collections.map { ($0, PlaceKey(kind: .collection, id: $0.id)) } + read.lists.map { ($0, PlaceKey(kind: .list, id: $0.id)) }
            shelves = Dictionary(uniqueKeysWithValues: places.map { ($1, CardList($0, of: $1)) })
            if seen.tiles != looked { seen = CardList(seen.name, looked) }
            (home, self.scanned) = (read, scanned)
        }
        .newPlace($making, shown == .lists ? .list : .collection) { navigator.push(.place($0)) }
    }

    @ViewBuilder private func filled(_ home: HomeView) -> some View {
        let title = "\(home.collections.count > 1 ? "All collections" : home.collections.first?.name ?? "") · \(Format.plural(home.cards, "card"))"
        if waiting == nil {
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
            if let waiting { WaitingSessions(scanned: waiting).padding(.top, 20) }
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
        case .cloud:
            CloudRow(cloud: shell.cloud).padding(.top, 18)
            Text("Your friends' collections will be here later.").foregroundStyle(Color.quiet).padding(.horizontal, Screen.margin).padding(.top, 14)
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
            BigButton(title: "Scan cards") { navigator.scanning = true }.padding(.top, 8)
            HStack(spacing: 10) {
                Button { navigator.cover = WebPage(path: "/settings/orders") } label: { Pill(title: "Import orders") }
                Button { navigator.cover = WebPage(path: "/settings/backup") } label: { Pill(title: "Open a file") }
            }
        }
        .padding(.horizontal, Screen.margin).padding(.top, 60)
    }
}

/// "Getting today's prices 40%", or what went wrong.
struct UpdateLine: View {
    @Environment(Shell.self) private var shell

    var body: some View {
        switch shell.updates.state {
        case .running:
            HStack(spacing: 8) {
                ProgressView().controlSize(.mini).tint(.quiet)
                Text(shell.updates.state.words ?? "")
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
            if case .running(_, let part) = shell.updates.state {
                VStack(alignment: .leading, spacing: 10) {
                    Text(shell.updates.state.words ?? "").monospacedDigit()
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
