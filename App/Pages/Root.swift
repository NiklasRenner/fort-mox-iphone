import SwiftUI

/// The tabs with their pages, the bar over them, and what lies over everything: the scanner and the last web pages.
struct RootView: View {
    let shell: Shell
    @Environment(\.scenePhase) private var phase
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
                pages(navigator)
                FlowBar(navigator: navigator, onScan: { navigator.cover = .scanner })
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
            Group {
                switch cover {
                case .scanner: ScanView(model: shell.scanner)
                case .web(let path): WebCover(shell: shell, navigator: navigator, path: path)
                }
            }
            .environment(shell).environment(navigator).environment(\.screen, screen).dynamicTypeSize(...DynamicTypeSize.xLarge)
        }
        .task(id: shell.revision) { empty = (try? await shell.rules.status()).map { $0.products == 0 } ?? empty ?? false }
        .onChange(of: phase, initial: true) { if phase == .active { shell.opened() } }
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
                        case .cards(let asked): CardsScreen(asked: asked, kind: .search)
                        case .place(let place): CardsScreen(asked: .of(place), kind: .place(place))
                        case .adding(let place?) where place.kind == .deck: DeckFindScreen(deck: place.id)
                        case .adding(let place): CardsScreen(asked: .all, kind: .adding(place))
                        }
                    }
                    .environment(\.barKey, BarKey(tab: tab, route: route))
                    .id(route)  // another page in the same place starts afresh
                }
            }
            .environment(\.inFront, shown).environment(\.barKey, BarKey(tab: tab, route: nil))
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

/// The pages that aren't native yet: settings, and adding scans to a deck.
private struct WebCover: View {
    let shell: Shell, navigator: Navigator, path: String

    var body: some View {
        WebScreen(shell: shell)
            .ignoresSafeArea()
            .overlay(alignment: .topTrailing) { RoundButton(.close, "Close") { navigator.cover = nil }.padding(.trailing, Screen.margin).padding(.top, 4) }
            .background(Color.ground.ignoresSafeArea())
            .foregroundStyle(Color.ink)
            .preferredColorScheme(.dark)
            // these two say through their results that they closed
            .fileMover(isPresented: Binding { backupToSave != nil } set: { _ in }, file: backupToSave) { result in
                shell.fileWindowClosed((try? result.get()).map { [$0] } ?? [])
            } onCancellation: { shell.fileWindowClosed([]) }
            .background {
                Color.clear.fileImporter(isPresented: Binding { if case .choosing = shell.window { true } else { false } } set: { _ in }, allowedContentTypes: [.item], allowsMultipleSelection: choosesSeveral) { result in
                    shell.fileWindowClosed((try? result.get()) ?? [])
                } onCancellation: { shell.fileWindowClosed([]) }
            }
            .onAppear { shell.showWeb(path) }
            .onDisappear { shell.fileWindowClosed([]) }
    }

    private var choosesSeveral: Bool { if case .choosing(let several, _) = shell.window { several } else { false } }
    private var backupToSave: URL? { if case .saving(let file, _) = shell.window { file.url } else { nil } }
}

extension EnvironmentValues {
    /// The page's tab is the one you see.
    @Entry var inFront = true
}
