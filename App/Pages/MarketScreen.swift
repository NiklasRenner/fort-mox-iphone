import SwiftUI

/// Which cards gained or lost most lately, of all there are.
struct MarketScreen: View {
    @Environment(Shell.self) private var shell
    @State private var falling = false
    @State private var asked = MoversAsked(minCents: 100, era: .modern, foil: false, limit: 50)
    @State private var movers: MoversView?
    @State private var lists: (up: CardList, down: CardList)?

    var body: some View {
        let shown = falling ? movers?.fallers : movers?.risers, list = falling ? lists?.down : lists?.up
        Page(art: shown?.first.flatMap { Art($0.card.imageArtCrop, artist: $0.card.artist) } ?? (shown?.isEmpty == true ? .decks : nil), top: asked) {
            TitleRow(title: "Market") { Choice(name: "Direction", value: $falling, options: [(false, "Rising"), (true, "Falling")]) }
            Text(movers.flatMap { $0.from.isEmpty || $0.from == $0.to ? nil : "\(Format.day($0.from, year: $0.from.prefix(4) != $0.to.prefix(4))) to \(Format.day($0.to))" } ?? " ")
                .font(.geist(14)).monospacedDigit().foregroundStyle(Color.quiet).padding(.horizontal, Screen.margin).padding(.top, 4)
            SidewaysRow(spacing: 10) {
                Choice(name: "Era", value: Binding { asked.era ?? .all } set: { asked.era = $0 }, options: [(.modern, "Modern era"), (.preModern, "Pre-modern"), (.all, "All")])
                Choice(name: "Finish", value: Binding { asked.foil ?? false } set: { asked.foil = $0 }, options: [(false, "Non-foil"), (true, "Foil")])
                Menu {
                    Picker("Lowest price", selection: $asked.minCents) { ForEach([100, 500, 2000, 5000], id: \.self) { Text("From \($0 / 100) €").tag(Int?.some($0)) } }
                } label: { Pill(title: "From \((asked.minCents ?? 0) / 100) €", icon: .down) }
            }
            .padding(.top, 14)
            if let shown, shown.isEmpty { Text("Shows up once there are prices from two different days.").foregroundStyle(Color.quiet).padding(.horizontal, Screen.margin).padding(.top, 24) }
            if let shown, let list {
                LazyVStack(spacing: 0) {
                    ForEach(Array(zip(shown, list.tiles)), id: \.1.id) { mover, tile in CardLink(tile: tile, list: list) { row(mover, tile) } }
                }
                .padding(.horizontal, Screen.margin).padding(.top, 8)
            }
        }
        .reading(asked) {
            let read = try await shell.rules.movers(asked)
            try Task.checkCancellation()
            lists = (CardList("Rising", read.risers.map(Self.tile)), CardList("Falling", read.fallers.map(Self.tile)))
            movers = read
        }
    }

    private static func tile(_ m: Mover) -> Tile {
        Tile(id: "\(m.card.idProduct)\(m.foil ? " foil" : "")", idProduct: m.card.idProduct, foil: m.foil, name: m.card.name.components(separatedBy: " // ")[0], setName: m.card.setName,
             image: m.card.imageNormal, art: m.card.imageArtCrop, artist: m.card.artist, etched: false, copies: 0, nos: [], from: false, value: m.toCents, changePct: m.changePct, line: "", total: m.toCents)
    }

    private func row(_ mover: Mover, _ tile: Tile) -> some View {
        HStack(spacing: 12) {
            ArtPicture(address: tile.art ?? tile.image, width: 62, height: 46).clipShape(.rect(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                Text(tile.name).font(.geist(15, .medium))
                Text(tile.setName ?? "").font(.geist(13)).foregroundStyle(Color.quiet)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 2) {
                Text(Format.money(mover.toCents)).font(.geist(15, .medium))
                Text("from \(Format.money(mover.fromCents))").font(.geist(13)).foregroundStyle(Color.quiet)
            }
            .fixedSize()
            ChangeText(percent: mover.changePct, size: 14, digits: 0).frame(width: 58, alignment: .trailing)
        }
        .lineLimit(1).monospacedDigit().frame(height: 68).overlay(alignment: .bottom) { Hairline() }.contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}
