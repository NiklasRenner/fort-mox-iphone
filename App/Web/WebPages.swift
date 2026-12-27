import SwiftUI
import WebKit

/// The pages that are still made as web pages (web/src/pages), and what they ask of the app (web/src/phone/shell.ts).
/// Once those are native, this whole folder can go.
@MainActor @Observable
final class WebPages: NSObject, WKScriptMessageHandlerWithReply, WKNavigationDelegate, WKUIDelegate {
    /// A web page changed something of yours. It knows that itself, so it isn't told again.
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private let vault: Vault
    @ObservationIgnored private let navigator: Navigator
    @ObservationIgnored private let updates: Updates
    @ObservationIgnored private let backups: Backups
    /// Made when the first web page opens.
    @ObservationIgnored private var made: WKWebView?
    var view: WKWebView {
        let view = made ?? makeView()
        made = view
        return view
    }

    /// The file window over a web page, and who waits for it to close.
    enum Window {
        case saving(BackupFile, CheckedContinuation<URL?, Never>)
        case choosing(several: Bool, CheckedContinuation<[URL], Never>)
    }
    private(set) var window: Window?

    init(vault: Vault, navigator: Navigator, updates: Updates, backups: Backups) {
        (self.vault, self.navigator, self.updates, self.backups) = (vault, navigator, updates, backups)
        super.init()
    }

    func show(_ path: String) { view.load(URLRequest(url: URL(string: path, relativeTo: WebFiles.start)!)) }

    /// Your cards, decks or prices changed elsewhere.
    func changed() { made?.evaluateJavaScript("dispatchEvent(new Event('changed'))") }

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
        return view
    }

    // MARK: what the pages ask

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
            onChange?()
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

private struct WebView: UIViewRepresentable {
    let view: WKWebView
    func makeUIView(context: Context) -> WKWebView { view }
    func updateUIView(_ view: WKWebView, context: Context) {}
}

/// The pages that aren't native yet: settings, and adding scans to a deck.
struct WebCover: View {
    let web: WebPages, path: String
    let close: () -> Void

    var body: some View {
        WebView(view: web.view)
            .ignoresSafeArea()
            .overlay(alignment: .topTrailing) { RoundButton(.close, "Close") { close() }.padding(.trailing, Screen.margin).padding(.top, 4) }
            .background(Color.ground.ignoresSafeArea())
            .foregroundStyle(Color.ink)
            .preferredColorScheme(.dark)
            // these two say through their results that they closed
            .fileMover(isPresented: Binding { backupToSave != nil } set: { _ in }, file: backupToSave) { result in
                web.fileWindowClosed((try? result.get()).map { [$0] } ?? [])
            } onCancellation: { web.fileWindowClosed([]) }
            .background {
                Color.clear.fileImporter(isPresented: Binding { if case .choosing = web.window { true } else { false } } set: { _ in }, allowedContentTypes: [.item], allowsMultipleSelection: choosesSeveral) { result in
                    web.fileWindowClosed((try? result.get()) ?? [])
                } onCancellation: { web.fileWindowClosed([]) }
            }
            .onAppear { web.show(path) }
            .onDisappear { web.fileWindowClosed([]) }
    }

    private var choosesSeveral: Bool { if case .choosing(let several, _) = web.window { several } else { false } }
    private var backupToSave: URL? { if case .saving(let file, _) = web.window { file.url } else { nil } }
}
