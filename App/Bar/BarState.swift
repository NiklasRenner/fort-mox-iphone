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
    /// The page whose search field has the keyboard, or should get it. A field can still say something after its page has gone:
    /// without the page, the bar would then make room for a field that isn't there.
    private(set) var typingIn: BarKey?
    var swipe: Swipe?
    /// The last thing that changed the page in front was another tab.
    private(set) var switchedTab = false

    func look(_ key: BarKey) -> BarLook { said[key]?.look ?? BarLook(key) }

    func say(_ bar: PageBar, for key: BarKey) {
        said[key] = bar
        if bar.selecting != nil { endTyping() }
    }

    func typing(_ now: Bool, in key: BarKey) { if now { typingIn = key } else if typingIn == key { typingIn = nil } }
    func endTyping() { typingIn = nil }

    /// The field shows it at once; the page follows.
    func typed(_ text: String, for key: BarKey) {
        if case .search(_, let filters) = said[key]?.look.middle { said[key]?.look.middle = .search(text, filters: filters) }
        said[key]?.onType(text)
    }
    /// Clears the search: the words and the filters are one.
    func clear(_ key: BarKey) {
        if case .search = said[key]?.look.middle { said[key]?.look.middle = .search("", filters: 0) }
        said[key]?.onClear()
    }
    func sort(_ key: BarKey, _ sorting: Sorting) { said[key]?.onSort(sorting) }
    /// Opens or closes the window with the filters.
    func filter(_ key: BarKey) {
        endTyping()
        said[key]?.onFilter()
    }
    func add(_ key: BarKey) { said[key]?.onAdd() }
    func tapped(_ key: BarKey) { said[key]?.onTap() }
    /// What the page does with the selected cards now, not what it did when their number was last said.
    func selecting(_ key: BarKey) -> Selecting? { said[key]?.selecting }

    /// Another tab came in front, or the same once more.
    func tabShown(another: Bool) { switchedTab = another }

    /// A page or the scanner was opened or left. Those that aren't `open` any more are forgotten.
    func pagesChanged(open: (BarKey) -> Bool) {
        (typingIn, swipe, switchedTab) = (nil, nil, false)
        said = said.filter { key, _ in open(key) }
    }
}

/// What the bar of a page holds. A tab's first page also has the tabs, any other one the button back.
struct BarLook: Equatable {
    enum Middle: Equatable {
        case nothing
        /// `filters`: how many are on; nil where there are none to set.
        case search(String, filters: Int?)
        /// The window with the filters is open. `inner`: at a page of its own, for one filter. `count`: how many cards they leave.
        case filters(Sorting, count: Int?, inner: Bool)
        /// Where you are in a row of cards: "Your search", "28 of 120".
        case place(String, String)
        /// You are selecting: how many cards, and what you can do with them, by name.
        case selected(Int, [Action])
        /// `count`: how many cards are scanned and not added yet.
        case scanner(Scanning, count: Int)
        /// The page of a scan session. `ready`: how many of its cards can be added.
        case session(ready: Int)

        struct Action: Equatable {
            let name: String, icon: Icon
        }

        /// Nothing when there are no other cards to go to.
        static func among(_ list: CardList?, at index: Int?) -> Self {
            guard let list, list.count > 1, let index else { return .nothing }
            return .place(list.name, "\(Format.count(index + 1)) of \(Format.count(list.count))")
        }
    }
    /// The round button at the right.
    enum Right: Equatable { case nothing, add, next }
    var middle = Middle.nothing
    var right = Right.nothing

    init(_ key: BarKey) {
        switch key {
        case .first: self.init()
        case .page(_, let route): self.init(route)
        case .scanner: self.init(.scanner(.hint(""), count: 0))
        }
    }
    /// Until the page has said it itself, which is when it is built: the bar already moves then. Where this guesses wrong, it jumps.
    private init(_ route: Route) {
        switch route {
        case .cloud: break
        case .card(let id, let foil, let list): (middle, right) = (.among(list, at: list?.place(of: id, foil: foil)), .add)
        case .deck: right = .add
        case .cards(let asked): (middle, right) = (.search(asked.q, filters: asked.active), .add)
        case .place: (middle, right) = (.search("", filters: 0), .add)
        case .adding: middle = .search("", filters: 0)
        case .session(_, let ready): middle = .session(ready: ready)
        case .checking(_, let scan): (middle, right) = (.search("", filters: nil), scan == nil ? .next : .nothing)
        }
    }
    init(_ middle: Middle = .nothing, right: Right = .nothing) { (self.middle, self.right) = (middle, right) }

    /// How many cards you selected; nil while you aren't selecting.
    var selected: Int? { if case .selected(let count, _) = middle { count } else { nil } }
    var searches: Bool { if case .search = middle { true } else { false } }
    /// The window with the filters is open.
    var filtering: Bool { if case .filters = middle { true } else { false } }
    /// How many scanned cards the button at the right adds; nil where it does something else.
    var ready: Int? {
        switch middle {
        case .scanner(_, let count): count
        case .session(let ready): ready
        case .nothing, .search, .filters, .place, .selected: nil
        }
    }
}

/// The order of the cards of a page, and how they look.
struct Sorting: Equatable {
    var sort: CardsSort
    /// The other way round than usual.
    var turned: Bool
    /// Those there are.
    let sorts: [CardsSort]
    /// Nil where the page has no choice of it.
    var everyPrinting: Bool?, table: Bool?
}

/// What the scanner says in the bar.
enum Scanning: Equatable {
    /// Nothing is scanned yet: what to do.
    case hint(String)
    /// The last card, with its photo until it is known.
    case latest(ScannedCard, photo: CGImage?)
    /// The cards of this session are listed above the bar.
    case list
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
    var onClear: () -> Void = {}
    var onSort: (Sorting) -> Void = { _ in }
    var onAdd: () -> Void = {}
    /// The middle, where that is a button by itself.
    var onTap: () -> Void = {}
    var selecting: Selecting?
}

/// Whose bar it is.
enum BarKey: Hashable {
    /// The first page of a tab.
    case first(Tab)
    /// One on top of that.
    case page(Tab, Route)
    /// The scanner, which lies over all pages.
    case scanner

    init(_ tab: Tab, _ route: Route?) { self = route.map { .page(tab, $0) } ?? .first(tab) }
}

/// What the bar shows at its ends, which decides how it moves from one to the next: the tabs, the way back, or a × to end selecting or scanning.
struct BarEnds: Hashable {
    let key: BarKey, selecting: Bool
    /// The place of the tab, when the tabs show.
    var tab: Int? { if case .first(let tab) = key, !selecting { Tab.allCases.firstIndex(of: tab) } else { nil } }
    var tabs: Bool { tab != nil }
    var closes: Bool { selecting || key == .scanner }
}

extension EnvironmentValues {
    @Entry var barKey = BarKey.first(.home)
}

extension View {
    /// What the bar holds while this page is in front. While you are selecting it holds that instead.
    func pageBar(_ look: BarLook, text: Binding<String>? = nil, onFilter: @escaping () -> Void = {}, onClear: @escaping () -> Void = {}, onSort: @escaping (Sorting) -> Void = { _ in }, onAdd: @escaping () -> Void = {}, onTap: @escaping () -> Void = {}, selecting: Selecting? = nil) -> some View {
        modifier(Says(bar: PageBar(look: selecting?.look ?? look, onType: { text?.wrappedValue = $0 }, onFilter: onFilter, onClear: onClear, onSort: onSort, onAdd: onAdd, onTap: onTap, selecting: selecting)))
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
