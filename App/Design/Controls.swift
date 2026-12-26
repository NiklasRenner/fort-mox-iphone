import SwiftUI

/// A round button of 44 points with an icon.
struct RoundButton: View {
    let icon: Icon, name: String
    var strong = false
    let action: () -> Void

    init(_ icon: Icon, _ name: String, strong: Bool = false, action: @escaping () -> Void) { (self.icon, self.name, self.strong, self.action) = (icon, name, strong, action) }

    var body: some View {
        Button(action: action) { RoundIcon(icon: icon, strong: strong) }.accessibilityLabel(name)
    }
}

struct RoundIcon: View {
    let icon: Icon
    var strong = false
    var body: some View {
        icon.view(21, line: 1.9).foregroundStyle(strong ? Color.onEmber : .ink).frame(width: 44, height: 44).background(strong ? Color.ember : .button, in: .circle).contentShape(.circle)
    }
}

/// A button as wide as its words.
struct Pill: View {
    let title: String
    var icon: Icon?
    var on = false, strong = false

    var body: some View {
        HStack(spacing: 6) {
            Text(title).lineLimit(1)
            if let icon { icon.view(15, line: 2) }
        }
        .font(.geist(14, strong ? .semibold : .medium))
        .foregroundStyle(strong ? Color.onEmber : .ink)
        .padding(.horizontal, 16).frame(height: 44)
        .background(strong ? Color.ember : on ? .chosen : .button, in: .capsule)
        .contentShape(.capsule)
        .fixedSize()
    }
}

/// The one thing to do on a sheet.
struct BigButton: View {
    let title: String
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Text(title).font(.geist(17, .semibold)).monospacedDigit().contentTransition(.numericText()).foregroundStyle(Color.onEmber)
                .frame(maxWidth: .infinity).frame(height: 54).background(Color.ember.opacity(enabled ? 1 : 0.4), in: .capsule).contentShape(.capsule)
        }
    }
}

/// A few choices side by side, one of them chosen.
struct Choice<Value: Hashable>: View {
    let name: String
    @Binding var value: Value
    let options: [(Value, String)]
    /// Every choice equally wide, over the whole width.
    var wide = false

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.0) { option, title in
                let on = option == value
                Button { withAnimation(.snappy(duration: 0.2)) { value = option } } label: {
                    Text(title).font(.geist(14, .medium)).monospacedDigit().lineLimit(1).foregroundStyle(Color.ink)
                        .padding(.horizontal, wide ? 4 : 13).frame(maxWidth: wide ? .infinity : nil).frame(height: 38)
                        .background(on ? Color.chosen : .clear, in: .capsule)
                        .padding(.vertical, 3).contentShape(.rect)
                }
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.horizontal, 3)
        .background(Color.field, in: .capsule)
        .fixedSize(horizontal: !wide, vertical: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
    }
}

/// A row that scrolls sideways to the edges of the screen.
struct SidewaysRow<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView(.horizontal) { HStack(spacing: spacing) { content } }
            .scrollIndicators(.hidden)
            .contentMargins(.horizontal, Screen.margin, for: .scrollContent)
            .scrollClipDisabled()
    }
}

/// Words that wrap onto more lines, like the tags of a card.
struct Wrapping: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let places = places(subviews, proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? places.map(\.maxX).max() ?? 0, height: places.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, place) in zip(subviews, places(subviews, bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.midY), anchor: .leading, proposal: ProposedViewSize(place.size))
        }
    }

    /// Everything in a line is centred on it.
    private func places(_ views: Subviews, _ width: CGFloat) -> [CGRect] {
        var out: [CGRect] = [], line: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0
        func endLine() {
            let height = line.map(\.height).max() ?? 0
            out += line.map { CGRect(x: $0.minX, y: y + (height - $0.height) / 2, width: $0.width, height: $0.height) }
            y += height + spacing
            (line, x) = ([], 0)
        }
        for view in views {
            let ideal = view.sizeThatFits(.unspecified), size = CGSize(width: min(ideal.width, width), height: ideal.height)
            if x > 0, x + size.width > width { endLine() }
            line.append(CGRect(origin: CGPoint(x: x, y: 0), size: size))
            x += size.width + spacing
        }
        endLine()
        return out
    }
}

/// A change since a while ago. The arrow says which way, so it doesn't depend on colour.
struct ChangeText: View {
    let percent: Double?
    var size: CGFloat = 13
    var digits = 1

    var body: some View {
        if let percent {
            Text(Format.change(percent, digits: digits)).font(.geist(size)).monospacedDigit().foregroundStyle(Color.change(percent)).lineLimit(1).fixedSize()
                .accessibilityLabel("\(percent < 0 ? "down" : "up") \(Format.decimal(abs(percent), digits)) percent")
        }
    }
}

struct Hairline: View {
    var body: some View { Color.hairline.frame(height: 1) }
}

