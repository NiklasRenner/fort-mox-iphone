import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// The app around the screens: it answers what they ask (web/src/phone/shell.ts) and shows the camera and file windows.
@MainActor @Observable
final class Shell: NSObject, WKScriptMessageHandlerWithReply, WKNavigationDelegate, WKUIDelegate {
    @ObservationIgnored let vault: Vault
    @ObservationIgnored let updates: Updates
    @ObservationIgnored let scanner: ScanModel
    @ObservationIgnored let backups: Backups
    @ObservationIgnored private(set) lazy var view = makeView()

    var showsScanner = false
    var backupToSave: BackupFile?
    var showsBackupPicker = false
    @ObservationIgnored private var scannerClosed: CheckedContinuation<Void, Never>?
    @ObservationIgnored private var fileChosen: CheckedContinuation<URL?, Never>?

    init(vault: Vault) {
        self.vault = vault
        updates = Updates(vault: vault)
        scanner = ScanModel(vault: vault)
        backups = Backups(vault: vault)
        super.init()
        updates.onNewCards = { [scanner] in scanner.forget() }
    }

    /// Whenever the app comes to the front.
    func opened() {
        backups.daily()
        updates.daily()
    }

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
        view.load(URLRequest(url: WebFiles.start))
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
        case "change": return try await Task.detached(priority: .userInitiated) { try vault.change(value) }.value
        case "updateState": return try json(updates.state)
        case "update": updates.start(.init(rawValue: value) ?? .needed)
        case "scan":
            showsScanner = true
            await withCheckedContinuation { scannerClosed = $0 }
        case "saveBackup":
            let file = try await backups.temporaryCopy()
            backupToSave = file
            let saved = await withCheckedContinuation { fileChosen = $0 }
            try? FileManager.default.removeItem(at: file.url)
            return try json(["copies": saved == nil ? nil : file.contents.cards])
        case "openBackup":
            showsBackupPicker = true
            guard let chosen = await withCheckedContinuation({ fileChosen = $0 }) else { return #"{"copies":null}"# }
            return try json(try await backups.take(chosen))
        case "restoreBackup":
            try await backups.restore()
            updates.start(.links)
        case "copy": UIPasteboard.general.string = value
        default: throw Problem("The app doesn't know \(what).")
        }
        return nil
    }

    private func json(_ value: some Encodable) throws -> String { String(decoding: try JSONEncoder().encode(value), as: UTF8.self) }

    func scannerDidClose() {
        scannerClosed?.resume()
        scannerClosed = nil
    }

    func fileWindowClosed(_ file: URL?) {
        fileChosen?.resume(returning: file)
        fileChosen = nil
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
