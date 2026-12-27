import SwiftUI

/// The tabs with their pages, the scanner over them, the bar over both, and the last web pages over everything.
struct RootView: View {
    let shell: Shell
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var still
    /// No card has ever been downloaded.
    @State private var empty: Bool?
    @State private var screen = Screen()

    var body: some View {
        @Bindable var navigator = shell.navigator
        ZStack {
            Color.ground.ignoresSafeArea()
            switch empty {
            case nil: EmptyView()
            case true?: WelcomeScreen()
            case false?:
                pages(navigator).accessibilityHidden(navigator.scanning)
                scanner(navigator)
                FlowBar(navigator: navigator, onScan: { navigator.scanning = true })
                NoticeBar(navigator: navigator)
            }
        }
        .background {
            Color.clear.ignoresSafeArea(.keyboard)
                .onGeometryChange(for: Screen.self) { box in
                    let edges = box.safeAreaInsets
                    return Screen(width: box.size.width, height: box.size.height + edges.top + edges.bottom, top: edges.top, bottom: edges.bottom)
                } action: { if $0.width > 0 { screen = $0 } }
        }
        .environment(\.screen, screen)
        .foregroundStyle(Color.ink)
        .font(.geist(15))
        .tint(.ember)
        .buttonStyle(Pressed())
        .environment(shell)
        .environment(navigator)
        .preferredColorScheme(.dark)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .fullScreenCover(item: $navigator.cover) { cover in
            WebCover(web: shell.web, path: cover.path) { navigator.cover = nil }
                .environment(shell).environment(navigator).environment(\.screen, screen).dynamicTypeSize(...DynamicTypeSize.xLarge)
        }
        .task(id: shell.revision) { empty = (try? await shell.rules.status()).map { $0.products == 0 } ?? empty ?? false }
        .onChange(of: phase, initial: true) {
            switch phase {
            case .active: shell.opened()
            case .background: shell.left()
            default: break  // on its way to one of these
            }
        }
    }

    /// It slides up from under the screen. The whole way: a move as far as its own height would leave what lies beside the clock in sight.
    private func scanner(_ navigator: Navigator) -> some View {
        // laid over nothing, because a view as high as the screen would push the bar out of it
        Color.clear.allowsHitTesting(false).overlay {
            ZStack {
                if navigator.scanning {
                    ScanView(model: shell.scanner).frame(width: screen.width, height: screen.height)
                        .environment(\.barKey, .scanner).dynamicTypeSize(...DynamicTypeSize.xLarge)
                        .transition(still ? AnyTransition.opacity : .offset(y: screen.height))
                }
            }
        }
        .ignoresSafeArea()
        .animation(.smooth(duration: 0.45), value: navigator.scanning)
    }

    private func pages(_ navigator: Navigator) -> some View {
        ForEach(Tab.allCases.filter(navigator.visited.contains), id: \.self) { tab in
            let shown = tab == navigator.tab
            NavigationStack(path: Binding { navigator.paths[tab] ?? [] } set: { navigator.paths[tab] = $0 }) {
                first(tab).navigationDestination(for: Route.self) { route in
                    Group {
                        switch route {
                        case .card(let id, let foil, let list): CardScreen(id: id, foil: foil, list: list)
                        case .deck(let id): DeckScreen(id: id)
                        case .cloud: CloudScreen(cloud: shell.cloud)
                        case .session(let id, _): SessionScreen(id: id, route: route)
                        case .checking(let session, let scan): CheckScreen(session: session, only: scan, route: route)
                        case .cards(let asked): CardsScreen(asked: asked, kind: .search)
                        case .place(let place): CardsScreen(asked: .of(place), kind: .place(place))
                        case .adding(let place?) where place.kind == .deck: DeckFindScreen(deck: place.id)
                        case .adding(let place): CardsScreen(asked: .all, kind: .adding(place))
                        }
                    }
                    .environment(\.barKey, BarKey.page(tab, route))
                    .id(route)  // another page in the same place starts afresh
                }
            }
            .environment(\.inFront, shown).environment(\.barKey, BarKey.first(tab))
            .opacity(shown ? 1 : 0)
            .allowsHitTesting(shown)
            .accessibilityHidden(!shown)
        }
    }

    @ViewBuilder private func first(_ tab: Tab) -> some View {
        switch tab {
        case .home: HomeScreen()
        case .cards: CardsScreen(asked: .usual, kind: .tab)
        case .decks: DecksScreen()
        case .market: MarketScreen()
        }
    }
}

/// Buttons only dim a little while you press them.
struct Pressed: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.opacity(configuration.isPressed ? 0.6 : 1) }
}

/// The page fades out under what floats at the bottom.
struct BarFade: View {
    let height: CGFloat
    var body: some View {
        LinearGradient(stops: [.init(color: .ground.opacity(0), location: 0), .init(color: .ground.opacity(0.8), location: 0.55), .init(color: .ground, location: 1)], startPoint: .top, endPoint: .bottom)
            .frame(height: height).frame(maxHeight: .infinity, alignment: .bottom).ignoresSafeArea().allowsHitTesting(false)
    }
}

extension EnvironmentValues {
    /// The page's tab is the one you see.
    @Entry var inFront = true
}
