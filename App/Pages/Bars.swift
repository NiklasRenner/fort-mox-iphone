import SwiftUI

/// The bar of a page you entered: back on the left, + on the right, and between them what belongs to the page.
struct EnteredBar<Middle: View>: View {
    /// Without it there is no +.
    var onAdd: (() -> Void)?
    var typing = false
    @ViewBuilder let middle: Middle
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        BottomBar(typing: typing) {
            Button { dismiss() } label: { BarCircle(icon: .back) }.accessibilityLabel("Back")
            ZStack { middle }.frame(maxWidth: .infinity)  // takes its room without a middle too
            if let onAdd { Button(action: onAdd) { BarCircle(icon: .plus, strong: true) }.accessibilityLabel("Add cards") }
        }
    }
}

/// A row that floats at the bottom, above the keyboard while you type.
struct BottomBar<Content: View>: View {
    var typing = false
    var fade: CGFloat = 130
    @ViewBuilder let content: Content
    @Environment(\.screen) private var screen

    var body: some View {
        ZStack(alignment: .bottom) {
            BarFade(height: fade).opacity(typing ? 0 : 1)
            HStack(spacing: 10) { content }
                .padding(.horizontal, Screen.margin)
                .padding(.bottom, typing ? 10 : -min(screen.bottom - 10, 8))  // level with the tabs
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
        .animation(.snappy(duration: 0.25), value: typing)
    }
}

struct BarCircle: View {
    let icon: Icon
    var strong = false

    var body: some View {
        icon.view(23, line: 2).foregroundStyle(strong ? Color.onEmber : .ink).frame(width: 60, height: 60)
            .background { Circle().fill(strong ? Color.ember : .floating).strokeBorder(strong ? .clear : Color.hairline).shadow(color: .black.opacity(0.45), radius: 12, y: 8) }
            .contentShape(.circle)
    }
}

/// The search field of a bar, with the filters at its end.
struct BarSearch: View {
    @Binding var text: String
    var focus: FocusState<Bool>.Binding
    /// How many filters are on.
    var active = 0
    var onFilter: (() -> Void)?

    var body: some View {
        HStack(spacing: 0) {
            SearchField(text: $text, focus: focus)
            if let onFilter {
                Button {
                    focus.wrappedValue = false
                    onFilter()
                } label: {
                    HStack(spacing: 4) {
                        Icon.filter.view(21)
                        if active > 0 { Text("\(active)").font(.geist(15, .semibold)).monospacedDigit() }
                    }
                    .frame(minWidth: 44).frame(height: 44).background(active > 0 ? Color.chosen : .clear, in: .capsule).contentShape(.capsule)
                }
                .accessibilityLabel(active > 0 ? "Filters, \(active) on" : "Filters").padding(.trailing, 8).padding(.leading, -8)
            }
        }
        .modifier(FieldLook(height: 60))
    }
}

/// What you can do with the cards you selected.
struct SelectBar: View {
    struct Action: Identifiable {
        let name: String, icon: Icon, run: () -> Void
        var id: String { name }
    }
    let count: Int
    let onAll: () -> Void, onClose: () -> Void
    let actions: [Action]

    var body: some View {
        BottomBar(fade: 230) {
            VStack(spacing: 10) {
                HStack {
                    Text("\(Format.plural(count, "card")) selected").font(.grenze(24)).contentTransition(.numericText()).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button(action: onAll) { Pill(title: "Select all") }
                }
                HStack(spacing: 10) {
                    Button(action: onClose) { BarCircle(icon: .close) }.accessibilityLabel("Stop selecting")
                    HStack(spacing: 0) {
                        ForEach(actions) { action in
                            Button(action: action.run) {
                                VStack(spacing: 4) {
                                    action.icon.view(21, line: 1.7)
                                    Text(action.name).font(.custom("Geist-Medium", fixedSize: 12))
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(.rect)
                            }
                        }
                    }
                    .padding(.horizontal, 6).modifier(FieldLook(height: 60))
                    .opacity(count == 0 ? 0.5 : 1).disabled(count == 0)
                }
            }
        }
    }
}

/// Says what was done, above the bar, and takes it back.
struct NoticeBar: View {
    let navigator: Navigator
    @Environment(Shell.self) private var shell
    @State private var trouble: String?

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.clear.allowsHitTesting(false)
            if let notice = navigator.notice {
                HStack(spacing: 12) {
                    Text(notice.text).font(.geist(15, .medium)).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                    if let undo = notice.undo {
                        Button {
                            navigator.notice = nil
                            Task { do { try await shell.rules.undo(undo) } catch { trouble = error.localizedDescription } }
                        } label: { Text("Undo").font(.geist(15, .semibold)).foregroundStyle(Color.ember).frame(height: 44).padding(.horizontal, 6).contentShape(.rect) }
                    }
                }
                .padding(.leading, 18).padding(.trailing, 12).frame(minHeight: 50)
                .background { RoundedRectangle(cornerRadius: 25).fill(Color(hex: 0x3A2A20)).strokeBorder(Color.hairline).shadow(color: .black.opacity(0.45), radius: 12, y: 8) }
                .padding(.horizontal, Screen.margin).padding(.bottom, 64)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .id(notice.id)
            }
        }
        .animation(.snappy(duration: 0.25), value: navigator.notice)
        .sensoryFeedback(.success, trigger: navigator.notice) { $1 != nil }
        .task(id: navigator.notice) {
            guard let notice = navigator.notice, (try? await Task.sleep(for: .seconds(notice.undo == nil ? 3 : 6))) != nil else { return }
            navigator.notice = nil
        }
        .trouble($trouble)
    }
}
