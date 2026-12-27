import SwiftUI

/// Says what was done, above the bar, with what you can do about it.
struct NoticeBar: View {
    let navigator: Navigator
    @Environment(Shell.self) private var shell
    @State private var act = Act()

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.clear.allowsHitTesting(false)
            if let notice = navigator.notice {
                HStack(spacing: 12) {
                    Text(notice.text).font(.geist(15, .medium)).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                    if let action = notice.action {
                        Button {
                            navigator.notice = nil
                            switch action {
                            case .undo(let change): act { try await shell.rules.undo(change) }
                            case .openDeck(let id): navigator.show(.decks, [.deck(id)])
                            }
                        } label: { Text(action.name).font(.geist(15, .semibold)).foregroundStyle(Color.ember).frame(height: 44).padding(.horizontal, 6).contentShape(.rect) }
                    }
                }
                .padding(.leading, 18).padding(.trailing, 12).frame(minHeight: 50)
                .background { RoundedRectangle(cornerRadius: 25).fill(Color(hex: 0x3A2A20)).strokeBorder(Color.hairline).floatingShadow() }
                .padding(.horizontal, Screen.margin).padding(.bottom, 64)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .id(notice.id)
            }
        }
        .animation(.snappy(duration: 0.25), value: navigator.notice)
        .sensoryFeedback(.success, trigger: navigator.notice) { $1 != nil }
        .task(id: navigator.notice) {
            guard let notice = navigator.notice, (try? await Task.sleep(for: .seconds(notice.action == nil ? 3 : 6))) != nil else { return }
            navigator.notice = nil
        }
        .trouble(of: act)
    }
}
