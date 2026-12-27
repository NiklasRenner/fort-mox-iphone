import SwiftUI

/// What all pages share: the database, the rules, and what goes on behind the pages.
@MainActor @Observable
final class Shell {
    @ObservationIgnored let vault: Vault
    @ObservationIgnored let rules: Rules
    @ObservationIgnored let navigator = Navigator()
    @ObservationIgnored let updates: Updates
    @ObservationIgnored let scanner: ScanModel
    @ObservationIgnored let web: WebPages
    @ObservationIgnored private let backups: Backups
    /// Goes up when your cards, decks or prices have changed: pages then read again what they show (.reading).
    private(set) var revision = 0
    /// For SimulatorCheck: a page has read what it shows, or what went wrong with that.
    @ObservationIgnored var onRead: ((_ trouble: String?) -> Void)?

    init(vault: Vault) {
        self.vault = vault
        rules = Rules(vault: vault)
        updates = Updates(vault: vault)
        scanner = ScanModel(vault: vault)
        backups = Backups(vault: vault)
        web = WebPages(vault: vault, navigator: navigator, updates: updates, backups: backups)
        BackSwipe.shared.navigator = navigator
        updates.onNewCards = { [scanner] in scanner.forget() }
        updates.onDone = { [weak self] in self?.changed() }
        rules.onChange = { [weak self] in self?.changed() }
        web.onChange = { [weak self] in self?.revision += 1 }
    }

    /// Whenever the app comes to the front.
    func opened() {
        backups.daily()
        updates.daily()
        scanner.finishWaiting()
    }

    func changed() {
        revision += 1
        web.changed()
    }
}
