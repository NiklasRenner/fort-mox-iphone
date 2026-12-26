import SwiftUI

/// What cards in a grid or table can do besides opening.
struct TileActions {
    /// The ids of the tiles you selected; nil while you aren't selecting.
    var selected: Set<String>?
    var onToggle: (Tile) -> Void
    var onHold: (Tile) -> Void
    /// Gives every card a + of its own.
    var onAdd: ((Tile) -> Void)?
}

/// Opens a card, or selects it; holding it starts selecting.
private struct Selectable: ViewModifier {
    let tile: Tile, list: CardList, actions: TileActions
    @Environment(Navigator.self) private var navigator

    func body(content: Content) -> some View {
        let selecting = actions.selected != nil, on = actions.selected?.contains(tile.id) == true
        content
            .opacity(selecting && !on && actions.selected?.isEmpty == false ? 0.5 : 1)
            .onTapGesture { if selecting { actions.onToggle(tile) } else { navigator.push(.card(tile.idProduct, foil: tile.foil, in: list)) } }
            .onLongPressGesture(minimumDuration: 0.4) { actions.onHold(tile) }
            .sensoryFeedback(.selection, trigger: on)
            .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(named: selecting ? "Open" : "Select") { if selecting { navigator.push(.card(tile.idProduct, foil: tile.foil, in: list)) } else { actions.onHold(tile) } }
    }
}

/// A card in a grid or a strip: opens it, and a card with two sides can be turned over right there.
struct CardTile: View {
    let tile: Tile, list: CardList
    let width: CGFloat
    /// Among all cards, says how many you have.
    var counts = false
    var actions: TileActions?
    @State private var turned = false

    var body: some View {
        let picture = TileView(tile: tile, width: width, counts: counts, turned: turned, selected: actions?.selected?.contains(tile.id) == true, adds: actions?.onAdd != nil)
        Group { if let actions { picture.modifier(Selectable(tile: tile, list: list, actions: actions)) } else { CardLink(tile: tile, list: list) { picture } } }
            .overlay(alignment: .bottomTrailing) { if let add = actions?.onAdd, actions?.selected == nil { RoundButton(.plus, "Add \(tile.name)") { add(tile) }.padding(.bottom, 22) } }
            .overlay(alignment: .topTrailing) {
                if tile.imageBack != nil, actions?.selected == nil {
                    // at the height of the art, so that it hides no words
                    Button { withAnimation(.easeInOut(duration: 0.45)) { turned.toggle() } } label: {
                        Icon.turn.view(17).foregroundStyle(Color.ink).frame(width: 34, height: 34).background(Color(hex: 0x1B1410, opacity: 0.85), in: .circle)
                            .frame(width: 44, height: 44).contentShape(.rect)
                    }
                    .accessibilityLabel(turned ? "Show the front" : "Show the back")
                    .padding(.top, width * 88 / 63 * 0.38 - 22)
                }
            }
    }
}

