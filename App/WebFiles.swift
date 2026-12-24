import CryptoKit
import UniformTypeIdentifiers
import WebKit

/// Answers every address of the screens (fortmox://app/...): the app's own pages, card pictures and photos of scans.
@MainActor
final class WebFiles: NSObject, WKURLSchemeHandler {
    static let scheme = "fortmox", start = URL(string: "fortmox://app/")!

    private let web = Bundle.main.resourceURL!.appending(path: "web", directoryHint: .isDirectory)
    private var running: [ObjectIdentifier: Task<Void, Never>] = [:]
    private static let session = {
        let settings = URLSessionConfiguration.ephemeral
        settings.httpMaximumConnectionsPerHost = 6
        settings.timeoutIntervalForRequest = 20
        return URLSession(configuration: settings)
    }()

    func webView(_ view: WKWebView, start task: any WKURLSchemeTask) {
        let id = ObjectIdentifier(task), url = task.request.url!
        running[id] = Task {
            let found = try? await content(url)
            // a request the page gave up must not be answered
            guard !Task.isCancelled, running.removeValue(forKey: id) != nil else { return }
            let headers = ["Content-Type": found?.type ?? "text/plain", "Content-Length": "\(found?.data.count ?? 0)", "Cache-Control": found?.keeps == true ? "max-age=31536000" : "no-cache"]
            task.didReceive(HTTPURLResponse(url: url, statusCode: found == nil ? 404 : 200, httpVersion: nil, headerFields: headers)!)
            task.didReceive(found?.data ?? Data())
            task.didFinish()
        }
    }

    func webView(_ view: WKWebView, stop task: any WKURLSchemeTask) { running.removeValue(forKey: ObjectIdentifier(task))?.cancel() }

    private struct Content: Sendable {
        let data: Data, type: String
        var keeps = false
    }

    private func content(_ url: URL) async throws -> Content {
        let path = url.path()
        if path == "/image" {
            guard let address = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "url" })?.value else { throw Problem("no picture") }
            return try await Self.picture(address)
        }
        if path.hasPrefix("/scans/") { return try await Self.read(Files.scans.appending(path: url.lastPathComponent)) }
        // an address without a file type is one of the screens' own
        return try await Self.read(url.pathExtension.isEmpty ? web.appending(path: "index.html") : web.appending(path: path))
    }

    private nonisolated static func read(_ file: URL) async throws -> Content {
        Content(data: try Data(contentsOf: file), type: UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream")
    }

    /// A Scryfall picture: downloaded once, then from the phone.
    private nonisolated static func picture(_ address: String) async throws -> Content {
        guard let url = URL(string: address), url.scheme == "https", url.host()?.hasSuffix(".scryfall.io") == true else { throw Problem("not a card picture") }
        let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "image/webp"
        let name = SHA256.hash(data: Data(address.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        let folder = Files.pictures.appending(path: String(name.prefix(2)), directoryHint: .isDirectory), file = folder.appending(path: name)
        if let data = try? Data(contentsOf: file) { return Content(data: data, type: type, keeps: true) }
        let (data, response) = try await session.data(for: Updates.request(address))
        guard (response as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty else { throw Problem("no picture") }
        try? Files.make(folder)
        try? data.write(to: file, options: .atomic)
        return Content(data: data, type: type, keeps: true)
    }
}
