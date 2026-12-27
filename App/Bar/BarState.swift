import SwiftUI

/// The state of the one bar over all pages. Which page is in front is up to the Navigator, which says here when that changes.
@MainActor @Observable
final class BarState {
    /// You are swiping back to the page behind; `leaving` once you let go and that goes on by itself.
    enum Swipe: Equatable {
        case dragging(Double), leaving
        var part: Double? { if case .dragging(let part) = self { part } else { nil } }
    }

    /// What each open page said its bar holds.
    private var said: [BarKey: PageBar] = [:]
    /// The keyboard is up for the search field, or should come up.
    var typing = false
    var swipe: Swipe?
    /// The last thing that changed the page in front was another tab.
    private(set) var switchedTab = false

    func look(_ key: BarKey) -> BarLook { said[key]?.look ?? BarLook(key.route) }

    func say(_ bar: PageBar, for key: BarKey) {
        said[key] = bar
        if bar.selecting != nil { typing = false }
    }

    /// The field shows it at once; the page follows.
    func typed(_ text: String, for key: BarKey) {
        if case .search(_, let filters) = said[key]?.look.middle { said[key]?.look.middle = .search(text, filters: filters) }
        said[key]?.onType(text)
    }
    func filter(_ key: BarKey) {
        typing = false
        said[key]?.onFilter()
    }
    func add(_ key: BarKey) { said[key]?.onAdd() }
    /// What the page does with the selected cards now, not what it did when their number was last said.
    func selecting(_ key: BarKey) -> Selecting? { said[key]?.selecting }

    /// Another tab came in front, or the same once more.
    func tabShown(another: Bool) { switchedTab = another }

    /// A page was opened or left. Those that aren't `open` any more are forgotten.
    func pagesChanged(open: (BarKey) -> Bool) {
        (typing, swipe, switchedTab) = (false, nil, false)
        said = said.filter { key, _ in open(key) }
    }
}

/// What the bar of a page holds. A tab's first page also has the tabs, any other one the button back.
struct BarLook: Equatable {
    enum Middle: Equatable {
        case nothing
        /// `filters`: how many are on; nil when the page has none.
        case search(String, filters: Int?)
        /// Where you are in a row of cards: "Your search", "28 of 120".
        case place(String, String)
        /// You are selecting: how many cards, and what you can do with them, by name.
        case selected(Int, [Action])

        struct Action: Equatable {
            let name: String, icon: Icon
        }

        /// Nothing when there are no other cards to go to.
        static func among(_ list: CardList?, at index: Int?) -> Self {
            guard let list, list.tiles.count > 1, let index else { return .nothing }
            return .place(list.name, "\(Format.count(index + 1)) of \(Format.count(list.tiles.count))")
        }
    }
    var middle = Middle.nothing
    /// There is a + at the right.
    var adds = false

    /// Until the page has said it itself, which is when it is built: the bar already moves then. Where this guesses wrong, it jumps.
    init(_ route: Route?) {
        switch route {
        case nil, .cloud: break
        case .card(let id, let foil, let list): (middle, adds) = (.among(list, at: list?.place(of: id, foil: foil)), true)
        case .deck: (middle, adds) = (.search("", filters: nil), true)
        case .cards(let asked): (middle, adds) = (.search(asked.q, filters: asked.active), true)
        case .place: (middle, adds) = (.search("", filters: 0), true)
        case .adding: middle = .search("", filters: 0)
        }
    }
    init(_ middle: Middle = .nothing, adds: Bool = false) { (self.middle, self.adds) = (middle, adds) }

    /// How many cards you selected; nil while you aren't selecting.
    var selected: Int? { if case .selected(let count, _) = middle { count } else { nil } }
}

/// The cards you selected on a page, and what you can do with them.
struct Selecting {
    struct Action {
        let name: String, icon: Icon, run: () -> Void
    }
    let count: Int
    let actions: [Action]
    let onAll: () -> Void, onClose: () -> Void

    var look: BarLook { BarLook(.selected(count, actions.map { .init(name: $0.name, icon: $0.icon) })) }
}

/// The bar of a page, with what its parts do.
struct PageBar {
    var look: BarLook
    var onType: (String) -> Void = { _ in }
    var onFilter: () -> Void = {}
    var onAdd: () -> Void = {}
    var selecting: Selecting?
}

/// Whose bar it is: the first page of a tab, or one on top of that.
struct BarKey: Hashable {
    let tab: Tab, route: Route?
}

/// What the bar shows at its ends, which decides how it moves from one to the next: the tabs, the way back, or the way out of selecting.
struct BarEnds: Hashable {
    let key: BarKey, selecting: Bool
    var tabs: Bool { key.route == nil && !selecting }
    /// The place of the tab, when the tabs show.
    var tab: Int? { tabs ? Tab.allCases.firstIndex(of: key.tab) : nil }
}

extension EnvironmentValues {
    @Entry var barKey = BarKey(tab: .home, route: nil)
}

extension View {
    /// What the bar holds while this page is in front. While you are selecting it holds that instead.
    func pageBar(_ look: BarLook, text: Binding<String>? = nil, onFilter: @escaping () -> Void = {}, onAdd: @escaping () -> Void = {}, selecting: Selecting? = nil) -> some View {
        modifier(Says(bar: PageBar(look: selecting?.look ?? look, onType: { text?.wrappedValue = $0 }, onFilter: onFilter, onAdd: onAdd, selecting: selecting)))
    }
}

private struct Says: ViewModifier {
    let bar: PageBar
    @Environment(\.barKey) private var key
    @Environment(Navigator.self) private var navigator

    func body(content: Content) -> some View {
        content
            .onChange(of: bar.look, initial: true) { navigator.say(bar, for: key) }
            .onAppear { navigator.say(bar, for: key) }  // when the page over it goes, that may have been the same one
    }
}
