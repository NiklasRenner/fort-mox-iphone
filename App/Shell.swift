import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// What all pages share. It also answers what the web pages ask (web/src/phone/shell.ts).
@MainActor @Observable
final class Shell: NSObject, WKScriptMessageHandlerWithReply, WKNavigationDelegate, WKUIDelegate {
    @ObservationIgnored let vault: Vault
    @ObservationIgnored let navigator = Navigator()
    @ObservationIgnored let rules: Rules
    @ObservationIgnored let updates: Updates
    @ObservationIgnored let scanner: ScanModel
    @ObservationIgnored let backups: Backups
    /// Made when the first web page opens.
    @ObservationIgnored private(set) lazy var view = makeView()
    @ObservationIgnored private var hasView = false
    /// Goes up when your cards, decks or prices have changed: pages then read again what they show.
    private(set) var revision = 0

    /// For the check in the simulator: how often pages have read what they show, and what went wrong.
    @ObservationIgnored var reads = 0
    @ObservationIgnored var problems: [String] = []

    /// The file window over a web page, and who waits for it to close.
    enum Window {
        case saving(BackupFile, CheckedContinuation<URL?, Never>)
        case choosing(several: Bool, CheckedContinuation<[URL], Never>)
    }
    private(set) var window: Window?

    init(vault: Vault) {
        self.vault = vault
        rules = Rules(vault: vault)
        updates = Updates(vault: vault)
        scanner = ScanModel(vault: vault)
        backups = Backups(vault: vault)
        super.init()
        BackSwipe.shared.navigator = navigator
        updates.onNewCards = { [scanner] in scanner.forget() }
        updates.onDone = { [weak self] in self?.changed() }
        rules.onChange = { [weak self] in self?.changed() }
    }

    /// Whenever the app comes to the front.
    func opened() {
        backups.daily()
        updates.daily()
        scanner.finishWaiting()
    }

    func changed() {
        revision += 1
        if hasView { view.evaluateJavaScript("dispatchEvent(new Event('changed'))") }
    }

    func showWeb(_ path: String) { view.load(URLRequest(url: URL(string: path, relativeTo: WebFiles.start)!)) }

    private func makeView() -> WKWebView {
        let settings = WKWebViewConfiguration()
        settings.setURLSchemeHandler(WebFiles(), forURLScheme: WebFiles.scheme)
        settings.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "shell")
        let view = WKWebView(frame: .zero, configuration: settings)
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = true
        view.isInspectable = true
        view.isOpaque = false
        view.backgroundColor = UIColor(red: 18 / 255, green: 14 / 255, blue: 12 / 255, alpha: 1)
        view.underPageBackgroundColor = view.backgroundColor
        view.scrollView.contentInsetAdjustmentBehavior = .never
        // the page scrolls inside itself (web/src/lib/scroller.ts); the view around it must not move the tabs along
        view.scrollView.bounces = false
        NotificationCenter.default.addObserver(forName: UIResponder.keyboardDidHideNotification, object: nil, queue: .main) { [weak view] _ in
            MainActor.assumeIsolated { view?.scrollView.contentOffset = .zero }  // iOS can leave it where the keyboard pushed it
        }
        hasView = true
        return view
    }

    // MARK: what the screens ask

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        guard let words = message.body as? [Any], let what = words.first as? String else { return (nil, "not understood") }
        do { return (try await answer(what, words.count > 1 ? words[1] as? String ?? "" : ""), nil) } catch { return (nil, error.localizedDescription) }
    }

    private func answer(_ what: String, _ value: String) async throws -> Any? {
        let vault = vault
        switch what {
        case "query": return try await Task.detached(priority: .userInitiated) { try vault.query(value) }.value
        case "change":
            let answer = try await Task.detached(priority: .userInitiated) { try vault.change(value) }.value
            revision += 1
            return answer
        case "updateState": return try json(updates.state)
        case "update": updates.start(.init(rawValue: value) ?? .needed)
        case "open": if !navigator.open(value) { throw Problem("There is no page \(value).") }
        case "saveBackup":
            let file = try await backups.temporaryCopy()
            defer { try? FileManager.default.removeItem(at: file.url) }
            try noWindow()
            let saved = await withCheckedContinuation { window = .saving(file, $0) }
            return try json(["copies": saved == nil ? nil : file.copies])
        case "openBackup":
            try noWindow()
            guard let chosen = await withCheckedContinuation({ window = .choosing(several: false, $0) }).first else { return #"{"copies":null}"# }
            return try json(try await backups.take(chosen))
        case "importPrices":
            try noWindow()
            let chosen = await withCheckedContinuation { window = .choosing(several: true, $0) }
            if !chosen.isEmpty { try updates.importPrices(chosen) }
        case "restoreBackup":
            try await backups.restore()
            updates.start(.links)
        case "copy": UIPasteboard.general.string = value
        default: throw Problem("The app doesn't know \(what).")
        }
        return nil
    }

    private func json(_ value: some Encodable) throws -> String { String(decoding: try JSONEncoder().encode(value), as: UTF8.self) }

    private func noWindow() throws { if window != nil { throw Problem("Another window is still open.") } }

    /// `files` are those that were saved or chosen, if any.
    func fileWindowClosed(_ files: [URL]) {
        switch window {
        case .saving(_, let closed):
            window = nil
            closed.resume(returning: files.first)
        case .choosing(_, let closed):
            window = nil
            closed.resume(returning: files)
        case nil: break
        }
    }

    // MARK: the web view

    /// Links to Scryfall and Cardmarket open in the browser.
    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url, url.scheme != WebFiles.scheme, url.scheme != "about" else { return .allow }
        if action.navigationType == .linkActivated, url.scheme == "https" { await UIApplication.shared.open(url) }
        return .cancel
    }

    func webView(_ view: WKWebView, createWebViewWith settings: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url, url.scheme == "https" { UIApplication.shared.open(url) }
        return nil
    }

    /// iPhones stop web pages when memory runs short. Everything saved is in the database, so the page simply starts again.
    func webViewWebContentProcessDidTerminate(_ view: WKWebView) { view.reload() }
}

struct WebScreen: UIViewRepresentable {
    let shell: Shell
    func makeUIView(context: Context) -> WKWebView { shell.view }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