private struct TileView: View {
    let tile: Tile
    let width: CGFloat
    let counts: Bool, turned: Bool, selected: Bool, adds: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Turning(front: tile.image, back: tile.imageBack, turned: turned, name: tile.name, width: width)
                .overlay { if selected { RoundedRectangle(cornerRadius: width * 0.046 + 3).strokeBorder(Color.ink, lineWidth: 3).padding(-3) } }
                .overlay(alignment: .topLeading) { if let doubt = tile.doubt { Badge(text: doubt).padding(6) } }
                .overlay(alignment: .bottomTrailing) { if counts || tile.copies > 1, tile.copies > 0 { Badge(text: counts ? "Have \(tile.copies)" : "×\(tile.copies)").padding(6) } }
            HStack(spacing: 5) {
                Text(tile.name).font(.geist(15, .medium)).lineLimit(1)
                FoilMark(name: tile.foil ? tile.foilName ?? "Foil" : tile.foilName, etched: tile.etched)
            }
            .padding(.top, 9).padding(.trailing, adds ? 50 : 0)
            Text(tile.setName ?? " ").font(.geist(13)).foregroundStyle(Color.quiet).lineLimit(1).padding(.top, 1).padding(.trailing, adds ? 50 : 0)
            HStack {
                Text("\(tile.from ? "from " : "")\(Format.money(tile.value))").font(.geist(14, .medium)).monospacedDigit()
                Spacer(minLength: 4)
                ChangeText(percent: tile.changePct)
            }
            .lineLimit(1).padding(.top, 3)
        }
        .frame(width: width, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

struct Badge: View {
    let text: String
    var body: some View {
        Text(text).font(.geist(12, .medium)).monospacedDigit().foregroundStyle(Color.ink).padding(.horizontal, 8).frame(height: 22).background(Color(hex: 0x1B1410, opacity: 0.9), in: .capsule)
    }
}

/// A star beside the name of a foil.
struct FoilMark: View {
    let name: String?
    var etched = false
    var body: some View {
        if let name { Text(verbatim: "✦").font(.system(size: 12)).foregroundStyle(Color.foil).accessibilityLabel(name) }
    }
}

/// Opens a card of a list; you can then swipe through that list.
struct CardLink<Label: View>: View {
    let tile: Tile, list: CardList
    @ViewBuilder let label: Label
    @Environment(Navigator.self) private var navigator
    var body: some View { Button { navigator.push(.card(tile.idProduct, foil: tile.foil, in: list)) } label: { label } }
}

struct TileGrid: View {
    let list: CardList
    var counts = false
    var actions: TileActions?
    /// The end of what is there comes into sight.
    var onEnd: () -> Void = {}
    @Environment(\.screen) private var screen

    var body: some View {
        let gap: CGFloat = 14, width = ((screen.width - 2 * Screen.margin - gap) / 2).rounded(.down)
        LazyVGrid(columns: [GridItem(.fixed(width), spacing: gap, alignment: .top), GridItem(.fixed(width), alignment: .top)], alignment: .center, spacing: 26) {
            ForEach(list.tiles) { tile in
                CardTile(tile: tile, list: list, width: width, counts: counts, actions: actions)
                    .onAppear { if tile.id == list.tiles.last?.id { onEnd() } }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

struct TileTable: View {
    let list: CardList
    let actions: TileActions
    var onEnd: () -> Void = {}

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(list.tiles) { tile in
                row(tile).modifier(Selectable(tile: tile, list: list, actions: actions))
                    .background { if actions.selected?.contains(tile.id) == true { RoundedRectangle(cornerRadius: 10).fill(Color.chosen).padding(.horizontal, -8) } }
                    .overlay(alignment: .trailing) { if let add = actions.onAdd, actions.selected == nil { RoundButton(.plus, "Add \(tile.name)") { add(tile) } } }
                    .onAppear { if tile.id == list.tiles.last?.id { onEnd() } }
            }
        }
        .padding(.horizontal, Screen.margin)
    }

    private func row(_ tile: Tile) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(tile.name).font(.geist(15, .medium)).lineLimit(1)
                    FoilMark(name: tile.foil ? tile.foilName ?? "Foil" : tile.foilName)
                }
                Text(tile.line).font(.geist(13)).foregroundStyle(Color.quiet).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 2) {
                Text(Format.money(tile.total)).font(.geist(15, .medium))
                if let gain = tile.gain { Text(Format.change(cents: gain)).font(.geist(13)).foregroundStyle(Color.change(Double(gain))) } else { ChangeText(percent: tile.changePct) }
            }
            .monospacedDigit().lineLimit(1).fixedSize().padding(.trailing, actions.onAdd == nil ? 0 : 54)
        }
        .frame(height: 62)
        .overlay(alignment: .bottom) { Hairline() }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// The cards of a collection or list in one row, only their pictures.
struct TileShelf: View {
    let list: CardList
    private static let width: CGFloat = 112

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 8) {
                ForEach(list.tiles) { tile in
                    CardLink(tile: tile, list: list) {
                        CardPicture(address: tile.image, width: Self.width, name: tile.name)
                            .overlay(alignment: .bottomTrailing) { if tile.copies > 1 { Badge(text: "×\(tile.copies)").padding(4) } }
                    }
                    .accessibilityLabel(tile.name)
                }
            }
        }
        .scrollIndicators(.hidden).contentMargins(.horizontal, Screen.margin, for: .scrollContent)
        .frame(height: (Self.width * 88 / 63).rounded())
    }
}
