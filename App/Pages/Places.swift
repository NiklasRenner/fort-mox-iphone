import SwiftUI

extension PlaceKind {
    /// "collection", "list" or "deck"
    var word: String { rawValue }
}

extension Place {
    var key: PlaceKey { PlaceKey(kind: kind, id: id) }
}

/// Where cards will go: a kind of place, and which one of that kind.
struct Destination {
    var kind = PlaceKind.collection
    private(set) var places: [Place] = []
    private var which: [PlaceKind: Int] = [:]

    var chosen: Place? { places.first { $0.kind == kind && $0.id == which[kind] } }
    func all(_ kind: PlaceKind) -> [Place] { places.filter { $0.kind == kind } }
    mutating func choose(_ place: PlaceKey) { (kind, which[place.kind]) = (place.kind, place.id) }

    /// `first` is where cards go unless you say otherwise.
    mutating func fill(_ all: [Place], first: PlaceKey?, kinds: [PlaceKind]) {
        if places.isEmpty, let first, kinds.contains(first.kind), all.contains(where: { $0.key == first }) { choose(first) }
        if !kinds.contains(kind) { kind = kinds[0] }
        places = all
        for kind in kinds where !all.contains(where: { $0.kind == kind && $0.id == which[kind] }) { which[kind] = all.first { $0.kind == kind }?.id }
    }
}

/// "Collection, List, Deck", and under it which one, with a + for a new one.
struct DestinationFields: View {
    @Binding var destination: Destination
    var kinds = PlaceKind.allCases
    /// There is a + for a new one.
    var makes = true
    @State private var making = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if kinds.count > 1 {
                Choice(name: "Where", value: $destination.kind, options: kinds.map { ($0, $0.word.capitalized) }, wide: true).padding(.horizontal, Screen.margin).padding(.bottom, Screen.fieldGap)
            }
            FieldName("Which \(destination.kind.word)").padding(.horizontal, Screen.margin)
            HStack(spacing: 8) {
                ScrollViewReader { reader in
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(destination.all(destination.kind), id: \.key) { place in
                                let on = place.id == destination.chosen?.id
                                Button { destination.choose(place.key) } label: { Pill(title: place.name, on: on) }.id(place.key).accessibilityAddTraits(on ? .isSelected : [])
                            }
                            if destination.all(destination.kind).isEmpty { Text("None yet").foregroundStyle(Color.quiet).frame(height: 44) }
                        }
                    }
                    .scrollIndicators(.hidden).contentMargins(.leading, Screen.margin, for: .scrollContent)
                    .onChange(of: destination.chosen?.key, initial: true) { if let key = destination.chosen?.key { reader.scrollTo(key) } }
                }
                if makes { RoundButton(.plus, "New \(destination.kind.word)") { making = true }.padding(.trailing, Screen.margin) }
            }
        }
        .newPlace($making, destination.kind) { destination.choose($0) }
    }
}

private struct FillDestination: ViewModifier {
    @Binding var destination: Destination
    let kinds: [PlaceKind], first: PlaceKey?
    @State private var act = Act()
    @Environment(Shell.self) private var shell
    @Environment(Navigator.self) private var navigator

    func body(content: Content) -> some View {
        content
            .task(id: shell.revision) {
                await act.reading { destination.fill(try await shell.rules.places(), first: first ?? navigator.target, kinds: kinds) }
            }
            .trouble(of: act)
    }
}

extension View {
    /// Reads the places there are. Unless you say what comes `first`, that is the one you came from, or used last.
    func fills(_ destination: Binding<Destination>, kinds: [PlaceKind], first: PlaceKey? = nil) -> some View { modifier(FillDestination(destination: destination, kinds: kinds, first: first)) }
}

private struct NewPlace: ViewModifier {
    @Binding var asking: Bool
    let kind: PlaceKind
    let made: (PlaceKey) -> Void
    @State private var name = ""
    @State private var act = Act()
    @Environment(Shell.self) private var shell

    func body(content: Content) -> some View {
        content
            .alert("New \(kind.word)", isPresented: $asking) {
                TextField("Name", text: $name)
                Button("Cancel", role: .cancel) {}
                Button("Create") { act { made(PlaceKey(kind: kind, id: try await shell.rules.makePlace(kind, name: name).id)) } }
            }
            .onChange(of: asking) { if asking { name = "" } }
            .trouble(of: act)
    }
}

extension View {
    /// Asks for the name of a new collection, list or deck.
    func newPlace(_ asking: Binding<Bool>, _ kind: PlaceKind, made: @escaping (PlaceKey) -> Void) -> some View { modifier(NewPlace(asking: asking, kind: kind, made: made)) }
}

/// A new name being typed for something that has one.
struct Naming {
    var asking = false
    var name = ""
    init() {}
    init(from now: String) { (asking, name) = (true, now) }
}

extension View {
    func renames(_ title: String, _ naming: Binding<Naming>, save: @escaping (String) -> Void) -> some View {
        alert(title, isPresented: naming.asking) {
            TextField("Name", text: naming.name)
            Button("Cancel", role: .cancel) {}
            Button("Save") { save(naming.wrappedValue.name) }
        }
    }
}

/// Picks one collection: to move cards to, or for those of one you delete.
struct CollectionSheet: View {
    let title: String
    /// The one that can't be picked.
    var except: Int?
    let pick: (Place) -> Void
    @State private var places: [Place]?
    @State private var making = false
    @State private var act = Act()
    @Environment(Shell.self) private var shell
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            SheetTitle(title: title) { RoundButton(.plus, "New collection") { making = true } }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach((places ?? []).filter { $0.kind == .collection && $0.id != except }, id: \.key) { place in
                        Button {
                            dismiss()
                            pick(place)
                        } label: {
                            HStack {
                                Text(place.name).font(.geist(16, .medium)).lineLimit(1)
                                Spacer()
                                Text(Format.plural(place.cards, "card")).foregroundStyle(Color.quiet).monospacedDigit()
                            }
                            .frame(height: 60).overlay(alignment: .bottom) { Hairline() }.contentShape(.rect)
                        }
                    }
                }
                .padding(.horizontal, Screen.margin)
            }
        }
        .sheetLook([.medium, .large])
        .task(id: shell.revision) { await act.reading { places = try await shell.rules.places() } }
        .newPlace($making, .collection) { _ in }
        .trouble(of: act)
    }
}

/// The art behind the page of a collection or list: that of one of its cards.
struct CoverSheet: View {
    let place: PlaceKey, tiles: [Tile]
    @State private var act = Act()
    @Environment(Shell.self) private var shell
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            SheetTitle(title: "Choose a cover") {}
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                    ForEach(tiles.filter { $0.art != nil }) { tile in
                        Button {
                            act {
                                try await shell.rules.coverPlace(place.kind, id: place.id, idProduct: tile.idProduct)
                                dismiss()
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Color.button.frame(height: 124).overlay { GeometryReader { box in ArtPicture(address: tile.art, width: box.size.width, height: box.size.height) } }.clipShape(.rect(cornerRadius: 10))
                                Text(tile.artist ?? tile.name).font(.geist(12)).foregroundStyle(Color.quiet).lineLimit(1)
                            }
                        }
                        .accessibilityLabel(tile.name)
                    }
                }
                .padding(.horizontal, Screen.margin).padding(.bottom, 24)
            }
        }
        .sheetLook()
        .trouble(of: act)
    }
}
