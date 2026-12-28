import SwiftUI

/// The picture a page has behind its top.
struct Art: Equatable {
    let address: String
    var artist: String?
    /// How far down the picture the part to keep in view lies.
    var focus = 0.28

    init?(_ address: String?, artist: String? = nil, focus: Double = 0.28) {
        guard let address else { return nil }
        (self.address, self.artist, self.focus) = (address, artist, focus)
    }

    /// Arcane Encyclopedia (M19)
    static let decks = Art("https://cards.scryfall.io/art/front/0/c/0ce4702d-f65b-413e-99da-112f632a0a63.webp", artist: "Nic Klein", focus: 0.4)
}

/// A page that scrolls: art behind its top, its content, and room for the floating bar. The art scrolls along.
struct Page<Content: View>: View {
    /// While nil, the last art stays.
    var art: Art?
    /// Art without the whole card must name its artist (Scryfall's rules).
    var credit = true
    var room = Screen.barRoom
    /// When this changes, the page starts at its top again.
    var top: AnyHashable = 0
    @ViewBuilder let content: Content
    @Environment(\.screen) private var screen
    @Environment(Navigator.self) private var navigator
    @State private var place = ScrollPosition()
    @State private var scrolled = false
    @State private var visible = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.bottom, room)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(alignment: .top) {
                    // when you pull the page down, the art stays at the top of the screen
                    PageArt(art: art).visualEffect { [top = screen.top] art, box in art.offset(y: -max(top, box.frame(in: .global).minY)) }
                }
                .overlay(alignment: .topTrailing) { if credit, let art { Credit(artist: art.artist).padding(.top, 48).padding(.leading, Screen.margin).padding(.trailing, 6) } }
        }
        .scrollIndicators(.hidden)
        .scrollPosition($place)
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 8 } action: { scrolled = $1 }
        .onChange(of: top) { place.scrollTo(edge: .top) }
        .onChange(of: navigator.toTop) { if visible { withAnimation { place.scrollTo(edge: .top) } } }
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .overlay(alignment: .top) {
            // the clock needs a shade behind it once something can scroll up there
            LinearGradient(colors: [.ground.opacity(0.94), .ground.opacity(0)], startPoint: .init(x: 0.5, y: 0.35), endPoint: .bottom)
                .frame(height: screen.top + 14)
                .ignoresSafeArea(edges: .top)
                .opacity(scrolled ? 1 : 0)
                .animation(.easeOut(duration: 0.15), value: scrolled)
                .allowsHitTesting(false)
        }
        .background(Color.ground.ignoresSafeArea())
        .toolbarVisibility(.hidden, for: .navigationBar)
    }
}

/// A gradient in the art's own colour, the art fading into it, and a fine grain.
private struct PageArt: View {
    let art: Art?
    @Environment(\.screen) private var screen
    @State private var shown: Shown?

    private struct Shown: Equatable {
        let art: Art, image: UIImage, color: Color
    }

    var body: some View {
        ZStack(alignment: .top) {
            if let shown { layers(shown).id(shown.art.address).transition(.opacity) }
        }
        .frame(width: screen.width, height: Self.height, alignment: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: art) {
            guard let art, art != shown?.art, let image = try? await Pictures.image(art.address, width: screen.width) else { return }
            let color = Self.color(image)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: shown == nil ? 0.2 : 0.35)) { shown = Shown(art: art, image: image, color: color) }
        }
    }

    private static let height: CGFloat = 620, picture: CGFloat = 310

    private func layers(_ shown: Shown) -> some View {
        ZStack(alignment: .top) {
            LinearGradient(stops: [.init(color: shown.color.opacity(0.42), location: 0.15), .init(color: shown.color.opacity(0.17), location: 0.58), .init(color: shown.color.opacity(0), location: 0.95)],
                           startPoint: .top, endPoint: .bottom)
            cropped(shown)
                .opacity(0.5)
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.25), .init(color: .black.opacity(0.35), location: 0.68), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black.opacity(0.5), location: 0.35), .init(color: .black, location: 0.7)], startPoint: .leading, endPoint: .trailing))
            Image("Grain").resizable(resizingMode: .tile)
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.45), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
        }
    }

    private func cropped(_ shown: Shown) -> some View {
        let size = shown.image.size, scale = max(screen.width / size.width, Self.picture / size.height)
        let height = size.height * scale
        return Image(uiImage: shown.image).resizable()
            .frame(width: size.width * scale, height: height)
            .offset(y: (Self.picture - height) * shown.art.focus)
            .frame(width: screen.width, height: Self.picture, alignment: .top)
            .clipped()
    }

    private static func color(_ image: UIImage) -> Color {
        let side = ArtColor.side
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        pixels.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            if let picture = image.cgImage { context?.draw(picture, in: CGRect(x: 0, y: 0, width: side, height: side)) }
        }
        let strongest = ArtColor.strongest(pixels)
        return Color(red: strongest.red, green: strongest.green, blue: strongest.blue)
    }
}

/// A faint brush that says, for a few seconds, who made the art behind the page.
private struct Credit: View {
    let artist: String?
    @State private var open = false