/// A name above a number.
struct Fact: View {
    let name: String
    let value: Text

    init(_ name: String, _ value: Text) { (self.name, self.value) = (name, value) }
    init(_ name: String, _ value: String) { self.init(name, Text(value)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.geist(13)).foregroundStyle(Color.quiet)
            value.font(.geist(17, .medium)).monospacedDigit()
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .accessibilityElement(children: .combine)
    }
}

/// The search field and its glass, as it floats above the bar.
struct FieldLook: ViewModifier {
    var height: CGFloat = 52
    func body(content: Content) -> some View {
        content.frame(height: height).background { Capsule().fill(Color.floating).strokeBorder(Color.hairline).shadow(color: .black.opacity(0.45), radius: 12, y: 8) }
    }
}

struct SearchField: View {
    @Binding var text: String
    var hint = "Search"
    var focus: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 10) {
            Icon.search.view(20).foregroundStyle(Color.quiet)
            TextField(hint, text: $text, prompt: Text(hint).foregroundStyle(Color.quiet))
                .font(.geist(16)).focused(focus).submitLabel(.search).autocorrectionDisabled().textInputAutocapitalization(.never)
            if !text.isEmpty {
                Button { text = "" } label: { Icon.close.view(16, line: 2).foregroundStyle(Color.quiet).frame(width: 40, height: 44).contentShape(.rect) }
                    .accessibilityLabel("Clear the search").padding(.trailing, -12)
            }
        }
        .padding(.horizontal, 18)
    }
}

extension View {
    /// How the app's sheets look.
    func sheetLook(_ detents: Set<PresentationDetent> = [.large]) -> some View {
        presentationDetents(detents).presentationBackground(Color.sheet).presentationCornerRadius(28).presentationDragIndicator(.visible)
            .foregroundStyle(Color.ink).font(.geist(15)).tint(.ember).preferredColorScheme(.dark)
    }
}

/// Fields that scroll if they must, and what to do with them underneath. The sheet is no higher than that.
struct SheetForm<Fields: View, Actions: View>: View {
    var title: String?
    /// Everything is there: until then the height says nothing.
    var ready = true
    @ViewBuilder let fields: Fields
    @ViewBuilder let actions: Actions
    @State private var height: CGFloat = 0
    @Environment(\.screen) private var screen

    var body: some View {
        VStack(spacing: 0) {
            if let title { SheetTitle(title: title) {} }
            ScrollView {
                VStack(alignment: .leading, spacing: Screen.fieldGap) { fields }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, title == nil ? 26 : 4).padding(.bottom, 12)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            }
            .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize).scrollDismissesKeyboard(.interactively)
            actions.frame(height: 54).padding(.horizontal, Screen.margin).padding(.vertical, 10)
        }
        .sheetLook([.height((ready ? height : 340) + (title == nil ? 0 : 76) + 74 + screen.bottom)])
    }
}

/// A field of a sheet, under a small word that says what it is.
struct SheetField<Content: View>: View {
    let name: String
    @ViewBuilder let content: Content

    init(_ name: String, @ViewBuilder content: () -> Content) { (self.name, self.content) = (name, content()) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            FieldName(name)
            content
        }
    }
}

struct FieldName: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View { Text(name).font(.geist(13)).foregroundStyle(Color.quiet).padding(.bottom, 8).accessibilityAddTraits(.isHeader) }
}

extension View {
    /// The line around the card that is chosen, just outside it, so that it shows on every colour of border.
    func ringed(_ on: Bool, width: CGFloat) -> some View {
        overlay { if on { RoundedRectangle(cornerRadius: width * 0.046 + 3).strokeBorder(Color.ink, lineWidth: 2).padding(-3) } }
    }
}

/// How many: 1 and up.
struct Amount: View {
    @Binding var value: Int

    var body: some View {
        HStack(spacing: 0) {
            Button { value -= 1 } label: { Text(verbatim: "−").font(.geist(20)).frame(width: 46, height: 44).contentShape(.rect) }.disabled(value <= 1).opacity(value <= 1 ? 0.4 : 1).accessibilityLabel("One fewer")
            Text("\(value)").font(.geist(16, .medium)).monospacedDigit().frame(minWidth: 40)
            Button { value += 1 } label: { Text(verbatim: "+").font(.geist(20)).frame(width: 46, height: 44).contentShape(.rect) }.disabled(value >= 999).accessibilityLabel("One more")
        }
        .background(Color.field, in: .capsule)
    }
}

/// The title of a sheet, with buttons beside it.
struct SheetTitle<Trailing: View>: View {
    let title: String
    @ViewBuilder let trailing: Trailing
    var body: some View {
        HStack(spacing: 8) {
            Text(title).besideButtons(26).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
            trailing
        }
        .frame(height: 66).padding(.horizontal, Screen.margin).padding(.top, 10)
    }
}
