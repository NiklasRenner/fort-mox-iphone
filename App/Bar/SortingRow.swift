import SwiftUI

/// The order of the cards and how they look, in the bar while the window with the filters is open.
struct SortingRow: View {
    let sorting: Sorting
    let onChange: (Sorting) -> Void

    private func change(_ change: (inout Sorting) -> Void) {
        var new = sorting
        change(&new)
        onChange(new)
    }

    var body: some View {
        let sort = sorting.sort, turned = sorting.turned
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                Menu {
                    // another order starts in its usual way
                    Picker("Sort by", selection: Binding { sort } set: { chosen in if chosen != sort { change { ($0.sort, $0.turned) = (chosen, false) } } }) { ForEach(sorting.sorts, id: \.self) { Text($0.name).tag($0) } }
                } label: {
                    // as wide as the longest of all, so that nothing moves when you choose another
                    ZStack(alignment: .leading) {
                        ForEach(CardsSort.allCases, id: \.self) { Text($0.short).opacity($0 == sort ? 1 : 0).accessibilityHidden(true) }
                    }
                    .font(.geist(14, .medium)).lineLimit(1).fixedSize().padding(.leading, 15).padding(.trailing, 5).frame(height: 46).contentShape(.rect)
                }
                    .menuOrder(.fixed).accessibilityLabel("Sort by").accessibilityValue(sort.name)
                Button { change { $0.turned.toggle() } } label: {
                    Icon.arrow.view(17, line: 2).rotationEffect(.degrees(turned ? 180 : 0)).frame(width: 32, height: 32).background(turned ? Color.chosen : .ink.opacity(0.12), in: .circle)
                        .frame(width: 40, height: 46).contentShape(.rect)
                }
                .animation(.snappy(duration: 0.2), value: turned)
                .accessibilityLabel("Turn the order round").accessibilityAddTraits(turned ? .isSelected : [])
            }
            .background { Capsule().fill(Color.button).frame(height: 38) }
            Spacer(minLength: 4)
            if let every = sorting.everyPrinting {
                choice("Cards", on: !every) { change { $0.everyPrinting = false } }
                choice("Printings", on: every) { change { $0.everyPrinting = true } }
            }
            if let table = sorting.table {
                if sorting.everyPrinting != nil { Color.hairline.frame(width: 1, height: 22).padding(.horizontal, 6) }
                look(.grid, "Pictures", on: !table) { change { $0.table = false } }
                look(.rows, "Table", on: table) { change { $0.table = true } }
            }
        }
        .padding(.horizontal, 4).frame(height: 46).foregroundStyle(Color.ink)
    }

    private func choice(_ name: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        part(on: on, action) { Text(name).font(.geist(14, .medium)).lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 10) }
    }
    private func look(_ icon: Icon, _ name: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        part(on: on, action) { icon.view(19, line: 1.9).padding(.horizontal, 9) }.accessibilityLabel(name)
    }
    private func part(on: Bool, _ action: @escaping () -> Void, @ViewBuilder _ content: () -> some View) -> some View {
        Button { withAnimation(.snappy(duration: 0.2), action) } label: { content().frame(height: 38).background(on ? Color.chosen : .clear, in: .capsule).frame(height: 46).contentShape(.rect) }
            .accessibilityAddTraits(on ? .isSelected : [])
    }
}