    var body: some View {
        HStack(spacing: 0) {
            if open {
                Text("\(artist.map { "Art: \($0). " } ?? "")© Wizards of the Coast").font(.geist(13)).foregroundStyle(Color.ink).lineLimit(1).minimumScaleFactor(0.7)
                    .padding(.horizontal, 14).frame(height: 32).background(Color.floating, in: .capsule)
                    .transition(.opacity)
            }
            Button { open.toggle() } label: {
                Icon.brush.view(17, line: 1.7).foregroundStyle(Color(hex: 0xFFE2C8, opacity: open ? 1 : 0.55)).frame(width: 44, height: 44).contentShape(.rect)
            }
            .accessibilityLabel("Artist")
        }
        .animation(.easeOut(duration: 0.15), value: open)
        .task(id: open) {
            guard open, (try? await Task.sleep(for: .seconds(4))) != nil else { return }
            open = false
        }
    }
}

// MARK: the row at the top of a page

/// A page's title in the app's own letters, with what belongs beside it.
struct TitleRow<Trailing: View>: View {
    let title: String
    /// The name is yours to change: a tap on it does.
    var onRename: ((String) -> Void)?
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            if let onRename { NameField(name: title, onRename: onRename) } else {
                Text(title).besideButtons(34).lineLimit(1).minimumScaleFactor(0.6).contentTransition(.numericText())
                    .frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
            }
            trailing
        }
        .frame(height: 52)
        .padding(.horizontal, Screen.margin)
    }
}

/// A title you can type in after a tap on it. Done, or a tap somewhere else, keeps what you typed; nothing keeps the old name.
private struct NameField: View {
    let name: String
    let onRename: (String) -> Void
    /// Nil while you aren't typing.
    @State private var draft: String?
    @FocusState private var focus: Bool

    var body: some View {
        ZStack(alignment: .leading) {
            Text(draft ?? name).lineLimit(1).minimumScaleFactor(0.6).contentTransition(.numericText()).opacity(draft == nil ? 1 : 0)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading).contentShape(.rect)
                .onTapGesture { draft = name }
                .accessibilityAddTraits([.isHeader, .isButton]).accessibilityHint("Changes the name").accessibilityHidden(draft != nil)
            if draft != nil {
                TextField("Name", text: Binding { draft ?? "" } set: { draft = $0 }).focused($focus).submitLabel(.done).autocorrectionDisabled()
                    .overlay(alignment: .bottom) { Color.ember.frame(height: 2).offset(y: 2) }
                    .onAppear { focus = true }
                    .onChange(of: focus) { if !focus { keep() } }
            }
        }
        .besideButtons(34)
    }

    private func keep() {
        let typed = (draft ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        draft = nil
        if !typed.isEmpty, typed != name { onRename(typed) }
    }
}

/// "Printings (12)", with something at its end.
struct Heading<Trailing: View>: View {
    let title: String
    var count: Int?
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.grenze(24)).lineLimit(1).accessibilityAddTraits(.isHeader)
            if let count { Text(Format.count(count)).monospacedDigit().foregroundStyle(Color.quiet) }
            Spacer(minLength: 8)
            trailing
        }
        .frame(minHeight: 44)
        .padding(.horizontal, Screen.margin).padding(.top, 34).padding(.bottom, 8)
    }
}

extension Heading where Trailing == EmptyView {
    init(title: String, count: Int? = nil) { self.init(title: title, count: count) { EmptyView() } }
}

// MARK: reading what a page shows

private struct Reading<ID: Equatable>: ViewModifier {
    private struct Asked: Equatable {
        let id: ID, revision: Int, inFront: Bool
    }
    let id: ID
    let read: () async throws -> Void
    @Environment(Shell.self) private var shell
    @Environment(\.inFront) private var inFront
    @State private var last: Asked?
    @State private var problem: String?

    func body(content: Content) -> some View {
        let asked = Asked(id: id, revision: shell.revision, inFront: inFront)
        content
            .task(id: asked) {
                // a page out of sight waits, and one you come back to is still right if nothing changed
                guard inFront, asked != last else { return }
                do {
                    try await read()
                    (last, problem) = (asked, nil)
                    shell.onRead?(nil)
                } catch {
                    if !Task.isCancelled, !(error is CancellationError) {
                        problem = error.localizedDescription
                        shell.onRead?(error.localizedDescription)
                    }
                }
            }
            .overlay(alignment: .top) { if let problem { Trouble(text: problem).padding(.top, 60) } }
    }
}

extension View {
    /// Reads when the page opens, when `id` changes, and again after every change to your cards or prices.
    func reading(_ id: some Equatable, _ read: @escaping () async throws -> Void) -> some View { modifier(Reading(id: id, read: read)) }

    /// Says what went wrong with something that was asked for.
    func trouble(of act: Act) -> some View {
        alert("That didn't work", isPresented: Binding { act.trouble != nil } set: { if !$0 { act.trouble = nil } }) {} message: { Text(act.trouble ?? "") }
    }
}

/// Does what a button asks: `act { try await ... }`. What goes wrong is kept for `.trouble(of:)`.
@MainActor @Observable
final class Act {
    var trouble: String?
    private var running = 0
    /// Something is still being done, so that a button can wait for it.
    var busy: Bool { running > 0 }

    func callAsFunction(_ work: @escaping () async throws -> Void) {
        running += 1
        Task {
            await reading(work)
            running -= 1
        }
    }

    /// For what a sheet reads when it opens: nothing waits for that, and closing the sheet is no trouble.
    func reading(_ work: () async throws -> Void) async {
        do { try await work() } catch is CancellationError {} catch { trouble = error.localizedDescription }
    }
}

struct Trouble: View {
    let text: String
    var body: some View {
        Text(text).font(.geist(14)).foregroundStyle(Color.ink).padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(hex: 0x4A2A1C), in: .rect(cornerRadius: 16)).padding(.horizontal, Screen.margin)
    }
}
