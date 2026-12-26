import SwiftUI

struct HomeScreen: View {
    @Environment(Shell.self) private var shell
    @Environment(Navigator.self) private var navigator
    @State private var home: HomeView?
    @State private var strips: [Strip] = []
    @AppStorage("home.range") private var range = ChartRange.all
    @State private var at: Int?

    private struct Strip: Identifiable {
        let id: String, list: CardList, all: CardsAsked
    }

    var body: some View {
        Page(art: home.flatMap { h in (h.recent.first { $0.art != nil } ?? h.rising.first).flatMap { Art($0.art, artist: $0.artist) } } ?? (home == nil ? nil : .decks)) {
            HStack(spacing: 10) {
                Logo(size: 27)
                Text("Fort Mox").besideButtons(34).accessibilityAddTraits(.isHeader)
                Spacer()
                RoundButton(.gear, "Settings") { navigator.cover = .web("/settings/data") }
            }
            .frame(height: 52).padding(.horizontal, Screen.margin)
            if let home {
                if home.cards == 0 { nothingYet } else { filled(home) }
                Legal()
            }
        }
        .reading(0) {
            let read = try await shell.rules.home()
            func all(_ sort: CardsSort, reversed: Bool = false) -> CardsAsked {
                var asked = CardsAsked.usual
                (asked.sort, asked.reversed) = (sort, reversed)
                return asked
            }
            let since = read.since.map { " since \(Format.day($0, year: false))" } ?? ""
            strips = [Strip(id: "Recently added", list: CardList("Recently added", read.recent), all: all(.added)),
                      Strip(id: "Rising\(since)", list: CardList("Rising\(since)", read.rising), all: all(.change)),
                      Strip(id: "Falling\(since)", list: CardList("Falling\(since)", read.falling), all: all(.change, reversed: true))]
            home = read
        }
    }

    @ViewBuilder private func filled(_ home: HomeView) -> some View {
        let points = range.of(home.history.map { ChartPoint(day: $0.date, cents: $0.valueCents, estimated: $0.estimated) })
        let reading = at.flatMap { points.indices.contains($0) ? points[$0] : nil }
        VStack(alignment: .leading, spacing: 4) {
            Text("Your collection").foregroundStyle(Color.quiet)
            Text(Format.money(reading?.cents ?? home.valueCents)).font(.geist(48, .medium)).tracking(-1).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            Group {
                if let reading { Text("\(Format.day(reading.day))\(reading.estimated ? " (estimated)" : "")").foregroundStyle(Color.quiet) } else if let change = home.changeCents, let since = home.since {
                    Text("\(Text(Format.change(cents: change)).foregroundStyle(Color.change(Double(change)))) since \(Format.day(since, year: false))").foregroundStyle(Color.quiet)
                } else { Text("\(Format.plural(home.cards, "card"))").foregroundStyle(Color.quiet) }
            }
            .font(.geist(16)).monospacedDigit()
            UpdateLine()
        }
        .padding(.horizontal, Screen.margin).padding(.top, 14)
        if points.count > 1 {
            PriceChart(points: points, at: $at).padding(.top, 22)
            RangePicker(range: $range)
        }
        HStack(alignment: .top) {
            Fact("Cards", Format.count(home.cards)).frame(maxWidth: .infinity, alignment: .leading)
            if home.paidCents > 0 {
                Fact("Paid", Format.money(home.paidCents)).frame(maxWidth: .infinity, alignment: .leading)
                Fact("Gain", Text(Format.change(cents: home.gainCents)).foregroundStyle(Color.change(Double(home.gainCents)))).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, Screen.margin).padding(.top, 20)
        ForEach(strips) { strip in
            if !strip.list.tiles.isEmpty {
                Heading(title: strip.id) {
                    Button { navigator.push(.cards(strip.all)) } label: { Text("See all").font(.geist(14)).foregroundStyle(Color.ember).frame(height: 44).contentShape(.rect) }
                        .accessibilityLabel("See all, \(strip.id)")
                }
                TileStrip(list: strip.list)
            }
        }
    }

    private var nothingYet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Your fort is empty").font(.grenze(28))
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
        case .idle(let error?): Text(error).font(.geist(13)).foregroundStyle(Color.down).padding(.top, 2)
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
