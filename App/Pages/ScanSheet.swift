import SwiftUI

/// One scanned card: your photo beside what the scanner made of it, and what can be done about it.
struct ScanSheet: View {
    @State var card: ScannedCard
    let session: Int
    /// How many cards came after it in its session; nil when it is the first, as splitting there does nothing.
    let after: Int?
    /// For the last card, which may still lie under the camera.
    var onAgain: (() -> Void)?
    @State private var act = Act()
    @Environment(Shell.self) private var shell
    @Environment(Navigator.self) private var navigator
    @Environment(\.screen) private var screen
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let width = ((screen.width - 2 * Screen.margin - 14) / 2).rounded(.down)
        SheetForm {
            HStack(spacing: 10) {
                Text(card.title).font(.grenze(24)).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
                if let about = card.about { Text(about).font(.geist(16, .medium)).monospacedDigit().foregroundStyle(card.state.needsYou ? Color.ember : .ink) }
            }
            .padding(.horizontal, Screen.margin)
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    ScanPhotoButton(uuid: card.uuid, width: width)
                    Text("Your photo")
                }
                if card.image != nil {
                    VStack(alignment: .leading, spacing: 6) {
                        CardPicture(address: card.image, width: width, name: card.name ?? "")
                        Text(card.printing ?? "")
                    }
                }
            }
            .font(.geist(13)).foregroundStyle(Color.quiet).padding(.horizontal, Screen.margin)
            if card.finishes.count > 1, card.state != .printing {
                Choice(name: "Finish", value: Binding { card.finish ?? .nonfoil } set: { choose($0) }, options: card.finishes.map { ($0, $0.name) }, wide: true).padding(.horizontal, Screen.margin)
            }
            VStack(spacing: 0) {
                if card.state != .reading {
                    Hairline()
                    row(.search, card.name == nil ? "Find the card" : "Another card or printing") {
                        dismiss()
                        navigator.scanning = false
                        navigator.show(.home, [.session(session, ready: 0), .checking(session: session, scan: card.id)])
                    }
                }
                if let onAgain {
                    Hairline()
                    row(.scan, "Scan it again") {
                        remove()
                        onAgain()
                    }
                }
                if let after {
                    Hairline()
                    row(.split, "Start a new session here", more: after == 0 ? "With this card" : "This card and the \(after) after it") {
                        act {
                            _ = try await shell.rules.splitScanSession(card.id)
                            dismiss()
                        }
                    }
                }
                Hairline()
            }
            .padding(.horizontal, Screen.margin)
        } actions: {
            row(.trash, "Remove", action: remove)
        }
        .trouble(of: act)
    }

    private func row(_ icon: Icon, _ title: String, more: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                icon.view(20).foregroundStyle(Color.quiet)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.geist(15, .medium))
                    if let more { Text(more).font(.geist(13)).monospacedDigit().foregroundStyle(Color.quiet) }
                }
                Spacer(minLength: 0)
            }
            .frame(height: more == nil ? 52 : 64).contentShape(.rect)
        }
    }

    private func choose(_ finish: Finish) {
        guard let printing = card.printingId else { return }
        act {
            try await shell.rules.chooseCard(card.id, printingId: printing, finish: finish)
            card = try await shell.rules.scanToCheck(card.id).card
        }
    }

    private func remove() {
        act {
            try await shell.rules.removeScans([card.id])
            dismiss()
        }
    }
}
